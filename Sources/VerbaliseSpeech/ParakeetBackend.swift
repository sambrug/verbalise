import FluidAudio
import Foundation
import os
import VerbaliseCore

/// Parakeet Ultra through FluidAudio — the "Fast and accurate" model, bundled
/// with the app.
///
/// Ultra is Moondream's post-training of NVIDIA's Parakeet TDT 0.6B v3: same
/// architecture, languages and decoder contract, new weights. On this
/// project's benchmark (350 clips, 2026-11-09) it made about 9% fewer word
/// errors than v3 at the same speed, for 150 MB more download.
actor ParakeetBackend: SpeechBackend {

    private let manager: AsrManager

    /// Vocabulary boosting: a small CTC model scores the user's terms against
    /// the audio and swaps them into the transcript where the acoustics back
    /// it up. Parakeet has no text prompt, so this is its equivalent of
    /// Whisper's vocabulary hint. Built lazily, rebuilt when the list changes.
    private var boosting: VocabularyBoostingSession?
    private var boostingTerms: [String] = []

    private init(_ manager: AsrManager) {
        self.manager = manager
    }

    static let version: AsrModelVersion = .ultra

    /// Loads from a folder that is already on disk — bundled or downloaded —
    /// without any network access. `loadLocal` reads that exact folder;
    /// `load(from:)` would resolve and possibly re-fetch the repository.
    static func load(folder: URL) async throws -> ParakeetBackend {
        let models = try AsrModels.loadLocal(from: folder, version: version)
        let manager = AsrManager(config: .default)
        try await manager.loadModels(models)
        return ParakeetBackend(manager)
    }

    /// The one-off Neural Engine compile: loading each component once is
    /// what populates macOS's compile cache, so the next load takes seconds.
    static func compile(folder: URL) async throws {
        let models = try AsrModels.loadLocal(from: folder, version: version)
        let manager = AsrManager(config: .default)
        try await manager.loadModels(models)
        await manager.cleanup()
    }

    static func download(report: @escaping @Sendable (Double) -> Void) async throws {
        guard let folder = ModelStorage.parakeetDownloadFolder else {
            throw CocoaError(.fileNoSuchFile)
        }
        let progress = SequentialProgress(weights: Self.downloadWeights, report: report)
        _ = try await AsrModels.download(
            to: folder,
            version: version,
            progressHandler: { progress.update($0.fractionCompleted) }
        )
    }

    /// FluidAudio fetches the four components one after another, each
    /// reporting its own 0...1, so the bar would empty and refill four times.
    /// Weighted by size (preprocessor, encoder, decoder, joint) the pieces
    /// add up to one bar that only moves forward.
    private static let downloadWeights: [Double] = [0.5, 595.2, 23.6, 12.7]

    func transcribe(_ audio: [Float], settings: Settings) async throws -> String {
        var state = TdtDecoderState.make()
        // A language hint makes Parakeet skip tokens from the wrong script
        // (Cyrillic slipping into Polish, say). Ignored for codes it has no
        // filter for, and nil means detect.
        let language = settings.effectiveLanguage.flatMap(ParakeetLanguage.init(rawValue:))
        let result = try await manager.transcribe(audio, decoderState: &state, language: language)
        log(String(format: "transcribe: parakeet decode_s=%.3f confidence=%.3f tokens=%d language_hint=%@",
                   result.processingTime, result.confidence, result.tokenTimings?.count ?? 0,
                   language?.rawValue ?? "none"))

        guard let session = await boostingSession(for: settings),
              let timings = result.tokenTimings, !timings.isEmpty,
              session.hasCTCRescoringCandidates(text: result.text, tokenTimings: timings)
        else { return result.text }

        let started = Diagnostics.now
        guard let rescored = await session.rescore(
            text: result.text, tokenTimings: timings, audioSamples: audio
        ) else { return result.text }
        log(String(format: "transcribe: parakeet vocabulary_rescore_s=%.3f replacements=%d detected=%d",
                   Diagnostics.now - started, rescored.wasModified ? rescored.replacements.count : 0,
                   rescored.detectedTerms.count))
        return rescored.wasModified ? rescored.text : result.text
    }

    /// The boosting session for the current vocabulary, or nil when there is
    /// nothing to boost or the helper model is not on disk yet.
    ///
    /// The helper model (~98 MB) is fetched quietly in the background the
    /// first time a vocabulary is in use, and dictation carries on unboosted
    /// until it lands: no setting, no progress bar, no wait. English only —
    /// the CTC model's tokenizer is English, and scoring other languages
    /// against it would swap in terms that were never said.
    private func boostingSession(for settings: Settings) async -> VocabularyBoostingSession? {
        let terms = settings.vocabulary
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard !terms.isEmpty, settings.effectiveLanguage == nil || settings.effectiveLanguage == "en" else {
            return nil
        }
        if let boosting, terms == boostingTerms { return boosting }

        guard let folder = ModelStorage.vocabularyBoostFolder else { return nil }
        guard CtcModels.modelsExist(at: folder) else {
            VocabularyBoostDownload.start(into: folder)
            return nil
        }
        do {
            let started = Diagnostics.now
            let ctc = try await CtcModels.load(from: folder, variant: .ctc110m)
            let vocabulary = CustomVocabularyContext(terms: terms.map { CustomVocabularyTerm(text: $0) })
            // FluidAudio's own recommendation for dictation: a wrong
            // replacement costs more than a miss, so only replace on strong
            // acoustic evidence and close spelling (#967).
            let session = try await VocabularyBoostingSession(
                vocabulary: vocabulary,
                ctcModels: ctc,
                thresholds: .init(cbw: 0, minSimilarity: 0.7)
            )
            boosting = session
            boostingTerms = terms
            log(String(format: "model: parakeet vocabulary boosting ready terms=%d in %.2fs",
                       terms.count, Diagnostics.now - started))
            return session
        } catch {
            log("model: parakeet vocabulary boosting unavailable — \(error.localizedDescription)")
            return nil
        }
    }
}

