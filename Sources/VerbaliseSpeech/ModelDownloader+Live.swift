import Foundation
import VerbaliseCore

// Written out as `VerbaliseCore.ModelDownloader` throughout: WhisperKit
// exports a `ModelDownloader` of its own, so the bare name is ambiguous in
// any file importing both.
extension VerbaliseCore.ModelDownloader {

    /// The real download path, wired to each engine's downloader and the
    /// shared model storage.
    ///
    /// Sharing the engine's storage location is what makes the two meet:
    /// whatever this fetches, the engine later finds already on disk.
    public static func live(
        onChange: @escaping @Sendable ([TranscriptionModel: Double?]) -> Void = { _ in }
    ) -> VerbaliseCore.ModelDownloader {
        VerbaliseCore.ModelDownloader(
            isDownloaded: { TranscriptionEngine.isDownloaded($0) },
            download: { model, report in
                let started = Diagnostics.now
                log("model: downloading \(model.logName)")
                switch model {
                case .appleSpeech:
                    // Part of macOS: nothing of ours to fetch. Never reached in
                    // practice, since it always reports as downloaded.
                    return
                case .parakeet:
                    try await ParakeetBackend.download(report: report)
                case .whisperTurbo:
                    try await WhisperBackend.download(report: report)
                }
                log(String(format: "model: %@ downloaded in %.1fs", model.logName, Diagnostics.now - started))
            },
            removePartial: { TranscriptionEngine.removeDownload($0) },
            onChange: onChange
        )
    }
}
