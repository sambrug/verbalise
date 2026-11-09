@preconcurrency import AVFoundation
import Foundation
import Speech
import VerbaliseCore

/// Apple's on-device SpeechAnalyzer (macOS 26) — the "Built-in" model.
///
/// Nothing of ours to download: the model is part of macOS, which fetches a
/// language's assets itself the first time that language is used.
@available(macOS 26, *)
actor AppleSpeechBackend: SpeechBackend {

    static let preparedKey = "AppleSpeechPrepared"

    /// Locales whose assets are confirmed installed this run, so the check is
    /// paid once per language rather than per dictation.
    private var readyLocales: Set<String> = []

    /// Asks macOS which languages its model handles, for the picker.
    static func discoverLanguages() async {
        let locales = await SpeechTranscriber.supportedLocales
        let codes = Set(locales.compactMap { $0.language.languageCode?.identifier })
        ModelLanguages.recordAppleSpeech(codes: codes, isSupported: SpeechTranscriber.isAvailable)
        log("model: apple speech available=\(SpeechTranscriber.isAvailable) languages=\(codes.sorted().joined(separator: ","))")
    }

    /// The "compile" step: make sure the Mac's own language is installed, so
    /// the first dictation does not wait on Apple's download.
    static func prepare() async throws {
        let locale = await resolveLocale(for: nil)
        try await ensureAssets(for: locale)
        UserDefaults.standard.set(true, forKey: preparedKey)
    }

    static var isPrepared: Bool {
        UserDefaults.standard.bool(forKey: preparedKey)
    }

    func transcribe(_ audio: [Float], settings: Settings) async throws -> String {
        let locale = await Self.resolveLocale(for: settings.effectiveLanguage)
        if !readyLocales.contains(locale.identifier) {
            try await Self.ensureAssets(for: locale)
            readyLocales.insert(locale.identifier)
        }

        let transcriber = SpeechTranscriber(locale: locale, preset: .transcription)
        let analyzer = SpeechAnalyzer(modules: [transcriber])

        let terms = settings.vocabulary
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        if !terms.isEmpty {
            let context = AnalysisContext()
            context.contextualStrings[.general] = terms
            try await analyzer.setContext(context)
        }

        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]),
              let buffer = Self.buffer(audio, sampleRate: Double(settings.sampleRate), convertedTo: format)
        else {
            log("transcribe: apple could not convert audio to the model's format")
            return ""
        }

        // Results arrive on their own sequence while the analyzer works, so
        // collect them concurrently and join once the input is finished.
        let collector = Task {
            var pieces: [String] = []
            for try await result in transcriber.results {
                pieces.append(String(result.text.characters))
            }
            return pieces
        }

        let (input, continuation) = AsyncStream.makeStream(of: AnalyzerInput.self)
        continuation.yield(AnalyzerInput(buffer: buffer))
        continuation.finish()

        if let end = try await analyzer.analyzeSequence(input) {
            try await analyzer.finalizeAndFinish(through: end)
        } else {
            await analyzer.cancelAndFinishNow()
        }
        let pieces = try await collector.value
        log("transcribe: apple locale=\(locale.identifier) segments=\(pieces.count) vocabulary_terms=\(terms.count)")
        return Self.join(pieces)
    }

    /// Joins result segments, adding a space only where a segment does not
    /// already bring its own.
    static func join(_ pieces: [String]) -> String {
        pieces.reduce(into: "") { text, piece in
            guard !piece.isEmpty else { return }
            if let last = text.last, !last.isWhitespace, let first = piece.first, !first.isWhitespace {
                text.append(" ")
            }
            text.append(piece)
        }
    }

    /// The locale to transcribe in. Apple's model cannot detect a language,
    /// so Automatic means the Mac's own language, and anything it does not
    /// support falls back to US English rather than failing.
    static func resolveLocale(for code: String?) async -> Locale {
        if let code, let match = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: code)) {
            return match
        }
        if let match = await SpeechTranscriber.supportedLocale(equivalentTo: Locale.current) {
            return match
        }
        return Locale(identifier: "en_US")
    }

    static func ensureAssets(for locale: Locale) async throws {
        let transcriber = SpeechTranscriber(locale: locale, preset: .transcription)
        guard let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) else {
            return
        }
        let started = Diagnostics.now
        log("model: apple speech installing assets for \(locale.identifier)")
        try await request.downloadAndInstall()
        log(String(format: "model: apple speech assets for %@ installed in %.1fs",
                   locale.identifier, Diagnostics.now - started))
    }

    /// The dictation's samples as one buffer in the model's preferred format.
    private static func buffer(
        _ samples: [Float], sampleRate: Double, convertedTo target: AVAudioFormat
    ) -> AVAudioPCMBuffer? {
        guard !samples.isEmpty,
              let source = AVAudioFormat(
                commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false
              ),
              let input = AVAudioPCMBuffer(pcmFormat: source, frameCapacity: AVAudioFrameCount(samples.count))
        else { return nil }
        input.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { pointer in
            input.floatChannelData?[0].update(from: pointer.baseAddress!, count: samples.count)
        }
        if source == target { return input }

        guard let converter = AVAudioConverter(from: source, to: target) else { return nil }
        let ratio = target.sampleRate / source.sampleRate
        let capacity = AVAudioFrameCount((Double(samples.count) * ratio).rounded(.up)) + 1024
        guard let output = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return nil }

        nonisolated(unsafe) var supplied = false
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { _, inputStatus in
            if supplied {
                inputStatus.pointee = .endOfStream
                return nil
            }
            supplied = true
            inputStatus.pointee = .haveData
            return input
        }
        if status == .error {
            log("transcribe: apple audio conversion failed — \(error?.localizedDescription ?? "unknown")")
            return nil
        }
        return output
    }
}
