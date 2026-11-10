# Verbalise

Hold a key, talk, let go. The text appears where you were typing.

Everything runs on your Mac. No account, no API key, and nothing you say is
sent anywhere.

Requires macOS 14 or later on Apple Silicon.

## Install

```bash
make signing-cert                  # once per machine
./scripts/fetch-default-model.sh   # optional: bundle Parakeet Ultra (~630 MB)
make app
make install
```

Without the fetch step the app still works; it downloads the default model on
first launch instead of shipping with it. If `make install` reports
"Permission denied", macOS is blocking your terminal from replacing an app:
allow it under System Settings ▸ Privacy & Security ▸ App Management.

Open it, grant the three permissions it asks for, and a waveform icon appears
in the menu bar.

The first time a speech model is used, macOS compiles it for the Neural
Engine — a one-off step that takes about ten seconds for Parakeet and a few
minutes for Whisper. The menu bar icon pulses gently while it happens, and the
menu says what's going on. After that, loads take a fraction of a second.

## Using it

Hold Right Option + Right Shift, speak, release. Escape cancels without
typing anything.

Long dictations are transcribed in chunks while you talk, so the wait after
you let go stays at a second or two however long you spoke.

The trigger key is configurable — a pair like the default, or any single
modifier such as Right Shift.

## Permissions

macOS asks for three, one at a time:

- **Microphone** — records while you hold the key
- **Input Monitoring** — notices the key being held
- **Accessibility** — types the text into the app you're in

Settings ▸ Permissions tracks all three and updates as you grant them.

Grants are tied to where the app lives, so if you move it you'll be asked
again.

## Settings

⌘, from the menu bar icon.

| Pane | |
|---|---|
| General | Login item, overlay, sounds, usage totals, config file, log |
| Dictation | Trigger key, microphone, live input level |
| Speech Model | Which model, and the language |
| Vocabulary | Terms to favour, and corrections for words it mishears |
| Permissions | The three grants |

Three models are available: Built-in (Apple SpeechAnalyzer, macOS 26 and
later), Fast and accurate (Moondream Parakeet Ultra, a retrained NVIDIA Parakeet TDT 0.6B v3,
included with the app)
and All languages (OpenAI Whisper Large v3 Turbo). Built-in and Fast and
accurate cover fewer languages; the language picker greys out the rest while
either is selected. Models download and compile in the background, and
switching to one that isn't ready yet is safe: dictation keeps using the
current model and swaps over on its own the moment the new one is ready.
Cancelling that download puts the selection back where it was.

## Configuration

Settings ▸ General ▸ Open Configuration File, or:

```
~/Library/Containers/com.sambruggen.verbalise/Data/Library/Application Support/config.json
```

| Setting | Default | |
|---|---|---|
| `transcription_model` | `parakeet` | `apple_speech`, `parakeet` or `whisper_turbo`; the old `fast`, `balanced` and `accurate` move to `parakeet` (or `whisper_turbo` for a language Parakeet lacks) |
| `trigger_key` | `alt_r+shift_r` | Single key or combination, e.g. `shift_r` |
| `language` | `en` | ISO 639-1 code, or `auto` |
| `min_duration` | `0.5` | Shorter recordings are discarded |
| `max_duration` | `300` | Auto-stops at this length |
| `release_delay` | `0.05` | Pause after release before inserting |
| `sample_rate` | `16000` | |
| `sound_enabled` | `false` | Tone on start and stop |
| `overlay_style` | `on` | `on` or `off` |
| `vocabulary` | `[]` | Terms to bias recognition toward |
| `phonetic_corrections` | `{}` | Whole-word replacements applied after transcribing |
| `input_device` | `null` | Microphone name; `null` follows the system default |

Under `advanced:`

| Setting | Default | |
|---|---|---|
| `trim_silence_enabled` | `true` | Trim silence from each end |
| `streaming_transcribe_enabled` | `true` | Transcribe in chunks while you speak |
| `model_idle_unload_minutes` | `120` | Release the model from memory when idle; `0` never |
| `fast_typing_enabled` | `true` | Type short results instead of pasting |
| `fast_typing_max_chars` | `80` | Threshold for the keystroke path |
| `clipboard_restore_delay` | `1.5` | Seconds before your clipboard is put back |

