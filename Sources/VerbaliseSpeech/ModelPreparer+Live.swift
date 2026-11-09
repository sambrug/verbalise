import Foundation
import VerbaliseCore

/// The files a compile expects on disk went missing between steps — the model
/// was removed, or a download turned out to be incomplete. Rare, but the
/// message ends up in front of the user, so it says what to do about it.
struct ModelFilesMissingError: LocalizedError {
    let model: TranscriptionModel
    var errorDescription: String? {
        "\(model.displayName)'s files aren't on disk. Download it again."
    }
}

extension ModelPreparer {

    /// The real preparation queue: the one-off Neural Engine compile for
    /// Parakeet and Whisper, and Apple's language assets for the built-in
    /// model. The stamp is the durable output, the same one the engine checks
    /// before promising a fast load.
    public static func live(
        onChange: @escaping @Sendable (Set<TranscriptionModel>) -> Void = { _ in }
    ) -> ModelPreparer {
        ModelPreparer(
            isPrepared: { TranscriptionEngine.isPrepared($0) },
            compile: { model in
                log("model: preparing \(model.logName) for first use")
                let started = Diagnostics.now
                switch model {
                case .appleSpeech:
                    guard #available(macOS 26, *) else { throw ModelFilesMissingError(model: model) }
                    try await AppleSpeechBackend.prepare()
                case .parakeet, .whisperTurbo:
                    guard let name = model.folderName,
                          let folder = ModelStorage.existingFolder(for: model) else {
                        throw ModelFilesMissingError(model: model)
                    }
                    if model == .parakeet {
                        try await ParakeetBackend.compile(folder: folder)
                    } else {
                        try await WhisperBackend.compile(folder: folder)
                    }
                    ModelPreparationStamp.recordPrepared(variant: name, folder: folder)
                }
                log(String(format: "model: %@ prepared in %.2fs", model.logName, Diagnostics.now - started))
            },
            onChange: onChange
        )
    }
}
