import Foundation
import VerbaliseCore

/// The three speech engines behind the `Transcriber` seam (plan §3).
///
/// One facade for all of them: it owns loading, the phase the menu shows, and
/// the log lines every dictation writes, and hands the audio to whichever
/// backend the active model uses — Apple's SpeechAnalyzer, Parakeet through
/// FluidAudio, or Whisper through WhisperKit. Isolated in its own module so
/// the heavy dependencies never reach `VerbaliseCore`, which the recovery
/// tests build against.
public actor TranscriptionEngine: Transcriber {

    public enum Phase: Sendable, Equatable {
        case idle
        case loading
        case ready
    }

    public enum EngineError: Error, LocalizedError {
        /// The model's files aren't on disk, or haven't been through their
        /// first-use compile. The engine refuses rather than doing that work
        /// itself: a download or a compile started from inside a load is
        /// minutes of invisible work behind whatever UI asked for the load —
        /// the "stuck transcribing" with nothing on screen saying why. The
        /// provisioning pipeline owns those steps and shows them properly.
        case notReady

        public var errorDescription: String? {
            switch self {
            case .notReady:
                "The speech model isn't ready yet — it's still downloading or compiling."
            }
        }
    }

    private var backend: (any SpeechBackend)?
    private var loadedModel: TranscriptionModel?
    private var activeTranscriptions = 0

    /// The load currently running, and the tier it is loading.
    ///
    /// An actor is re-entrant at every `await`, and loading suspends for
    /// seconds. Without somewhere to record that a load is already in flight,
    /// each caller arriving during that window sees `backend == nil`, decides
    /// no model is loaded, and starts its own -- and there are several callers
    /// by design: the launch preload, the parallel wake when a dictation starts,
    /// and one per streaming chunk. Those loads then contend, so each takes far
    /// longer than it would alone, which widens the window, which admits more of
    /// them. Observed in the wild as a model that loads in 1.5s taking 57s, or
    /// simply never finishing.
    private var loadTask: Task<Void, Error>?
    private var loadingModel: TranscriptionModel?
    /// Distinguishes "my load finished" from "mine was replaced", without
    /// relying on task identity.
    private var loadGeneration = 0

    private var settings: Settings
    private let onPhase: @Sendable (Phase) -> Void

    public init(
        settings: Settings = Settings(),
        onPhase: @escaping @Sendable (Phase) -> Void = { _ in }
    ) {
        self.settings = settings
        self.onPhase = onPhase
    }

    public func apply(settings: Settings) {
        // A model change invalidates the loaded instance; everything else
        // (language, vocabulary) is applied per call and needs no reload.
        if settings.transcriptionModel != self.settings.transcriptionModel {
            unload()
        }
        self.settings = settings
        log("config: engine model=\(settings.transcriptionModel.logName) language=\(settings.effectiveLanguage ?? "auto") vocabulary_terms=\(settings.vocabulary.count) corrections=\(settings.phoneticCorrections.count)")
    }

    public var isLoaded: Bool { backend != nil }

    /// Whether a *given* model is on disk. Apple's is part of macOS, so it
    /// counts as downloaded wherever it is available at all.
    ///
    /// `nonisolated` because the Settings window asks about every model each
    /// time its list refreshes, and none of those answers depend on actor
    /// state -- they are a question about the filesystem.
    public nonisolated static func isDownloaded(_ model: TranscriptionModel) -> Bool {
        switch model {
        case .appleSpeech: model.isAvailable
        case .parakeet, .whisperTurbo: ModelStorage.existingFolder(for: model) != nil
        }
    }

    /// Which models are on disk right now.
    public nonisolated static var downloadedModels: Set<TranscriptionModel> {
        Set(TranscriptionModel.available.filter(isDownloaded))
    }

    /// Whether a model has been through its one-off preparation, so the next
    /// load takes seconds: the Neural Engine compile for Parakeet and Whisper,
    /// the Mac's own language assets for Apple's model.
    ///
    /// `nonisolated` for the same reason as `isDownloaded`: the answer is a
    /// question about the filesystem and stored stamps, not actor state, and
    /// the caller that gates the trigger key cannot wait on a loading actor
    /// to answer it.
    public nonisolated static func isPrepared(_ model: TranscriptionModel) -> Bool {
        switch model {
        case .appleSpeech:
            guard #available(macOS 26, *), model.isAvailable else { return false }
            return AppleSpeechBackend.isPrepared
        case .parakeet, .whisperTurbo:
            guard let name = model.folderName,
                  let folder = ModelStorage.existingFolder(for: model) else { return false }
            return ModelPreparationStamp.isPrepared(variant: name, folder: folder)
        }
    }

    /// Which models can be deleted to reclaim space.
    ///
    /// Downloaded copies only. The bundled model lives inside the app bundle,
    /// which is read-only under the sandbox and is the reason a fresh install
    /// works with no network -- removing it is neither possible nor wanted.
    public nonisolated static var removableModels: Set<TranscriptionModel> {
        Set(TranscriptionModel.available.filter { ModelStorage.downloadFolder(for: $0) != nil })
    }

    /// Deletes a downloaded model, reclaiming its disk.
    ///
    /// Never called for the model in use — the pane offers Remove only on a
    /// model that is downloaded and not selected, so this cannot pull the
    /// engine's own files out from under it.
    @discardableResult
    public nonisolated static func removeDownload(_ model: TranscriptionModel) -> Bool {
        guard let folder = ModelStorage.downloadFolder(for: model) else { return false }
        do {
            try FileManager.default.removeItem(at: folder)
            log("model: removed downloaded \(model.logName)")
            return true
        } catch {
            log("model: could not remove \(model.logName) — " + error.localizedDescription)
            return false
        }
    }

    /// One-off housekeeping at launch: deletes retired models' files (the old
    /// Whisper tiers, and Parakeet v3 from before Ultra), and asks macOS which languages its model handles so the
    /// language picker can grey out the rest.
    public nonisolated static func launchHousekeeping() async {
        ModelStorage.removeRetiredWhisperModels()
        ModelStorage.removeRetiredParakeetModels()
        if #available(macOS 26, *) {
            await AppleSpeechBackend.discoverLanguages()
        } else {
            ModelLanguages.recordAppleSpeech(codes: [], isSupported: false)
        }
    }

    // MARK: - Loading

    /// Loads the configured model, provided the pipeline has finished with it
    /// — on disk and through its first-use compile — and throws
    /// `EngineError.notReady` otherwise. Safe to call repeatedly, and safe to
    /// call concurrently: callers arriving while a load is running wait on that
    /// load rather than starting another.
    public func ensureLoaded() async throws {
        let model = settings.transcriptionModel
        if backend != nil, loadedModel == model { return }

        // Join the load already in flight rather than racing it.
        if let loadTask, loadingModel == model {
            let joinedAt = Diagnostics.now
            log("model: joining_existing_load tier=\(model.rawValue)")
            try await loadTask.value
            log("model: joined_load wait_s=\(Diagnostics.now - joinedAt)")
            return
        }

        // A different tier was asked for mid-load, so that load's result is no
        // longer wanted.
        loadTask?.cancel()

        loadGeneration &+= 1
        let generation = loadGeneration
        let task = Task {
            do {
                try await self.performLoad(model)
            } catch {
                // A failed load leaves nothing loaded, and the phase must say
                // so — otherwise the menu sits on "Compiling…" (pulsing, no
                // less) for a load that is no longer happening. Not on
                // cancellation: that means a newer load replaced this one and
                // is already reporting its own phases, which an .idle from
                // here would stomp.
                if !(error is CancellationError) { self.onPhase(.idle) }
                throw error
            }
        }
        loadTask = task
        loadingModel = model
        defer {
            // Only if it is still ours: a newer load may have replaced it while
            // this one was suspended.
            if loadGeneration == generation {
                loadTask = nil
                loadingModel = nil
            }
        }
        try await task.value
    }

    private func performLoad(_ model: TranscriptionModel) async throws {
        // The engine loads; it never downloads and never compiles. Both used
        // to happen implicitly in here, which meant minutes of invisible work
        // could start from any code path that merely wanted the model in
        // memory — a transcription, a launch preload — with nothing on screen
        // saying so. The provisioning pipeline (ModelDownloader,
        // ModelPreparer) owns those steps now and reports them properly, so a
        // model that reaches this point loads in seconds. One that hasn't
        // been through the pipeline is refused, quickly and loudly.
        guard Self.isDownloaded(model), Self.isPrepared(model) else {
            throw EngineError.notReady
        }

        let wasCold = backend == nil
        clearModel()

        onPhase(.loading)
        let loadStarted = Diagnostics.now
        log("model: load_start model=\(model.logName) \(Diagnostics.systemState)")
        let loaded = try await Self.makeBackend(for: model)

        // Cancelled while this was loading -- the model changed, or it was
        // unloaded outright. Installing it now would put back the very thing
        // the caller asked to be rid of.
        try Task.checkCancellation()
        backend = loaded
        loadedModel = model

        log(String(
            format: "model: %@ loaded %@ in %.2fs",
            model.logName, wasCold ? "cold" : "warm", Diagnostics.now - loadStarted
        ))
        onPhase(.ready)
    }

    private static func makeBackend(for model: TranscriptionModel) async throws -> any SpeechBackend {
        switch model {
        case .appleSpeech:
            guard #available(macOS 26, *) else { throw EngineError.notReady }
            return AppleSpeechBackend()
        case .parakeet:
            guard let folder = ModelStorage.existingFolder(for: model) else { throw EngineError.notReady }
            return try await ParakeetBackend.load(folder: folder)
        case .whisperTurbo:
            guard let folder = ModelStorage.existingFolder(for: model) else { throw EngineError.notReady }
            return try await WhisperBackend.load(
                folder: folder,
                isDownloadedCopy: ModelStorage.downloadFolder(for: model) == folder
            )
        }
    }

    /// Drops the loaded model, and abandons any load still running: an unload
    /// while loading means the result is no longer wanted, and letting it land
    /// afterwards would silently undo the unload.
    public func unload() {
        loadTask?.cancel()
        loadTask = nil
        loadingModel = nil
        clearModel()
    }

    /// The state half of `unload`, without the cancellation -- `performLoad`
    /// calls this to clear the way for itself, and must not cancel the task it
    /// is itself running inside.
    private func clearModel() {
        backend = nil
        loadedModel = nil
        onPhase(.idle)
    }

    // MARK: - Transcribe

    public func transcribe(_ audio: [Float]) async throws -> String {
        let context = Diagnostics.context ?? Diagnostics.Context(chunk: "standalone")
        return try await Diagnostics.$context.withValue(context) {
            try await transcribeTraced(audio)
        }
    }

    private func transcribeTraced(_ audio: [Float]) async throws -> String {
        let requestedAt = Diagnostics.now
        let initiallyLoaded = backend != nil
        activeTranscriptions += 1
        defer { activeTranscriptions -= 1 }
        log("transcribe: requested model_loaded=\(initiallyLoaded) active_calls=\(activeTranscriptions) samples=\(audio.count)")
        do {
            try await ensureLoaded()
            guard let backend, let model = loadedModel else {
                log("transcribe: model_unavailable_after_load")
                return ""
            }
            let loadWait = Diagnostics.now - requestedAt
            let callSettings = settings
            let audioSeconds = Double(audio.count) / Double(max(callSettings.sampleRate, 1))
            var energy = 0.0
            var peak: Float = 0
            var clipped = 0
            var nonfinite = 0
            for sample in audio {
                guard sample.isFinite else { nonfinite += 1; continue }
                energy += Double(sample) * Double(sample)
                peak = max(peak, abs(sample))
                if abs(sample) >= 0.999 { clipped += 1 }
            }
            log("transcribe: begin model=\(model.logName) audio_s=\(audioSeconds) model_wait_s=\(loadWait) vocabulary_terms=\(callSettings.vocabulary.count) language=\(callSettings.effectiveLanguage ?? "auto") rms=\(sqrt(energy / Double(max(audio.count, 1)))) peak=\(peak) clipped_samples=\(clipped) nonfinite_samples=\(nonfinite) \(Diagnostics.systemState)")
            let started = Diagnostics.now
            let text = try await backend.transcribe(audio, settings: callSettings)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let elapsed = Diagnostics.now - started
            log(String(format: "transcribe: %.1fs audio in %.2fs (%.1fx realtime) model=%@ total_s=%.3f model_wait_s=%.3f result_chars=%d active_calls=%d %@",
                       audioSeconds, elapsed, elapsed > 0 ? audioSeconds / elapsed : 0, model.logName,
                       Diagnostics.now - requestedAt, loadWait,
                       text.count, activeTranscriptions, Diagnostics.systemState))
            return text
        } catch {
            log("transcribe: failed total_s=\(Diagnostics.now - requestedAt) active_calls=\(activeTranscriptions) error=\(error)")
            throw error
        }
    }
}
