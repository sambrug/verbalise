import Foundation
import Testing

@testable import VerbaliseCore

/// The Speech Model pane's state table.
///
/// Worth testing apart from the window because four independent signals feed
/// one row -- active, on disk, downloading, progress known -- and the
/// combinations that matter are the ones a screenshot never shows you.
/// "Active" is the model dictation uses right now; while a switch is staged
/// it differs from the checkmarked selection, which is the view's concern.
@Suite("Model catalog")
struct ModelCatalogTests {

    @Test("One row per available model, in a stable order")
    func rowsCoverEveryAvailableModel() {
        // Apple's model is listed first where macOS 26 and the hardware allow
        // it, and not at all elsewhere: a row that is offered and then refused
        // is worse than no row.
        for supported in [true, false] {
            AppleSpeechState.with(isSupported: supported) {
                let rows = ModelCatalog.rows(active: .parakeet, downloaded: [.parakeet])
                let expected: [TranscriptionModel] =
                    AppleSpeechState.expectedAvailability(isSupported: supported)
                    ? [.appleSpeech, .parakeet, .whisperTurbo]
                    : [.parakeet, .whisperTurbo]
                #expect(rows.map(\.model) == expected, "supported=\(supported)")
                #expect(rows.map(\.model) == TranscriptionModel.available)
            }
        }
    }

    @Test("The active model on disk is the one in use")
    func selectedAndPresentIsInUse() {
        let rows = ModelCatalog.rows(active: .parakeet, downloaded: [.parakeet])
        let parakeet = rows.first { $0.model == .parakeet }
        #expect(parakeet?.availability == .inUse)
        #expect(parakeet?.badge == "In use")
        // A badge, not a button: there is nothing to do to a model already in
        // use, and offering an action implies otherwise.
        #expect(parakeet?.action == nil)
    }

    @Test("A downloaded model that is not active is one click away")
    func downloadedButUnselectedIsReady() {
        let rows = ModelCatalog.rows(active: .parakeet, downloaded: [.parakeet, .whisperTurbo])
        let turbo = rows.first { $0.model == .whisperTurbo }
        #expect(turbo?.availability == .ready)
        #expect(turbo?.badge == nil)
        // Nothing marked removable, so selecting the row is the whole
        // interaction.
        #expect(turbo?.action == nil)
    }

    @Test("A downloaded model that is not in use can be removed")
    func downloadedAndUnselectedOffersRemove() {
        // Without this the downloaded Whisper model is a gigabyte that only
        // deleting the whole app reclaims.
        let rows = ModelCatalog.rows(
            active: .parakeet,
            downloaded: [.parakeet, .whisperTurbo],
            removable: [.whisperTurbo]
        )
        let turbo = rows.first { $0.model == .whisperTurbo }
        #expect(turbo?.availability == .ready)
        #expect(turbo?.action == .remove)
        #expect(turbo?.action?.title == "Remove")
        #expect(turbo?.action?.isDestructive == true)
    }

    @Test("The model in use is never offered for removal")
    func inUseIsNotRemovable() {
        // Deleting the loaded model's files would leave the next dictation
        // with nothing to transcribe with.
        let rows = ModelCatalog.rows(
            active: .whisperTurbo,
            downloaded: [.whisperTurbo],
            removable: [.whisperTurbo]
        )
        #expect(rows.first { $0.model == .whisperTurbo }?.action == nil)
    }

    @Test("A bundled model offers no removal even though it is downloaded")
    func bundledIsNotRemovable() {
        // It lives in the app bundle, which is read-only under the sandbox and
        // is what makes a fresh install work offline.
        let rows = ModelCatalog.rows(
            active: .whisperTurbo,
            downloaded: [.whisperTurbo, .parakeet],
            removable: []
        )
        #expect(rows.first { $0.model == .parakeet }?.action == nil)
        #expect(rows.first { $0.model == .parakeet }?.isRemovable == false)
    }