Trigger keys: `shift_r`, `shift_l`, `ctrl_r`, `ctrl_l`, `alt_r`, `alt_l`,
`cmd_r`. Join with `+` for a combination.

## Troubleshooting

Settings ▸ General ▸ Show Log.

The log records millisecond timestamps and a recording ID. Streaming chunks have
separate IDs within the recording. It includes capture startup and callback gaps,
audio levels, chunk backlog, model loading, vocabulary token count, each recognition
attempt and retry reason, model-stage timings, text-cleaning counts, and insertion
outcomes. Thermal state and Low Power Mode help explain changes between runs.
Dictated text, vocabulary contents and clipboard contents are not logged.

`stop_to_handoff_s` measures the wait from the app receiving the release event until
it posts the paste/typing events or copies the result. It cannot measure when the
destination app displays the text. `transcription_wait_s` is the portion spent
waiting for unfinished recognition after recording stops. A `retry_requested`
attempt can be the last permitted attempt; the transcription summary's `retries`
counts completed retry attempts. Model-stage timings can overlap, so do not add
them together to calculate elapsed time. Thermal values are 0 (normal), 1 (fair),
2 (serious) and 3 (critical).

Logs live in `~/Library/Containers/com.sambruggen.verbalise/Data/Library/Logs/`.
The current `verbalise.log` rotates at 10 MiB, retaining three archives named
`verbalise.log.1` through `.3`; `.1` is the most recent. File writes run in the
background, with no per-token or per-audio-buffer logging.

**The trigger key does nothing.** Input Monitoring isn't granted. Check
Settings ▸ Permissions.

**It records but nothing is typed.** Accessibility isn't granted.

**The menu bar icon is pulsing and dictation is refused.** The model in use is
still downloading or compiling. Click the status line in the menu for
details; it opens the Speech Model pane.

**The first dictation after a few hours is slow.** The model unloaded and is
reloading while you speak.

**The pill won't go away.** Press Escape.

```bash
BIN="/Applications/Verbalise.app/Contents/MacOS/Verbalise"
$BIN --list-devices    # what CoreAudio can see
$BIN --warm-model      # download and load the configured model
$BIN --test-capture    # exercise the audio path with no keypress
$BIN --settings        # launch with Settings open
```

## Development

```bash
make test        # the test suite (no Xcode required)
make run         # build and launch
make xcodeproj   # generate an .xcodeproj (needs xcodegen)
```

SwiftPM builds and tests everything without Xcode. The Xcode project is only
needed for an App Store archive. Under the Command Line Tools the scripts build
against the macOS 26 SDK: the macOS 27 SDK's SwiftUI needs macro plugins that
only Xcode ships.

To compare speech models on speed and accuracy, `VerbaliseBench` runs a set of
clips through the app's own transcription path:

```bash
swift run -c release VerbaliseBench manifest.json out/ parakeet whisper_turbo
```

The manifest lists clips (16 kHz WAV) with their reference text; each model
writes its transcripts and per-clip timings to `out/` for scoring. On a
350-clip set (LibriSpeech and FLEURS, November 2026) Parakeet Ultra made 3.4%
word errors at 141x realtime, Whisper Large v3 Turbo 4.2% at 4.7x, and Apple
SpeechAnalyzer 4.3% at 28x.

## Licence

[MIT](LICENSE).

| | |
|---|---|
| [WhisperKit](https://github.com/argmaxinc/WhisperKit) | MIT, © 2024 argmax, inc. |
| Whisper models | MIT, © OpenAI |
| [FluidAudio](https://github.com/FluidInference/FluidAudio) | Apache 2.0, © FluidInference |
| [Parakeet Ultra](https://huggingface.co/moondream/parakeet-ultra) model, post-trained from NVIDIA's [Parakeet TDT 0.6B v3](https://huggingface.co/nvidia/parakeet-tdt-0.6b-v3); Core ML conversion by [FluidInference](https://huggingface.co/FluidInference/parakeet-ultra-coreml) | CC BY 4.0, © Moondream and NVIDIA |
| [Parakeet TDT-CTC 110M](https://huggingface.co/nvidia/parakeet-tdt_ctc-110m) model (vocabulary boosting), Core ML conversion by [FluidInference](https://huggingface.co/FluidInference/parakeet-ctc-110m-coreml) | CC BY 4.0, © NVIDIA |
