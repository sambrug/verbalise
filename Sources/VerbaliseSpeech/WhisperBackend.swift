import Foundation
import VerbaliseCore
import WhisperKit

/// Whisper Large v3 Turbo through WhisperKit — the "All languages" model.
actor WhisperBackend: SpeechBackend {

    private let whisperKit: WhisperKit

    private init(_ whisperKit: WhisperKit) {
        self.whisperKit = whisperKit
    }

    /// Loads the model from a folder the pipeline has already downloaded and
    /// compiled. Never downloads.
    static func load(folder: URL, isDownloadedCopy: Bool) async throws -> WhisperBackend {
        let config = WhisperKitConfig(
            modelFolder: folder.path,
            textDecoder: DiagnosticTextDecoder(),
            verbose: false,
            logLevel: .error,
            // ModelPreparer has already run the one-off, low-memory prewarm.
            // It is repeated here in case macOS evicted its Core ML cache,
            // where loading every component during recompilation risks an
            // 8 GB Mac.
            prewarm: true,
            load: true,
            download: false
        )
        do {
            return WhisperBackend(try await WhisperKit(config))
        } catch let error as WhisperError {
            // The folder passed the completeness check and still failed on a
            // missing file — a truncated blob inside an .mlmodelc, which no
            // existence check can see. Left in place it fails identically
            // forever; deleted, the next attempt re-downloads. Never the
            // bundled copy: it is read-only and shipped whole.
            if case .modelsUnavailable = error, isDownloadedCopy {
                log("model: \(TranscriptionModel.whisperTurboVariant) is incomplete on disk, removing it so the next attempt re-downloads")
                try? FileManager.default.removeItem(at: folder)
            }
            throw error
        }
    }

    /// Runs the one-off Neural Engine compile without keeping the model.
    ///
    /// `prewarm` without `load` walks every component through Core ML — which
    /// is what populates macOS's compile cache — and drops each one as it
    /// goes, so compiling does not hold the model alongside whatever
    /// dictation is using.
    static func compile(folder: URL) async throws {
        let config = WhisperKitConfig(
            modelFolder: folder.path,
            verbose: false,
            logLevel: .error,
            prewarm: true,
            load: false,
            download: false
        )
        _ = try await WhisperKit(config)
    }

    static func download(report: @escaping @Sendable (Double) -> Void) async throws {
        _ = try await WhisperKit.download(
            variant: TranscriptionModel.whisperTurboVariant,
            downloadBase: ModelStorage.root,
            progressCallback: { progress in report(progress.fractionCompleted) }
        )
    }

    func transcribe(_ audio: [Float], settings: Settings) async throws -> String {
        let options = decodingOptions(settings: settings)
        log("transcribe: whisper_options prompt_tokens=\(options.promptTokens?.count ?? 0) language=\(options.language ?? "auto") max_retries=\(options.temperatureFallbackCount)")
        let telemetry = DecodeTelemetry()
        let results = try await DecodeTelemetry.$current.withValue(telemetry) {
            try await whisperKit.transcribe(audioArray: audio, decodeOptions: options)
        }
        let counts = telemetry.counts
        log("transcribe: whisper attempts=\(counts.attempts) retries=\(counts.retries)")
        for (index, result) in results.enumerated() {
            let t = result.timings
            // Upstream decode_pipeline includes encoding/windowing; these
            // fields overlap and must not be added to calculate elapsed time.
            log(String(format: "transcribe: breakdown result=%d pipeline_s=%.3f audio_processing_s=%.3f mel_s=%.3f encode_s=%.3f decode_init_s=%.3f decode_pipeline_s=%.3f prediction_s=%.3f filtering_s=%.3f sampling_s=%.3f cache_s=%.3f failed_attempt_s=%.3f windows=%.0f loops=%.0f",
                       index, t.fullPipeline, t.audioProcessing, t.logmels, t.encoding,
                       t.decodingInit, t.decodingLoop, t.decodingPredictions,
                       t.decodingFiltering, t.decodingSampling, t.decodingKvCaching,
                       t.decodingFallback, t.totalEncodingRuns, t.totalDecodingLoops))
            for segment in result.segments {
                log(String(format: "transcribe: segment result=%d id=%d start_s=%.3f end_s=%.3f temperature=%.2f avg_logprob=%.3f no_speech_prob=%.3f compression=%.3f output_tokens=%d",
                           index, segment.id, segment.start, segment.end, segment.temperature,
                           segment.avgLogprob, segment.noSpeechProb, segment.compressionRatio, segment.tokens.count))
            }
        }
        return results.map(\.text).joined()
    }

    private func decodingOptions(settings: Settings) -> DecodingOptions {
        var options = DecodingOptions()
        options.language = settings.effectiveLanguage
        options.task = .transcribe

        // Timestamps are pure overhead here: the transcript is typed straight
        // into the focused app, never displayed as subtitles.
        options.withoutTimestamps = true

        // The equivalent of the Python's condition_on_previous_text = false.
        // Each dictation is transcribed standalone, so no previous window's
        // text is carried in as context -- which is what stops one dictation's
        // phrasing bleeding into the next.
        options.usePrefillPrompt = true

        if let promptTokens = vocabularyPromptTokens(settings: settings) {
            options.promptTokens = promptTokens
        }
        return options
    }

    /// Biases decoding toward the user's domain terms.
    ///
    /// The `Vocabulary: a, b.` wording is the exact format the Python uses
    /// (legacy-python/daemon.py:1087) and is kept verbatim -- prompt phrasing
    /// measurably changes what the model favours, so this is not a detail to
    /// improve on while porting.
    private func vocabularyPromptTokens(settings: Settings) -> [Int]? {
        let terms = settings.vocabulary.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        guard !terms.isEmpty, let tokenizer = whisperKit.tokenizer else { return nil }
        let tokens = tokenizer.encode(text: "Vocabulary: \(terms.joined(separator: ", ")).")
        return tokens.isEmpty ? nil : tokens
    }
}