    @Test("A download in flight is never mistaken for something to remove")
    func downloadingIsNotRemovable() {
        let rows = ModelCatalog.rows(
            active: .parakeet,
            downloaded: [.parakeet],
            downloading: [.whisperTurbo: 0.3],
            removable: [.whisperTurbo]
        )
        #expect(rows.first { $0.model == .whisperTurbo }?.action == .cancel)
    }

    @Test("A model that is not on disk offers a download")
    func absentOffersDownload() {
        let rows = ModelCatalog.rows(active: .parakeet, downloaded: [.parakeet])
        let turbo = rows.first { $0.model == .whisperTurbo }
        #expect(turbo?.availability == .absent)
        #expect(turbo?.action == .download)
        #expect(turbo?.action?.title == "Download")
        #expect(turbo?.progress == nil)
    }

    @Test("A download in flight offers a cancel and a progress bar")
    func downloadingOffersCancel() {
        let rows = ModelCatalog.rows(
            active: .parakeet,
            downloaded: [.parakeet],
            downloading: [.whisperTurbo: 0.62]
        )
        let turbo = rows.first { $0.model == .whisperTurbo }
        #expect(turbo?.availability == .downloading(fraction: 0.62))
        #expect(turbo?.action == .cancel)
        #expect(turbo?.progress == 0.62)
        #expect(turbo?.isDownloading == true)
    }

    @Test("Downloading another model does not disturb the one in use")
    func downloadingDoesNotStealInUse() {
        // The whole point of separating download from selection: dictation must
        // keep working with the current model while a larger one is fetched.
        let rows = ModelCatalog.rows(
            active: .parakeet,
            downloaded: [.parakeet],
            downloading: [.whisperTurbo: 0.62]
        )
        #expect(rows.first { $0.model == .parakeet }?.availability == .inUse)
    }

    @Test("The active model mid-download reads as downloading, not in use")
    func selectedWhileDownloadingIsNotInUse() {
        // Calling it "In use" while it cannot transcribe anything is exactly
        // what makes the first dictation after a switch look like a hang.
        let rows = ModelCatalog.rows(
            active: .whisperTurbo,
            downloaded: [.parakeet],
            downloading: [.whisperTurbo: 0.1]
        )
        let turbo = rows.first { $0.model == .whisperTurbo }
        #expect(turbo?.availability == .downloading(fraction: 0.1))
        #expect(turbo?.badge == nil)
    }

    @Test("A model mid first-use compile reads as compiling, not in use")
    func compilingIsNotInUse() {
        // Same honesty as the downloading case: "In use" on a model that
        // cannot yet transcribe anything is what makes the multi-minute
        // Neural Engine compile look like a hang.
        let rows = ModelCatalog.rows(
            active: .parakeet,
            downloaded: [.parakeet],
            compiling: [.parakeet]
        )
        let parakeet = rows.first { $0.model == .parakeet }
        #expect(parakeet?.availability == .compiling)
        #expect(parakeet?.badge == "Compiling…")
        #expect(parakeet?.action == nil)
        #expect(parakeet?.isCompiling == true)
        #expect(parakeet?.progress == nil, "the compile has no measurable progress")
    }

    @Test("The compile only marks the models actually compiling")
    func compilingDoesNotSpread() {
        let rows = ModelCatalog.rows(
            active: .parakeet,
            downloaded: [.parakeet, .whisperTurbo],
            compiling: [.parakeet]
        )
        #expect(rows.first { $0.model == .whisperTurbo }?.availability == .ready)
        #expect(rows.first { $0.model == .whisperTurbo }?.isCompiling == false)
    }

    @Test("A staged switch keeps the old model in use while the new one compiles")
    func backgroundCompileShows() {
        // The staged-switch contract: selecting a model that still needs its
        // download or compile keeps dictation on the current model, so the
        // pane must show the old model as in use and the new one as working —
        // never a "Ready" it cannot yet honour.
        let rows = ModelCatalog.rows(
            active: .parakeet,
            downloaded: [.parakeet, .whisperTurbo],
            compiling: [.whisperTurbo]
        )
        #expect(rows.first { $0.model == .parakeet }?.availability == .inUse)
        #expect(rows.first { $0.model == .whisperTurbo }?.availability == .compiling)
    }

