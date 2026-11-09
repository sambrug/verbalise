import Foundation

/// Speech model choice: three models, one per engine.
///
/// Replaces the earlier Fast / Balanced / Accurate ladder of Whisper sizes.
/// Parakeet is both quicker and more accurate than every Whisper size on the
/// languages it covers, so a speed-versus-accuracy ladder no longer described
/// the choice; what separates the three now is where the model comes from and
/// which languages it handles.
///
/// `parakeet` is the default and the one shipped inside the app bundle.
/// `appleSpeech` is part of macOS 26 and downloads nothing of ours;
/// `whisperTurbo` downloads on demand for languages Parakeet does not cover.
///
/// The raw values are what the config file stores. They name the engine rather
/// than the tier label, so a later copy change never invalidates a config.
public enum TranscriptionModel: String, CaseIterable, Codable, Sendable {
    case appleSpeech = "apple_speech"
    case parakeet
    case whisperTurbo = "whisper_turbo"

    public var displayName: String {
        switch self {
        case .appleSpeech: "Built-in"
        case .parakeet: "Fast and accurate"
        case .whisperTurbo: "All languages"
        }
    }

    /// Roughly what the download costs. Parakeet's figure is the sum of the
    /// four files FluidAudio fetches for v3 (preprocessor, 6-bit encoder,
    /// decoder, joint) as listed on Hugging Face on 2026-11-08; Whisper's is in
    /// the WhisperKit folder name. Apple's model is part of macOS, so zero.
    public var approximateDownloadBytes: Int64 {
        switch self {
        case .appleSpeech: 0
        case .parakeet: 483_000_000
        case .whisperTurbo: 954_000_000
        }
    }

    /// Shown next to the name so the download cost is visible before choosing.
    /// A bare hyphen for the model that has no download of its own.
    public var approximateDownloadSize: String {
        approximateDownloadBytes == 0 ? "-" : ModelCatalog.sizeText(approximateDownloadBytes)
    }

    /// The underlying model's full name, for the row that already says what
    /// the tier is for. Full names because they are what someone would search
    /// for to learn more, and the tier labels say nothing about the engine.
    public var variantName: String {
        switch self {
        case .appleSpeech: "Apple SpeechAnalyzer"
        case .parakeet: "NVIDIA Parakeet TDT 0.6B v3"
        case .whisperTurbo: "OpenAI Whisper Large v3 Turbo"
        }
    }

    /// One clause naming what the model is for, read against the other two.
    public var summary: String {
        switch self {
        case .appleSpeech: "Fast and native macOS"
        case .parakeet: "Quickest and most accurate"
        case .whisperTurbo: "Every language, slower"
        }
    }

    /// The identifier logs use: which engine, and which model inside it.
    /// Stable across copy changes, so log lines stay greppable.
    public var logName: String {
        switch self {
        case .appleSpeech: "apple-speechanalyzer"
        case .parakeet: "parakeet-tdt-0.6b-v3"
        case .whisperTurbo: Self.whisperTurboVariant
        }
    }

    /// The model that ships inside the bundle.
    public static let bundled: TranscriptionModel = .parakeet

    /// Whether the model can run on this Mac. Apple's speech model is part of
    /// macOS 26; on anything older the row is not shown at all rather than
    /// offered and then refused.
    public var isAvailable: Bool {
        switch self {
        case .appleSpeech:
            ProcessInfo.processInfo.isOperatingSystemAtLeast(
                OperatingSystemVersion(majorVersion: 26, minorVersion: 0, patchVersion: 0)
            ) && ModelLanguages.appleSpeechIsSupported
        case .parakeet, .whisperTurbo:
            true
        }
    }

    /// The models to list, in display order.
    public static var available: [TranscriptionModel] {
        allCases.filter(\.isAvailable)
    }

    /// Maps names written by earlier versions onto today's models.
    ///
    /// Every old Whisper tier (and the Python app's eight keys) lands on
    /// Parakeet: it beats each of them on the languages it covers. Settings
    /// decoding then moves anyone whose language Parakeet cannot handle on to
    /// `whisperTurbo` — that needs the language, which this function never sees.
    static func fromLegacyName(_ raw: String) -> TranscriptionModel? {
        switch raw {
        case "fast", "balanced", "accurate",
             "tiny", "base", "small", "medium", "distil-medium", "distil-large", "turbo", "large":
            .parakeet
        default: nil
        }
    }

