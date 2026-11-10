import Foundation

/// Where each model's files live on disk.
///
/// The Whisper folder was resolved against the live listing of
/// `argmaxinc/whisperkit-coreml` on 2026-08-14: the compressed Turbo build,
/// ~954 MB against the full-precision ~3 GB, for marginally lower accuracy.
/// The Parakeet folder is the one FluidAudio downloads the
/// `FluidInference/parakeet-ultra-coreml` repository into — its `folderName`
/// — and the name the bundled copy is staged under, so both load through the
/// same path.
extension TranscriptionModel {

    /// The WhisperKit variant behind `whisperTurbo`.
    public static let whisperTurboVariant = "openai_whisper-large-v3_turbo_954MB"

    /// Whisper folders earlier versions downloaded for the retired Fast and
    /// Accurate tiers. Deleted on launch: nothing uses them any more, and the
    /// Accurate one alone is three gigabytes.
    public static let retiredWhisperVariants = [
        "openai_whisper-small_216MB",
        "openai_whisper-large-v3",
    ]

    /// FluidAudio folders earlier builds of this branch downloaded for
    /// Parakeet v3, before the switch to Ultra. Deleted on launch.
    public static let retiredParakeetFolders = [
        "parakeet-tdt-0.6b-v3",
    ]

    /// The model's folder name, or nil for Apple's model, whose files macOS
    /// manages itself.
    public var folderName: String? {
        switch self {
        case .appleSpeech: nil
        case .parakeet: "parakeet-ultra"
        case .whisperTurbo: Self.whisperTurboVariant
        }
    }

    /// Whether the model has files of ours on disk at all — false only for
    /// Apple's model, which is always "downloaded" as far as the list is
    /// concerned.
    public var hasOwnFiles: Bool { folderName != nil }
}