    @Test("A download whose size is not yet known still reads as a download")
    func unknownProgressIsStillDownloading() {
        let rows = ModelCatalog.rows(
            active: .parakeet,
            downloaded: [.parakeet],
            downloading: [.whisperTurbo: Double?.none]
        )
        let turbo = rows.first { $0.model == .whisperTurbo }
        #expect(turbo?.isDownloading == true)
        #expect(turbo?.progress == nil)   // Indeterminate bar, not a bar at zero.
        #expect(turbo?.action == .cancel)
        #expect(turbo?.detail.hasSuffix("Downloading…") == true)
    }

    @Test("A failed attempt keeps its message on the row until a retry starts")
    func failureShowsOnItsRow() {
        // A failed download that silently flips back to "Download" looks like
        // the click never registered. The row keeps the reason, and the
        // Download button doubles as the retry.
        let rows = ModelCatalog.rows(
            active: .parakeet,
            downloaded: [.parakeet],
            failures: [.whisperTurbo: "The Internet connection appears to be offline."]
        )
        let turbo = rows.first { $0.model == .whisperTurbo }
        #expect(turbo?.failure == "The Internet connection appears to be offline.")
        #expect(turbo?.action == .download)
        // Only the model that failed carries the message.
        #expect(rows.first { $0.model == .parakeet }?.failure == nil)
    }

    @Test("Apple's model, reported as present, offers nothing to download or remove")
    func appleRowHasNoActions() {
        // It is part of macOS: there is no copy of ours to fetch or to
        // reclaim, so once the caller counts it as present the row is just
        // something to select.
        AppleSpeechState.with(isSupported: true) {
            let rows = ModelCatalog.rows(
                active: .parakeet,
                downloaded: [.parakeet, .appleSpeech],
                removable: []
            )
            let apple = rows.first { $0.model == .appleSpeech }
            #expect((apple != nil) == AppleSpeechState.isMacOS26OrLater)
            if let apple {
                #expect(apple.availability == .ready)
                #expect(apple.action == nil)
                #expect(apple.badge == nil)
                #expect(apple.isRemovable == false)
            }
        }
    }

    @Test("A development build with nothing on disk offers a download for each model")
    func nothingDownloadedOffersEverything() {
        // The bundled model is only bundled in a release build; a dev build
        // starts empty and must not claim otherwise. Apple's model is left
        // out: it has no files, so whether it counts as downloaded is the
        // caller's to say.
        let rows = ModelCatalog.rows(active: .parakeet, downloaded: [])
            .filter { $0.model.hasOwnFiles }
        #expect(rows.map(\.model) == [.parakeet, .whisperTurbo])
        #expect(rows.allSatisfy { $0.availability == .absent })
        #expect(rows.allSatisfy { $0.action == .download })
    }

    // MARK: - Copy

    @Test("Every model's detail names what it is for, the engine and the size")
    func detailPairsSummaryWithSize() {
        // Built directly rather than through `rows`, so the copy does not
        // depend on whether this Mac lists Apple's model.
        func row(_ model: TranscriptionModel) -> ModelRow {
            ModelRow(model: model, availability: .ready)
        }
        #expect(row(.appleSpeech).title == "Built-in")
        #expect(row(.appleSpeech).detail == "Fast and native macOS · Apple SpeechAnalyzer · -")

        #expect(row(.parakeet).title == "Fast and accurate")
        #expect(
            row(.parakeet).detail
                == "Quickest and most accurate · NVIDIA Parakeet TDT 0.6B v3 · 483 MB"
        )