    /// Whether a stored value is one of the retired names.
    static func isLegacyName(_ raw: String) -> Bool {
        TranscriptionModel(rawValue: raw) == nil && fromLegacyName(raw) != nil
    }

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        guard let model = TranscriptionModel(rawValue: raw)
                ?? TranscriptionModel.fromLegacyName(raw)
        else {
            throw DecodingError.dataCorrupted(.init(
                codingPath: decoder.codingPath,
                debugDescription: "Unknown transcription_model '\(raw)'"
            ))
        }
        self = model
    }
}

/// Whether the floating pill is shown.
///
/// The Python offered three styles; the opaque `solid` capsule existed as a
/// fallback for macOS versions without Liquid Glass, and with a macOS 14 floor
/// and Tahoe's glass available it is just a worse-looking duplicate. Two states
/// is the honest set.
///
/// Old configs naming `translucent` or `solid` still load, both meaning on —
/// neither should leave a user with no pill and no explanation.
/// How a finished transcript reaches the focused app.
///
/// `auto` is the product: the text is typed (or pasted) for you, which needs
/// the PostEvent grant macOS files under Accessibility. `clipboard` exists
/// for the App Store: the transcript is copied and the user presses Cmd+V --
/// one extra keystroke, but nothing for App Review to object to. It is the
/// prepared fallback if the store build's defence of `auto` fails (2.4.5),
/// and honoured in every build so a config file carries it across variants.
public enum InsertionMode: String, CaseIterable, Codable, Sendable {
    case auto
    case clipboard
}

public enum OverlayStyle: String, CaseIterable, Codable, Sendable {
    case on
    case off

    public var displayName: String {
        self == .on ? "On" : "Off"
    }

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        switch raw {
        case "on", "translucent", "solid": self = .on
        case "off": self = .off
        default:
            throw DecodingError.dataCorrupted(.init(
                codingPath: decoder.codingPath,
                debugDescription: "Unknown overlay_style '\(raw)'"
            ))
        }
    }
}

/// The `advanced:` block of config.example.yaml.
public struct AdvancedSettings: Codable, Equatable, Sendable {
    public var trimSilenceEnabled: Bool = true
    public var streamingTranscribeEnabled: Bool = true
    public var modelIdleUnloadMinutes: Int = 120
    public var fastTypingEnabled: Bool = true
    public var fastTypingMaxChars: Int = 80
    public var clipboardRestoreDelay: Double = 1.5

    public init() {}

    enum CodingKeys: String, CodingKey {
        case trimSilenceEnabled = "trim_silence_enabled"
        case streamingTranscribeEnabled = "streaming_transcribe_enabled"
        case modelIdleUnloadMinutes = "model_idle_unload_minutes"
        case fastTypingEnabled = "fast_typing_enabled"
        case fastTypingMaxChars = "fast_typing_max_chars"
        case clipboardRestoreDelay = "clipboard_restore_delay"
    }

    /// Every key is optional on read so a partial config file -- or one written
    /// by an older version -- keeps its documented default rather than failing
    /// to decode and taking the whole config down with it.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init()
        trimSilenceEnabled = try c.decodeIfPresent(Bool.self, forKey: .trimSilenceEnabled) ?? trimSilenceEnabled
        streamingTranscribeEnabled = try c.decodeIfPresent(Bool.self, forKey: .streamingTranscribeEnabled) ?? streamingTranscribeEnabled
        modelIdleUnloadMinutes = try c.decodeIfPresent(Int.self, forKey: .modelIdleUnloadMinutes) ?? modelIdleUnloadMinutes
        fastTypingEnabled = try c.decodeIfPresent(Bool.self, forKey: .fastTypingEnabled) ?? fastTypingEnabled
        fastTypingMaxChars = try c.decodeIfPresent(Int.self, forKey: .fastTypingMaxChars) ?? fastTypingMaxChars
        clipboardRestoreDelay = try c.decodeIfPresent(Double.self, forKey: .clipboardRestoreDelay) ?? clipboardRestoreDelay
    }
}

