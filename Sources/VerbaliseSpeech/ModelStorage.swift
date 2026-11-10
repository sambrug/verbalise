import FluidAudio
import Foundation
import VerbaliseCore

/// One engine's loaded model, behind the engine-agnostic facade.
///
/// Each backend is an actor holding its framework's model in memory. The
/// facade (`TranscriptionEngine`) owns loading, phases and the shared log
/// lines; a backend only turns audio into text and logs what is specific to
/// its engine.
protocol SpeechBackend: Sendable {
    func transcribe(_ audio: [Float], settings: Settings) async throws -> String
}

/// Where every model's files live, bundled or downloaded.
///
/// Downloads go explicitly inside the app container, never
/// `~/.cache/huggingface` or FluidAudio's own default: under the sandbox
/// `.applicationSupportDirectory` already resolves into the container, which
/// both satisfies App Store rule 2.5.2 and keeps gigabytes out of the user's
/// home directory where nothing would ever clean them up.
enum ModelStorage {

    /// Application Support/Models inside the container.
    static var root: URL? {
        try? FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        ).appendingPathComponent("Models", isDirectory: true)
    }

    /// WhisperKit lays downloads out as <base>/models/<repo>/<variant>.
    static func whisperFolder(variant: String) -> URL? {
        root?.appendingPathComponent("models/argmaxinc/whisperkit-coreml", isDirectory: true)
            .appendingPathComponent(variant, isDirectory: true)
    }

    /// FluidAudio resolves a repo folder against its parent, so every
    /// FluidAudio model shares this base.
    static var fluidAudioBase: URL? {
        root?.appendingPathComponent("models/FluidInference", isDirectory: true)
    }

    /// The downloaded Parakeet folder — used only when no bundled copy exists
    /// (development builds) or the bundled one has been stripped.
    static var parakeetDownloadFolder: URL? {
        guard let name = TranscriptionModel.parakeet.folderName else { return nil }
        return fluidAudioBase?.appendingPathComponent(name, isDirectory: true)
    }

    /// The small CTC model Parakeet's vocabulary boosting runs alongside the
    /// main model. Downloaded quietly the first time vocabulary is in use.
    static var vocabularyBoostFolder: URL? {
        fluidAudioBase?.appendingPathComponent(
            CtcModels.defaultCacheDirectory(for: .ctc110m).lastPathComponent,
            isDirectory: true
        )
    }

    /// The copy shipped inside the app, if this build has one.
    static func bundledFolder(for model: TranscriptionModel) -> URL? {
        guard let name = model.folderName,
              let url = Bundle.main.url(forResource: name, withExtension: nil, subdirectory: "Models"),
              FileManager.default.fileExists(atPath: url.path)
        else { return nil }
        return url
    }

    /// The download location for a model, whether or not anything is there.
    static func downloadLocation(for model: TranscriptionModel) -> URL? {
        switch model {
        case .appleSpeech: nil
        case .parakeet: parakeetDownloadFolder
        case .whisperTurbo: whisperFolder(variant: TranscriptionModel.whisperTurboVariant)
        }
    }

    /// The downloaded copy, if one exists on disk (complete or not).
    static func downloadFolder(for model: TranscriptionModel) -> URL? {
        guard let folder = downloadLocation(for: model),
              FileManager.default.fileExists(atPath: folder.path)
        else { return nil }
        return folder
    }

    /// Where a model already sits, if it does. Checked before any download.
    ///
    /// The bundled copy comes first: Parakeet ships inside the app, so a fresh
    /// install must be able to dictate immediately rather than waiting on a
    /// download it does not need.
    ///
    /// A downloaded copy only counts when it is *complete*. Quitting the app
    /// mid-download leaves the folder existing but missing files, and a bare
    /// existence check turned that into a permanent wedge: every load trusted
    /// the folder, failed on the missing file, and no download ever restarted
    /// because the folder "existed". The bundled copy is exempt — it shipped
    /// whole inside a signed bundle.
    static func existingFolder(for model: TranscriptionModel) -> URL? {
        if let bundled = bundledFolder(for: model) { return bundled }
        guard let downloaded = downloadLocation(for: model) else { return nil }
        switch model {
        case .appleSpeech:
            return nil
        case .parakeet:
            return AsrModels.modelsExist(at: downloaded, version: ParakeetBackend.version) ? downloaded : nil
        case .whisperTurbo:
            return ModelFolder.isComplete(downloaded) ? downloaded : nil
        }
    }

    /// Deletes Parakeet v3 folders left by earlier builds of this branch.
    static func removeRetiredParakeetModels() {
        for name in TranscriptionModel.retiredParakeetFolders {
            guard let folder = fluidAudioBase?.appendingPathComponent(name, isDirectory: true),
                  FileManager.default.fileExists(atPath: folder.path)
            else { continue }
            do {
                try FileManager.default.removeItem(at: folder)
                log("model: removed retired \(name)")
            } catch {
                log("model: could not remove retired \(name) — \(error.localizedDescription)")
            }
        }
    }

    /// Deletes Whisper folders left by the retired Fast and Accurate tiers.
    static func removeRetiredWhisperModels() {
        for variant in TranscriptionModel.retiredWhisperVariants {
            guard let folder = whisperFolder(variant: variant),
                  FileManager.default.fileExists(atPath: folder.path)
            else { continue }
            do {
                try FileManager.default.removeItem(at: folder)
                log("model: removed retired \(variant)")
            } catch {
                log("model: could not remove retired \(variant) — \(error.localizedDescription)")
            }
        }
    }
}
