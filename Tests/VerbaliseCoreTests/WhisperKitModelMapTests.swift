import Foundation
import Testing
@testable import VerbaliseCore

@Suite("Transcription models and their folders")
struct WhisperKitModelMapTests {

    /// The folders that exist on disk: every model except Apple's.
    private static var folders: [String] {
        TranscriptionModel.allCases.compactMap(\.folderName)
    }

    @Test("Three models, one per engine, with stable config names")
    func threeModelsWithStableNames() {
        #expect(TranscriptionModel.allCases == [.appleSpeech, .parakeet, .whisperTurbo])
        // These strings are what config.json stores; a rename would silently
        // reset every user's choice, so they are pinned rather than derived.
        #expect(TranscriptionModel.appleSpeech.rawValue == "apple_speech")
        #expect(TranscriptionModel.parakeet.rawValue == "parakeet")
        #expect(TranscriptionModel.whisperTurbo.rawValue == "whisper_turbo")
    }

    @Test("Folder names are well formed for use as a path component")
    func namesAreWellFormed() {
        for name in Self.folders {
            #expect(!name.isEmpty)
            #expect(!name.contains("/"), "\(name) must not contain a separator")
            #expect(!name.contains(" "), "\(name) must not contain whitespace")
            #expect(name.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
                    "\(name) must not contain any whitespace")
        }
    }

    @Test("Models with files of their own map to distinct folders")
    func foldersAreDistinct() {
        #expect(Self.folders.count == 2)
        #expect(Set(Self.folders).count == Self.folders.count)
    }

    @Test("Apple's model has no folder, because macOS manages its files")
    func appleHasNoFolder() {
        // Giving it a folder would make the "is it on disk" check look for
        // files that never exist, and the row would offer a download for a
        // model that has nothing to download.
        #expect(TranscriptionModel.appleSpeech.folderName == nil)
        #expect(TranscriptionModel.appleSpeech.hasOwnFiles == false)
        #expect(TranscriptionModel.parakeet.hasOwnFiles)
        #expect(TranscriptionModel.whisperTurbo.hasOwnFiles)
    }

    @Test("Whisper Turbo's folder is the variant name, and the compressed build")
    func turboFolderIsTheVariant() {
        #expect(TranscriptionModel.whisperTurbo.folderName == TranscriptionModel.whisperTurboVariant)
        // The full-precision turbo is ~3 GB against the compressed ~954 MB. For
        // an app nobody can use until the download finishes, that difference
        // matters more than the marginal accuracy.
        #expect(TranscriptionModel.whisperTurboVariant.hasSuffix("MB"))
    }

    @Test("Retired Whisper folders can never be the one in use")
    func retiredVariantsAreNeverLive() {
        // They are deleted on launch. If one ever equalled a live folder the
        // cleanup would delete the model the app is about to load.
        #expect(!TranscriptionModel.retiredWhisperVariants.isEmpty)
        for retired in TranscriptionModel.retiredWhisperVariants {
            #expect(retired != TranscriptionModel.whisperTurboVariant)
            #expect(!Self.folders.contains(retired), "\(retired) is still a live folder")
            #expect(!retired.contains("/"))
            #expect(!retired.contains(" "))
        }
        #expect(Set(TranscriptionModel.retiredWhisperVariants).count
            == TranscriptionModel.retiredWhisperVariants.count)
    }

    @Test("Log names are distinct and carry no spaces")
    func logNamesAreGreppable() {
        // Log lines are searched by these when diagnosing a slow dictation.
        let names = TranscriptionModel.allCases.map(\.logName)
        #expect(Set(names).count == names.count)
        for name in names {
            #expect(!name.isEmpty)
            #expect(!name.contains(" "), "\(name) must not contain whitespace")
        }
    }

    @Test("The default is the model bundled with the app")
    func defaultIsBundled() {
        // A default that is not bundled would make a fresh install wait on a
        // download before the first dictation.
        #expect(TranscriptionModel.bundled == .parakeet)
        #expect(Settings().transcriptionModel == TranscriptionModel.bundled)
    }

    @Test("Every model states its size and a summary")
    func modelsAreDescribed() {
        // The list shows these; a user should see the download cost before
        // committing to it, not after.
        for model in TranscriptionModel.allCases {
            #expect(!model.displayName.isEmpty)
            #expect(!model.approximateDownloadSize.isEmpty)
            #expect(!model.summary.isEmpty)
        }
    }

    @Test("Apple's model has no download, so its size is a bare hyphen")
    func appleHasNoDownloadSize() {
        #expect(TranscriptionModel.appleSpeech.approximateDownloadBytes == 0)
        #expect(TranscriptionModel.appleSpeech.approximateDownloadSize == "-")
        // Every other model has a real size to show.
        #expect(TranscriptionModel.parakeet.approximateDownloadSize == "483 MB")
        #expect(TranscriptionModel.whisperTurbo.approximateDownloadSize == "954 MB")
    }
}
