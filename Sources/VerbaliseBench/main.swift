// Benchmarks the speech models on a folder of clips: the same transcription
// path the app uses (TranscriptionEngine, so download, first-use compile and
// load included), timed per clip after a warm-up.
//
//   swift run -c release VerbaliseBench <manifest.json> <out-dir> [model ...]
//
// The manifest is a JSON list of {id, set, language, path, duration_s,
// reference}; each model writes <out-dir>/<model>.json as
// {model, results: [{id, text, seconds}]}. Models: apple_speech, parakeet,
// whisper_turbo (the app's three) and parakeet_ultra (FluidAudio's
// post-trained v3, run directly — the app does not ship it).
//
// Not part of the app: a developer tool for comparing models on equal terms.
// Unsandboxed, so it keeps its own model copies in ~/Library/Application
// Support/Models rather than the app container's.

@preconcurrency import AVFoundation
import FluidAudio
import Foundation
import VerbaliseCore
import VerbaliseSpeech

struct Clip: Decodable {
    let id: String
    let set: String
    let language: String
    let path: String
    let duration_s: Double
}

struct Result: Encodable {
    let id: String
    let text: String
    let seconds: Double
}

struct Output: Encodable {
    let model: String
    let results: [Result]
    let load_seconds: Double
    let skipped: [String]
}

func samples(_ path: String) throws -> [Float] {
    let file = try AVAudioFile(forReading: URL(fileURLWithPath: path))
    let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false)!
    let source = file.processingFormat
    let input = AVAudioPCMBuffer(pcmFormat: source, frameCapacity: AVAudioFrameCount(file.length))!
    try file.read(into: input)
    if source.sampleRate == 16_000, source.channelCount == 1, source.commonFormat == .pcmFormatFloat32 {
        return Array(UnsafeBufferPointer(start: input.floatChannelData![0], count: Int(input.frameLength)))
    }
    let converter = AVAudioConverter(from: source, to: format)!
    let capacity = AVAudioFrameCount(Double(input.frameLength) * 16_000 / source.sampleRate) + 1024
    let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity)!
    nonisolated(unsafe) var done = false
    var error: NSError?
    converter.convert(to: output, error: &error) { _, status in
        if done { status.pointee = .endOfStream; return nil }
        done = true; status.pointee = .haveData; return input
    }
    if let error { throw error }
    return Array(UnsafeBufferPointer(start: output.floatChannelData![0], count: Int(output.frameLength)))
}

func now() -> Double { Double(DispatchTime.now().uptimeNanoseconds) / 1e9 }

/// One model's transcribe function, ready to time.
typealias Transcribe = @Sendable ([Float], String) async throws -> String

func appModel(_ model: TranscriptionModel) async throws -> Transcribe {
    let downloader = VerbaliseCore.ModelDownloader.live { inFlight in
        if let fraction = inFlight[model] ?? nil {
            FileHandle.standardError.write(String(format: "\r  downloading %.0f%%", fraction * 100).data(using: .utf8)!)
        }
    }
    try await downloader.ensureDownloaded(model)
    try await ModelPreparer.live().ensurePrepared(model)
    let engine = TranscriptionEngine(settings: settings(model: model, language: "en"))
    try await engine.ensureLoaded()
    return { audio, language in
        await engine.apply(settings: settings(model: model, language: language))
        return try await engine.transcribe(audio)
    }
}

func settings(model: TranscriptionModel, language: String) -> Settings {
    var s = Settings()
    s.transcriptionModel = model
    s.language = language
    return s
}

func ultra() async throws -> Transcribe {
    let models = try await AsrModels.downloadAndLoad(version: .ultra)
    let manager = AsrManager(config: .default)
    try await manager.loadModels(models)
    return { audio, language in
        var state = TdtDecoderState.make()
        return try await manager.transcribe(audio, decoderState: &state, language: ParakeetHint(rawValue: language)).text
    }
}


let args = CommandLine.arguments

// `--prefetch-ultra` downloads Parakeet Ultra and exits, so the download can
// run alongside a benchmark of the other models without touching its timings.
if args.contains("--prefetch-ultra") {
    _ = try await AsrModels.download(version: .ultra)
    print("ultra downloaded")
    exit(0)
}
guard args.count >= 3 else {
    print("usage: VerbaliseBench <manifest.json> <out-dir> [apple_speech parakeet whisper_turbo parakeet_ultra]")
    exit(2)
}
let clips = try JSONDecoder().decode([Clip].self, from: Data(contentsOf: URL(fileURLWithPath: args[1])))
let outDir = URL(fileURLWithPath: args[2], isDirectory: true)
try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
let requested = args.count > 3 ? Array(args[3...]) : ["apple_speech", "parakeet", "parakeet_ultra", "whisper_turbo"]

await TranscriptionEngine.launchHousekeeping()
let audio = try clips.map { try samples($0.path) }

for name in requested {
    print("== \(name)")
    let loadStarted = now()
    let transcribe: Transcribe
    var supports: (String) -> Bool = { _ in true }
    switch name {
    case "parakeet_ultra":
        transcribe = try await ultra()
        supports = { ModelLanguages.parakeet.contains($0) }
    default:
        guard let model = TranscriptionModel(rawValue: name), model.isAvailable else {
            print("  unavailable on this Mac, skipping"); continue
        }
        transcribe = try await appModel(model)
        supports = { model.supports(language: $0) }
    }
    let loadSeconds = now() - loadStarted
    print(String(format: "  ready in %.1fs", loadSeconds))

    // Warm-up on the first clip, untimed: the first call after a load pays
    // one-off setup that a dictation in a running app never would.
    if let first = clips.firstIndex(where: { supports($0.language) }) {
        _ = try? await transcribe(audio[first], clips[first].language)
    }

    var results: [Result] = []
    var skipped: [String] = []
    for (index, clip) in clips.enumerated() {
        guard supports(clip.language) else { skipped.append(clip.id); continue }
        let started = now()
        let text = (try? await transcribe(audio[index], clip.language)) ?? ""
        results.append(Result(id: clip.id, text: text, seconds: now() - started))
        if results.count % 25 == 0 { print("  \(results.count) clips") }
    }
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    try encoder.encode(Output(model: name, results: results, load_seconds: loadSeconds, skipped: skipped))
        .write(to: outDir.appendingPathComponent("\(name).json"))
    print("  wrote \(results.count) results, skipped \(skipped.count) unsupported-language clips")
}