/// Mirrors config.example.yaml exactly: same keys, same defaults.
///
/// Persisted as JSON rather than YAML (plan §10 permits the format change;
/// keys and defaults do not change). JSON avoids pulling a YAML parser into
/// the app for a file this small, and stays hand-editable, which is what
/// "Open Config" relies on.
public struct Settings: Codable, Equatable, Sendable {
    public var transcriptionModel: TranscriptionModel = .bundled
    // A two-key default: a single modifier fires on ordinary typing chords
    // (Shift for a capital letter mid-sentence), and an accidental dictation
    // types into whatever has focus. The pair costs nothing to hold and is
    // never pressed by accident.
    public var triggerKey: String = "alt_r+shift_r"
    // The App Store build's trigger: a registered system hotkey rather than a
    // held modifier pair, because the store build may not watch the keyboard
    // (see HotKeyCombo). Present in every build so a config file moves between
    // variants without losing the setting; the direct build simply ignores it.
    public var hotKey: String = HotKeyCombo.defaultCombo.configValue
    public var language: String = "en"
    public var minDuration: Double = 0.5
    public var maxDuration: Double = 300
    public var releaseDelay: Double = 0.05
    public var sampleRate: Int = 16000
    public var soundEnabled: Bool = false
    public var insertionMode: InsertionMode = .auto
    public var overlayStyle: OverlayStyle = .on
    public var vocabulary: [String] = []
    public var phoneticCorrections: [String: String] = [:]
    public var inputDevice: String?
    public var advanced: AdvancedSettings = .init()

    public init() {}

    enum CodingKeys: String, CodingKey {
        case transcriptionModel = "transcription_model"
        case triggerKey = "trigger_key"
        case hotKey = "hotkey"
        case language
        case minDuration = "min_duration"
        case maxDuration = "max_duration"
        case releaseDelay = "release_delay"
        case sampleRate = "sample_rate"
        case soundEnabled = "sound_enabled"
        case insertionMode = "insertion_mode"
        case overlayStyle = "overlay_style"
        case vocabulary
        case phoneticCorrections = "phonetic_corrections"
        case inputDevice = "input_device"
        case advanced
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init()
        transcriptionModel = try c.decodeIfPresent(TranscriptionModel.self, forKey: .transcriptionModel) ?? transcriptionModel
        let storedModelName = try c.decodeIfPresent(String.self, forKey: .transcriptionModel)
        triggerKey = try c.decodeIfPresent(String.self, forKey: .triggerKey) ?? triggerKey
        hotKey = try c.decodeIfPresent(String.self, forKey: .hotKey) ?? hotKey
        language = try c.decodeIfPresent(String.self, forKey: .language) ?? language
        minDuration = try c.decodeIfPresent(Double.self, forKey: .minDuration) ?? minDuration
        maxDuration = try c.decodeIfPresent(Double.self, forKey: .maxDuration) ?? maxDuration
        releaseDelay = try c.decodeIfPresent(Double.self, forKey: .releaseDelay) ?? releaseDelay
        sampleRate = try c.decodeIfPresent(Int.self, forKey: .sampleRate) ?? sampleRate
        soundEnabled = try c.decodeIfPresent(Bool.self, forKey: .soundEnabled) ?? soundEnabled
        insertionMode = try c.decodeIfPresent(InsertionMode.self, forKey: .insertionMode) ?? insertionMode
        overlayStyle = try c.decodeIfPresent(OverlayStyle.self, forKey: .overlayStyle) ?? overlayStyle
        vocabulary = try c.decodeIfPresent([String].self, forKey: .vocabulary) ?? vocabulary
        phoneticCorrections = try c.decodeIfPresent([String: String].self, forKey: .phoneticCorrections) ?? phoneticCorrections
        inputDevice = try c.decodeIfPresent(String.self, forKey: .inputDevice)
        advanced = try c.decodeIfPresent(AdvancedSettings.self, forKey: .advanced) ?? advanced
        migrateModel(storedName: storedModelName)
    }

    /// Keeps a decoded config on a model that can serve it.
    ///
    /// Two cases. A config from before the three-model list names a retired
    /// Whisper tier, which maps to Parakeet — unless the configured language is
    /// one Parakeet cannot transcribe, in which case it maps to Whisper Turbo so
    /// the person keeps dictating in their language. And a config naming the
    /// macOS 26 model, opened on an older macOS (a copied config file), falls
    /// back to Parakeet by the same language rule rather than to nothing.
    mutating func migrateModel(storedName: String?) {
        let fromLegacy = storedName.map(TranscriptionModel.isLegacyName) ?? false
        guard fromLegacy || !transcriptionModel.isAvailable else { return }
        let previous = transcriptionModel
        transcriptionModel = TranscriptionModel.parakeet.supports(language: language)
            ? .parakeet : .whisperTurbo
        log("config: migrated transcription_model \(storedName ?? previous.rawValue) -> \(transcriptionModel.rawValue) language=\(language)")
    }