        #expect(row(.whisperTurbo).title == "All languages")
        #expect(
            row(.whisperTurbo).detail
                == "Every language, slower · OpenAI Whisper Large v3 Turbo · 954 MB"
        )
    }

    @Test("The copy reaches the rows the list builds")
    func rowsCarryTheCopy() {
        let rows = ModelCatalog.rows(active: .parakeet, downloaded: [.parakeet])
        let parakeet = rows.first { $0.model == .parakeet }
        #expect(parakeet?.title == "Fast and accurate")
        #expect(parakeet?.detail == "Quickest and most accurate · NVIDIA Parakeet TDT 0.6B v3 · 483 MB")
        let turbo = rows.first { $0.model == .whisperTurbo }
        #expect(turbo?.title == "All languages")
        #expect(turbo?.detail == "Every language, slower · OpenAI Whisper Large v3 Turbo · 954 MB")
    }

    @Test("A download in flight swaps the size for the progress")
    func downloadingDetailShowsProgress() {
        let row = ModelRow(model: .whisperTurbo, availability: .downloading(fraction: 0.5))
        #expect(row.detail
            == "Every language, slower · OpenAI Whisper Large v3 Turbo · 477 of 954 MB downloaded")
    }

    @Test("Every model names its underlying engine in full")
    func variantNamesAreDistinct() {
        let names = TranscriptionModel.allCases.map(\.variantName)
        #expect(Set(names).count == names.count)
        // Named in full, with the maker, rather than abbreviated: "Turbo" on
        // its own says nothing to someone who does not already know what is
        // under the app.
        #expect(TranscriptionModel.appleSpeech.variantName.hasPrefix("Apple "))
        #expect(TranscriptionModel.parakeet.variantName.hasPrefix("NVIDIA "))
        #expect(TranscriptionModel.whisperTurbo.variantName.hasPrefix("OpenAI "))
    }

    @Test("The three summaries are parallel, not one-off descriptions")
    func summariesAreParallel() {
        // They are read against each other, so they must be comparable: same
        // shape, no trailing sentence, and none of them describing packaging
        // instead of performance.
        for model in TranscriptionModel.allCases {
            #expect(!model.summary.hasSuffix("."))
            #expect(!model.summary.contains("Included"))
            #expect(model.summary.first?.isUppercase == true)
        }
    }

    @Test("Progress reads as one measurement in the total's unit")
    func progressTextUsesOneUnit() {
        #expect(
            ModelCatalog.progressText(for: .whisperTurbo, fraction: 0.633)
                == "604 of 954 MB downloaded"
        )
        #expect(
            ModelCatalog.progressText(for: .parakeet, fraction: 0.4)
                == "193 of 483 MB downloaded"
        )
    }

    @Test("Progress with no known total says so rather than showing zero")
    func progressTextWithoutFraction() {
        #expect(ModelCatalog.progressText(for: .whisperTurbo, fraction: nil) == "Downloading…")
    }

    @Test("Progress outside 0...1 is clamped")
    func progressTextClamps() {
        // WhisperKit's Progress has reported fractions slightly over 1 on
        // completion; a row reading more than its own total would be a
        // visible embarrassment.
        #expect(ModelCatalog.progressText(for: .whisperTurbo, fraction: 1.4)
            == "954 of 954 MB downloaded")
        #expect(ModelCatalog.progressText(for: .whisperTurbo, fraction: -2)
            == "0 of 954 MB downloaded")
    }

    @Test("Sizes pick their unit from the magnitude")
    func sizeTextPicksUnit() {
        #expect(ModelCatalog.sizeText(216_000_000) == "216 MB")
        #expect(ModelCatalog.sizeText(483_000_000) == "483 MB")
        #expect(ModelCatalog.sizeText(954_000_000) == "954 MB")
        #expect(ModelCatalog.sizeText(3_000_000_000) == "3.0 GB")
        #expect(ModelCatalog.sizeText(1_000_000_000) == "1.0 GB")
        #expect(ModelCatalog.sizeText(999_000_000) == "999 MB")
    }
}
