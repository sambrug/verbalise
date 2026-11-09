import Foundation
import Testing
@testable import VerbaliseCore

/// Which model can transcribe which language, and what choosing a model does
/// to the language already set.
///
/// The picker greys languages out from `supports(language:)`, and
/// `Settings.select(model:)` is what stops the greyed-out one staying
/// selected, so the two are pinned together.
@Suite("Model languages")
struct ModelLanguagesTests {

    static let parakeetCodes = [
        "bg", "cs", "da", "de", "el", "en", "es", "et", "fi", "fr", "hr", "hu",
        "it", "lt", "lv", "mt", "nl", "pl", "pt", "ro", "ru", "sk", "sl", "sv", "uk",
    ]

    static let notParakeet = ["ja", "zh", "ar", "hi", "ko", "tr"]

    // MARK: - Parakeet

    @Test("Parakeet's list is the 25 languages it was trained on")
    func parakeetHasTwentyFiveLanguages() {
        #expect(ModelLanguages.parakeet.count == 25)
        #expect(ModelLanguages.parakeet == Set(Self.parakeetCodes))
        #expect(TranscriptionModel.parakeet.supportedLanguageCodes == ModelLanguages.parakeet)
    }

    @Test("Parakeet supports each of its 25 languages")
    func parakeetSupportsItsLanguages() {
        for code in Self.parakeetCodes {
            #expect(TranscriptionModel.parakeet.supports(language: code), "\(code)")
        }
    }

    @Test("Parakeet does not support the languages it was not trained on")
    func parakeetRejectsOthers() {
        // Asking it for these produces plausible-looking nonsense rather than
        // an error, which is why the picker has to refuse them up front.
        for code in Self.notParakeet {
            #expect(!TranscriptionModel.parakeet.supports(language: code), "\(code)")
        }
    }

    // MARK: - Whisper Turbo

    @Test("Whisper Turbo supports every language")
    func whisperSupportsEverything() {
        #expect(TranscriptionModel.whisperTurbo.supportedLanguageCodes == nil)
        for code in Self.parakeetCodes + Self.notParakeet + ["cy", "xx"] {
            #expect(TranscriptionModel.whisperTurbo.supports(language: code), "\(code)")
        }
        // And every language the picker offers.
        for language in Language.common {
            #expect(TranscriptionModel.whisperTurbo.supports(language: language.code), "\(language.code)")
        }
    }

    // MARK: - Automatic

    @Test("Automatic is allowed on every model")
    func automaticIsAlwaysSupported() {
        // Every model has a sensible reading of "no language chosen", so the
        // fallback the picker resets to must always be selectable.
        AppleSpeechState.with(codes: ["en"]) {
            for model in TranscriptionModel.allCases {
                #expect(model.supports(language: Language.automaticCode), "\(model)")
            }
        }
    }

    // MARK: - Apple

    @Test("Apple supports exactly the languages macOS reported")
    func appleFollowsWhatMacOSReported() {
        AppleSpeechState.with(codes: ["en", "fr", "ja"]) {
            #expect(TranscriptionModel.appleSpeech.supportedLanguageCodes == ["en", "fr", "ja"])
            #expect(TranscriptionModel.appleSpeech.supports(language: "en"))
            #expect(TranscriptionModel.appleSpeech.supports(language: "ja"))
            #expect(!TranscriptionModel.appleSpeech.supports(language: "de"))
            #expect(!TranscriptionModel.appleSpeech.supports(language: "ar"))
        }
    }

    @Test("Apple's list can grow after launch")
    func appleListIsReReported() {
        // macOS adds languages over time and the speech module reports them
        // once it has asked; the picker must follow the latest answer.
        AppleSpeechState.with(codes: ["en"]) {
            #expect(!TranscriptionModel.appleSpeech.supports(language: "it"))
            ModelLanguages.recordAppleSpeech(codes: ["en", "it"], isSupported: true)
            #expect(TranscriptionModel.appleSpeech.supports(language: "it"))
        }
    }

