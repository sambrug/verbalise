// swift-tools-version: 6.1
//
// Verbalise — on-device dictation for macOS.
//
// SwiftPM rather than an .xcodeproj is deliberate: this machine has only the
// Command Line Tools, so `xcodebuild` does not exist. Everything the app needs
// -- AppKit, SwiftUI, AVFoundation, CoreGraphics, codesign, Swift Testing --
// is available under CLT, so the package builds, tests, signs, and sandboxes
// without Xcode. `project.yml` regenerates an equivalent .xcodeproj for anyone
// who does have Xcode; it is not required to build.
//
// Swift Testing lives outside the default search path under CLT. scripts/test.sh
// passes the -F flags that make `swift test` find it.

import PackageDescription

let package = Package(
    name: "Verbalise",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Verbalise", targets: ["Verbalise"]),
        .library(name: "VerbaliseCore", targets: ["VerbaliseCore"]),
        // A product, not just a target, so the Xcode app target can depend on
        // it. project.yml consumes this package rather than re-listing its
        // sources, which is what stops the two builds disagreeing about what
        // the modules are.
        .library(name: "VerbaliseSpeech", targets: ["VerbaliseSpeech"]),
    ],
    dependencies: [
        // WhisperKit. `argmaxinc/argmax-oss-swift` and `argmaxinc/WhisperKit`
        // are the same repository -- identical tags and commit SHAs -- which
        // resolves the open question in plan §4. Pinned rather than ranged:
        // the model-name mapping in TranscriptionEngine is tied to what a
        // specific release publishes.
        .package(url: "https://github.com/argmaxinc/WhisperKit", exact: "1.1.0"),
        // FluidAudio runs NVIDIA's Parakeet on the Neural Engine. Pinned for
        // the same reason as WhisperKit: the model folder names and the
        // vocabulary-boosting API are tied to a specific release. `traits: []`
        // opts out of its text-to-speech, speaker-diarisation and
        // text-normalisation extras, none of which Verbalise uses -- they are
        // a prebuilt binary and several megabytes of resources the app would
        // otherwise ship for nothing. Trait syntax is why the tools version
        // above is 6.1.
        .package(url: "https://github.com/FluidInference/FluidAudio", exact: "0.18.3", traits: []),
    ],
    targets: [
        // All logic lives here so the test target can reach it. The plan's
        // dependency seams (§3) are declared in this module.
        //
        // Deliberately dependency-free: the recovery tests exercise this
        // module and must stay fast to build and run. Nothing here should
        // ever import WhisperKit.
        .target(name: "VerbaliseCore"),

        // The WhisperKit adapter, isolated so the heavy dependency stays out
        // of the logic module and its test cycle.
        .target(
            name: "VerbaliseSpeech",
            dependencies: [
                "VerbaliseCore",
                .product(name: "WhisperKit", package: "WhisperKit"),
                .product(name: "FluidAudio", package: "FluidAudio"),
            ]
        ),

        // Thin shell: lifecycle, wiring, and the AppKit surface.
        .executableTarget(
            name: "Verbalise",
            dependencies: ["VerbaliseCore", "VerbaliseSpeech"]
        ),

        // Developer tool, not shipped: times the speech models on a set of
        // clips through the app's own transcription path.
        .executableTarget(
            name: "VerbaliseBench",
            dependencies: [
                "VerbaliseCore",
                "VerbaliseSpeech",
                .product(name: "FluidAudio", package: "FluidAudio"),
            ]
        ),

        .testTarget(
            name: "VerbaliseCoreTests",
            dependencies: ["VerbaliseCore"],
            resources: [.copy("Fixtures")]
        ),
    ],
    swiftLanguageModes: [.v6]
)
