import Foundation
import os

/// Which languages each model can transcribe.
///
/// Whisper covers every language the picker offers, so it has no list.
/// Parakeet's list is fixed by the model. Apple's comes from macOS at runtime
/// (it grows as Apple adds languages), so the speech module reports it here
/// once at launch and the picker reads it synchronously.
public enum ModelLanguages {

    /// The 25 European languages NVIDIA trained Parakeet TDT 0.6B v3 on —
    /// unchanged in Moondream's Ultra post-training — as ISO 639-1 codes.
    public static let parakeet: Set<String> = [
        "bg", "cs", "da", "de", "el", "en", "es", "et", "fi", "fr", "hr", "hu",
        "it", "lt", "lv", "mt", "nl", "pl", "pt", "ro", "ru", "sk", "sl", "sv", "uk",
    ]

    private struct AppleState: Sendable {
        var codes: Set<String>?
        var isSupported = true
    }

    private static let apple = OSAllocatedUnfairLock(initialState: AppleState())

    /// Recorded by the speech module once macOS has answered. `isSupported`
    /// is false on a Mac whose hardware cannot run Apple's model, which hides
    /// the row.
    public static func recordAppleSpeech(codes: Set<String>, isSupported: Bool) {
        apple.withLock {
            $0.codes = codes
            $0.isSupported = isSupported
        }
    }

    /// nil until macOS has been asked, which happens moments after launch.
    public static var appleSpeechCodes: Set<String>? {
        apple.withLock { $0.codes }
    }

    public static var appleSpeechIsSupported: Bool {
        apple.withLock { $0.isSupported }
    }
}

extension TranscriptionModel {

    /// The language codes this model handles, or nil for every language.
    public var supportedLanguageCodes: Set<String>? {
        switch self {
        case .appleSpeech: ModelLanguages.appleSpeechCodes
        case .parakeet: ModelLanguages.parakeet
        case .whisperTurbo: nil
        }
    }

    /// Whether the model can transcribe a picker language. Automatic is
    /// always allowed: every model has a sensible reading of it.
    public func supports(language code: String) -> Bool {
        guard code != Language.automaticCode else { return true }
        return supportedLanguageCodes?.contains(code) ?? true
    }

    /// Whether the language picker should explain that other models offer
    /// more languages.
    public var hasLimitedLanguages: Bool {
        supportedLanguageCodes != nil
    }
}
