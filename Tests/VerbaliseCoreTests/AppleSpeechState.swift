import Foundation
@testable import VerbaliseCore

/// Test access to the one piece of process-wide state the model list reads:
/// what macOS reported about Apple's speech model.
///
/// `ModelLanguages` keeps that in a global, and Swift Testing runs suites in
/// parallel, so a test that flips it could change another test's model list
/// halfway through an assertion. Every test whose outcome depends on Apple's
/// availability or language list goes through `with`, which holds one lock for
/// the whole body and puts the state back afterwards.
enum AppleSpeechState {

    private static let lock = NSLock()

    /// Whether this machine is new enough for Apple's model at all. Tests
    /// compute their expectation from this rather than assuming the version
    /// the suite happens to run on.
    static let isMacOS26OrLater = ProcessInfo.processInfo.isOperatingSystemAtLeast(
        OperatingSystemVersion(majorVersion: 26, minorVersion: 0, patchVersion: 0)
    )

    /// What the model list should do with Apple's row given what macOS
    /// reported: shown only on macOS 26 and only when the hardware supports it.
    static func expectedAvailability(isSupported: Bool) -> Bool {
        isMacOS26OrLater && isSupported
    }

    /// Runs `body` with Apple's state set as given, then restores it.
    ///
    /// The language codes cannot be restored to "not asked yet" (the setter
    /// takes a set, not an optional), so a test that started from that state is
    /// left with every picker language allowed, which is the nearest thing:
    /// nothing is greyed out either way.
    @discardableResult
    static func with<T>(
        codes: Set<String> = ["de", "en", "es", "fr", "it"],
        isSupported: Bool = true,
        _ body: () throws -> T
    ) rethrows -> T {
        lock.lock()
        defer { lock.unlock() }

        let previousCodes = ModelLanguages.appleSpeechCodes
        let previousSupported = ModelLanguages.appleSpeechIsSupported
        defer {
            ModelLanguages.recordAppleSpeech(
                codes: previousCodes ?? Set(Language.common.map(\.code)),
                isSupported: previousSupported
            )
        }

        ModelLanguages.recordAppleSpeech(codes: codes, isSupported: isSupported)
        return try body()
    }
}
