import Foundation
import Testing
@testable import VerbaliseCore

/// What an existing config file turns into when the model list changed under
/// it.
///
/// Worth its own suite because the decision has two inputs that live in
/// different places: the retired name is decoded by `TranscriptionModel`, but
/// the language that decides between Parakeet and Whisper Turbo is only known
/// to `Settings`.
@Suite("Model config migration")
struct ModelMigrationTests {

    /// The three Whisper tiers the previous release wrote.
    static let retiredTiers = ["fast", "balanced", "accurate"]

    /// The Python app's eight keys, which earlier releases also accepted.
    static let pythonKeys = [
        "tiny", "base", "small", "medium",
        "distil-medium", "distil-large", "turbo", "large",
    ]

    private func decode(model: String, language: String? = nil) throws -> Settings {
        let languageField = language.map { #","language":"\#($0)""# } ?? ""
        let json = Data(#"{"transcription_model":"\#(model)"\#(languageField)}"#.utf8)
        return try JSONDecoder().decode(Settings.self, from: json)
    }

    // MARK: - Legacy names

    @Test("Every retired name decodes to Parakeet on its own")
    func legacyNamesDecodeToParakeet() throws {
        // An existing config must keep working rather than failing validation
        // and silently dumping the user back to defaults. Parakeet beats every
        // old Whisper size on the languages it covers, so it is the one target.
        for raw in Self.retiredTiers + Self.pythonKeys {
            let json = Data(#""\#(raw)""#.utf8)
            let model = try JSONDecoder().decode(TranscriptionModel.self, from: json)
            #expect(model == .parakeet, "\(raw) should decode to parakeet")
        }
    }

    @Test("Retired names are not valid raw values, only decodable aliases")
    func legacyNamesAreNotRawValues() {
        // Raw-value lookup deliberately does not accept the old names: it is
        // how Settings tells a stored retired name from a current one.
        for raw in Self.retiredTiers + Self.pythonKeys {
            #expect(TranscriptionModel(rawValue: raw) == nil, "\(raw)")
            #expect(TranscriptionModel.isLegacyName(raw), "\(raw)")
        }
        for model in TranscriptionModel.allCases {
            #expect(!TranscriptionModel.isLegacyName(model.rawValue), "\(model.rawValue)")
        }
    }

    @Test("Current model names decode to themselves")
    func currentNamesDecode() throws {
        for model in [TranscriptionModel.parakeet, .whisperTurbo] {
            let settings = try decode(model: model.rawValue)
            #expect(settings.transcriptionModel == model)
        }
    }

    @Test("An unknown model name is rejected, not silently defaulted")
    func unknownNameRejected() {
        // Validation surfaces this as a configError; silently substituting a
        // model would leave the user wondering why accuracy changed.
        let json = Data(#"{"transcription_model":"enormous"}"#.utf8)
        #expect(throws: (any Error).self) {
            try JSONDecoder().decode(Settings.self, from: json)
        }
    }

    // MARK: - Language decides between Parakeet and Whisper Turbo

    @Test("A retired name with a language Parakeet covers lands on Parakeet")
    func legacyNameWithCoveredLanguage() throws {
        for raw in Self.retiredTiers + Self.pythonKeys {
            for language in ["en", "fr", "de", "auto"] {
                let settings = try decode(model: raw, language: language)
                #expect(settings.transcriptionModel == .parakeet, "\(raw) + \(language)")
                #expect(settings.language == language)
            }
        }
    }

    @Test("A retired name with no language set lands on Parakeet")
    func legacyNameWithDefaultLanguage() throws {
        // The default language is English, which Parakeet covers.
        for raw in Self.retiredTiers {
            let settings = try decode(model: raw)
            #expect(settings.language == "en")
            #expect(settings.transcriptionModel == .parakeet)
        }
    }

    @Test("A retired name with a language Parakeet cannot do moves to Whisper Turbo")
    func legacyNameWithUnsupportedLanguage() throws {
        // Someone dictating Japanese on Balanced must keep dictating Japanese
        // after the update; sending them to Parakeet would give them nonsense.
        for raw in Self.retiredTiers + Self.pythonKeys {
            for language in ["ja", "zh", "ar", "hi", "ko", "tr"] {
                let settings = try decode(model: raw, language: language)
                #expect(settings.transcriptionModel == .whisperTurbo, "\(raw) + \(language)")
                // The language is theirs; only the model moves.
                #expect(settings.language == language)
            }
        }
    }

    @Test("Automatic and English stay on Parakeet")
    func automaticAndEnglishStayOnParakeet() throws {
        for language in ["auto", "en"] {
            let settings = try decode(model: "balanced", language: language)
            #expect(settings.transcriptionModel == .parakeet, "\(language)")
        }
    }

    @Test("A config already naming a current model is never migrated")
    func currentNamesAreNotMigrated() throws {
        // The migration is for retired names. Someone who chose Parakeet with
        // an unsupported language did so deliberately (or hand-edited the
        // file), and the language picker handles the mismatch; rewriting their
        // choice on every launch would make it impossible to keep.
        for language in ["ja", "zh", "auto", "en"] {
            let parakeet = try decode(model: "parakeet", language: language)
            #expect(parakeet.transcriptionModel == .parakeet, "\(language)")
            #expect(parakeet.language == language)

            let turbo = try decode(model: "whisper_turbo", language: language)
            #expect(turbo.transcriptionModel == .whisperTurbo, "\(language)")
            #expect(turbo.language == language)
        }
    }

    @Test("Apple's model is not migrated for its language either")
    func appleIsNotMigratedForLanguage() throws {
        // Whether Apple covers a language is the picker's business (it greys
        // the language out), not a reason to rewrite the chosen model.
        let settings = try AppleSpeechState.with(codes: ["en", "fr"], isSupported: true) {
            try decode(model: "apple_speech", language: "ja")
        }
        // On a Mac older than macOS 26 the model is unavailable, so the
        // availability fallback applies instead, and Japanese goes to Whisper.
        let expected: TranscriptionModel =
            AppleSpeechState.expectedAvailability(isSupported: true) ? .appleSpeech : .whisperTurbo
        #expect(settings.transcriptionModel == expected)
        #expect(settings.language == "ja")
    }

    @Test("A migrated config round-trips without migrating again")
    func migrationIsStable() throws {
        let migrated = try decode(model: "accurate", language: "ja")
        #expect(migrated.transcriptionModel == .whisperTurbo)

        let reloaded = try JSONDecoder().decode(
            Settings.self, from: try JSONEncoder().encode(migrated)
        )
        #expect(reloaded == migrated)
    }

    // MARK: - Apple's model

    @Test("A config naming Apple's model keeps it where it is available")
    func appleKeptWhereAvailable() throws {
        let settings = try AppleSpeechState.with(isSupported: true) {
            try decode(model: "apple_speech", language: "en")
        }
        let expected: TranscriptionModel =
            AppleSpeechState.expectedAvailability(isSupported: true) ? .appleSpeech : .parakeet
        #expect(settings.transcriptionModel == expected)
    }

    @Test("A config naming Apple's model on a Mac that cannot run it falls back to Parakeet")
    func appleFallsBackToParakeet() throws {
        // A config file copied from a Mac on macOS 26 to one that cannot run
        // the model, or opened where the hardware is unsupported. Reporting
        // the hardware as unsupported makes Apple unavailable on any macOS,
        // so this does not depend on the version the suite runs on.
        for language in ["en", "auto", "fr"] {
            let settings = try AppleSpeechState.with(isSupported: false) {
                try decode(model: "apple_speech", language: language)
            }
            #expect(settings.transcriptionModel == .parakeet, "\(language)")
            #expect(settings.language == language)
        }
    }

    @Test("The Apple fallback follows the same language rule as the retired names")
    func appleFallsBackToWhisperForUnsupportedLanguage() throws {
        for language in ["ja", "zh", "ar"] {
            let settings = try AppleSpeechState.with(isSupported: false) {
                try decode(model: "apple_speech", language: language)
            }
            #expect(settings.transcriptionModel == .whisperTurbo, "\(language)")
            #expect(settings.language == language)
        }
    }
}