/// The background fetch of the vocabulary helper model: at most one at a
/// time, and a failure only means the next dictation tries again.
enum VocabularyBoostDownload {
    private static let running = OSAllocatedUnfairLock(initialState: false)

    static func start(into folder: URL) {
        let claimed = running.withLock { isRunning -> Bool in
            guard !isRunning else { return false }
            isRunning = true
            return true
        }
        guard claimed else { return }
        log("model: downloading parakeet vocabulary helper in the background")
        Task.detached(priority: .utility) {
            defer { running.withLock { $0 = false } }
            let started = Diagnostics.now
            do {
                _ = try await CtcModels.download(to: folder, variant: .ctc110m)
                log(String(format: "model: parakeet vocabulary helper downloaded in %.1fs", Diagnostics.now - started))
            } catch {
                log("model: parakeet vocabulary helper download failed — \(error.localizedDescription)")
            }
        }
    }
}

/// Turns several back-to-back 0...1 progress streams into one.
final class SequentialProgress: Sendable {
    private struct State {
        var step = 0
        var last = 0.0
        var reported = 0.0
    }

    private let weights: [Double]
    private let total: Double
    private let report: @Sendable (Double) -> Void
    private let state = OSAllocatedUnfairLock(initialState: State())

    init(weights: [Double], report: @escaping @Sendable (Double) -> Void) {
        self.weights = weights
        self.total = weights.reduce(0, +)
        self.report = report
    }

    func update(_ fraction: Double) {
        let combined: Double? = state.withLock { s in
            // A drop means the previous component finished and the next began.
            if fraction + 0.05 < s.last, s.step < weights.count - 1 { s.step += 1 }
            s.last = fraction
            let done = weights.prefix(s.step).reduce(0, +)
            let value = min(1, (done + weights[s.step] * max(0, min(1, fraction))) / total)
            guard value > s.reported else { return nil }
            s.reported = value
            return value
        }
        if let combined { report(combined) }
    }
}