    /// Selects a model, resetting the language to Automatic when the new
    /// model cannot transcribe the one chosen — so dictation never runs on a
    /// combination that produces nonsense, and the picker never shows a
    /// language it has greyed out as the selection.
    public mutating func select(model: TranscriptionModel) {
        transcriptionModel = model
        if !model.supports(language: language) {
            log("config: language \(language) not supported by \(model.rawValue), resetting to auto")
            language = Language.automaticCode
        }
    }

    /// Parsed trigger, or nil when `triggerKey` is malformed.
    public var triggerCombo: TriggerCombo? {
        TriggerCombo(configValue: triggerKey)
    }

    /// Parsed store-build trigger, or nil when `hotkey` is malformed.
    public var hotKeyCombo: HotKeyCombo? {
        HotKeyCombo(configValue: hotKey)
    }

    /// Phonetic corrections as an ordered list for `TextPipeline`.
    ///
    /// Sorted by key rather than left in file order. Python applies them in
    /// dict-insertion order, which a Swift Dictionary cannot preserve through
    /// decoding; sorting makes the result deterministic instead of dependent on
    /// hash order, which would be worse than either. Only observable when two
    /// rules overlap.
    public var orderedPhoneticCorrections: [(misheard: String, correct: String)] {
        phoneticCorrections
            .sorted { $0.key < $1.key }
            .map { (misheard: $0.key, correct: $0.value) }
    }

    /// The language to request, or nil to let the model detect it.
    ///
    /// Optional because "Automatic" is a real choice rather than a missing
    /// one: Whisper and Parakeet both detect the language when given no code,
    /// which is what a bilingual user wants and what a single-language user
    /// should not pay for. Apple's model cannot detect; its engine resolves
    /// nil to the Mac's own language.
    public var effectiveLanguage: String? {
        language == Language.automaticCode ? nil : language
    }
}

// MARK: - Validation

public struct ValidationResult: Equatable, Sendable {
    public var errors: [String] = []
    public var warnings: [String] = []
    public var isValid: Bool { errors.isEmpty }
}

extension Settings {
    /// Ported from `validate_config` (legacy-python/daemon.py:506), with the same messages so
    /// a user who has seen the Python app's error recognises this one.
    ///
    /// Type-level checks the Python needs (`isinstance(..., int)`) are enforced
    /// by decoding here, so this covers only the range and vocabulary checks
    /// that types cannot express.
    public func validate() -> ValidationResult {
        var result = ValidationResult()

        if triggerCombo == nil {
            let parts = triggerKey.split(separator: "+").map { $0.trimmingCharacters(in: .whitespaces) }
            let invalid = parts.filter { TriggerKey(rawValue: $0) == nil }
            let valid = TriggerKey.allCases.map(\.rawValue).joined(separator: ", ")
            result.errors.append(
                "trigger_key '\(triggerKey)' contains invalid key(s): \(invalid.joined(separator: ", ")). Valid keys: \(valid)"
            )
        }

        if hotKeyCombo == nil {
            result.errors.append(
                "hotkey '\(hotKey)' isn't a valid shortcut. Use modifiers+key like "
                + "'alt+d' or 'cmd+shift+9', or a bare function key like 'f6'."
            )
        }

        if minDuration < 0 {
            result.errors.append("min_duration must be a positive number, got \(minDuration)")
        }
        if sampleRate <= 0 {
            result.errors.append("sample_rate must be a positive integer, got \(sampleRate)")
        }
        if maxDuration <= minDuration {
            result.errors.append("max_duration must be greater than min_duration, got \(maxDuration)")
        }
        if advanced.modelIdleUnloadMinutes < 0 {
            result.errors.append("model_idle_unload_minutes must be 0 or greater, got \(advanced.modelIdleUnloadMinutes)")
        }
        if advanced.fastTypingMaxChars < 0 {
            result.errors.append("fast_typing_max_chars must be 0 or greater, got \(advanced.fastTypingMaxChars)")
        }
        if advanced.clipboardRestoreDelay < 0 {
            result.errors.append("clipboard_restore_delay must be 0 or greater, got \(advanced.clipboardRestoreDelay)")
        }

        // Warnings: valid, but probably not what the user meant.
        if releaseDelay > 1 {
            result.warnings.append("release_delay of \(releaseDelay)s is unusually long; text will feel slow to appear")
        }
        if phoneticCorrections.keys.contains(where: { $0.isEmpty }) {
            result.warnings.append("phonetic_corrections contains an empty key, which will be ignored")
        }

        return result
    }
}