    @Test("Apple's availability needs macOS 26 and a supported Mac")
    func appleAvailability() {
        for supported in [true, false] {
            AppleSpeechState.with(isSupported: supported) {
                #expect(
                    TranscriptionModel.appleSpeech.isAvailable
                        == AppleSpeechState.expectedAvailability(isSupported: supported),
                    "supported=\(supported)"
                )
            }
        }
    }

    @Test("Parakeet and Whisper Turbo are available on every Mac")
    func otherModelsAreAlwaysAvailable() {
        for supported in [true, false] {
            AppleSpeechState.with(isSupported: supported) {
                #expect(TranscriptionModel.parakeet.isAvailable)
                #expect(TranscriptionModel.whisperTurbo.isAvailable)
                #expect(TranscriptionModel.available.contains(.parakeet))
                #expect(TranscriptionModel.available.contains(.whisperTurbo))
            }
        }
    }

    @Test("An unsupported Mac drops Apple's model from the list, keeping the order")
    func unsupportedMacHidesApple() {
        AppleSpeechState.with(isSupported: false) {
            #expect(TranscriptionModel.available == [.parakeet, .whisperTurbo])
        }
    }

    // MARK: - The language picker's note

    @Test("Models with a language list say so; Whisper Turbo does not")
    func limitedLanguagesFlag() {
        #expect(TranscriptionModel.parakeet.hasLimitedLanguages)
        #expect(!TranscriptionModel.whisperTurbo.hasLimitedLanguages)
        AppleSpeechState.with(codes: ["en", "fr"]) {
            #expect(TranscriptionModel.appleSpeech.hasLimitedLanguages)
        }
    }

    // MARK: - Selecting a model

    @Test("Selecting a model that cannot do the language resets it to Automatic")
    func selectResetsUnsupportedLanguage() {
        for code in Self.notParakeet {
            var settings = Settings()
            settings.transcriptionModel = .whisperTurbo
            settings.language = code

            settings.select(model: .parakeet)

            #expect(settings.transcriptionModel == .parakeet, "\(code)")
            #expect(settings.language == Language.automaticCode, "\(code)")
        }
    }

    @Test("Selecting a model that can do the language keeps it")
    func selectKeepsSupportedLanguage() {
        var settings = Settings()
        settings.language = "fr"
        settings.select(model: .parakeet)
        #expect(settings.transcriptionModel == .parakeet)
        #expect(settings.language == "fr")

        // Whisper handles everything, so no language is ever lost by moving
        // to it, including one Parakeet could not do.
        settings.language = "ja"
        settings.select(model: .whisperTurbo)
        #expect(settings.transcriptionModel == .whisperTurbo)
        #expect(settings.language == "ja")
    }

    @Test("Selecting a model keeps Automatic")
    func selectKeepsAutomatic() {
        var settings = Settings()
        settings.language = Language.automaticCode
        for model in TranscriptionModel.allCases {
            AppleSpeechState.with(codes: ["en"]) {
                settings.select(model: model)
            }
            #expect(settings.transcriptionModel == model)
            #expect(settings.language == Language.automaticCode)
        }
    }

    @Test("Selecting Apple's model resets a language macOS did not report")
    func selectAppleChecksItsOwnList() {
        var settings = Settings()
        settings.language = "de"
        AppleSpeechState.with(codes: ["en", "fr"]) {
            settings.select(model: .appleSpeech)
        }
        #expect(settings.transcriptionModel == .appleSpeech)
        #expect(settings.language == Language.automaticCode)

        settings.language = "fr"
        AppleSpeechState.with(codes: ["en", "fr"]) {
            settings.select(model: .appleSpeech)
        }
        #expect(settings.language == "fr")
    }

    @Test("Selecting a model never touches the rest of the settings")
    func selectChangesOnlyModelAndLanguage() {
        var settings = Settings()
        settings.language = "ja"
        settings.triggerKey = "ctrl_r"
        settings.vocabulary = ["FNOL"]

        var expected = settings
        expected.transcriptionModel = .parakeet
        expected.language = Language.automaticCode

        settings.select(model: .parakeet)
        #expect(settings == expected)
    }

    @Test("The configured language is honoured on every model")
    func effectiveLanguageHonouredOnEveryModel() {
        // Selecting a model that supports the language never changes it, and
        // Automatic means "let the model detect", which is nil on every model.
        var settings = Settings()
        settings.language = "fr"
        for model in [TranscriptionModel.parakeet, .whisperTurbo] {
            settings.select(model: model)
            #expect(settings.effectiveLanguage == "fr", "\(model)")
        }

        settings.language = Language.automaticCode
        for model in [TranscriptionModel.parakeet, .whisperTurbo] {
            settings.select(model: model)
            #expect(settings.effectiveLanguage == nil, "\(model)")
        }
    }
}
