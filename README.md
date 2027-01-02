# FlowVoice

FlowVoice is a voice dictation and note app for iPhone, iPad, Windows and Android. No account is needed; Google sign-in is optional and lets you turn on encrypted sync between your devices.

- **iPhone and iPad:** described below.
- **Windows:** a separate C# app with offline speech models, in [`Windows/`](Windows/README.md). The installer is on the [Releases page](https://github.com/jugaltaneja111/FlowVoice/releases).
- **Android:** a separate Kotlin app, in [`Android/`](Android/README.md). The APK is on the same page, in the releases whose names begin with "FlowVoice Android".

The iPhone app is a native SwiftUI iOS 17+ voice keyboard, meeting notetaker, and quick-note app inspired by Wispr Flow. Speech-to-text can run on-device with Apple Speech or a downloadable model (TinyASR or Nemotron), or through ElevenLabs Scribe, with automatic fallback when the device is offline, the API key is missing, or Scribe returns an error. Cleanup still uses the hybrid on-device / OpenAI / Groq pipeline.

The iPhone app is an Xcode project. None of the apps is a web app.

## Download the app

1. Open the [Releases page](https://github.com/jugaltaneja111/FlowVoice/releases).
2. Open the release marked **Latest**.
3. Under **Assets**, download **FlowVoice.ipa**.

That file is not signed with a paid Apple certificate. Sideloadly, Feather, ESign, or Flarestore signs it when you install it. Keep the keyboard extension; do not strip PlugIns.

You can also download the same file from a green GitHub Actions run: open the **Actions** tab, open **Build unsigned IPA**, open a successful run, and download the **FlowVoice-ipa** artifact.

GitHub Actions (`.github/workflows/build-ipa.yml`) runs on a Mac for pushes to `main`, pull requests, and manual runs. It generates the Xcode project from `project.yml`, runs the `FlowVoiceCore` tests, builds Release with signing disabled, ad-hoc signs the keyboard and the app so Flarestore can preserve `group.com.jugaltaneja.flowvoice`, then zips `Payload/` into `FlowVoice.ipa`. A successful main build publishes a release tagged `v` plus `MARKETING_VERSION`. If that release already exists, nothing new is published, so raise the version and update `.github/release-notes.md` to ship a new IPA.

The Windows installer is published by `.github/workflows/windows-preview.yml` on `main`. It joins the iPhone release with the same source. When only the Windows version is raised, it gets its own `windows-v` release with the notes in `.github/windows-release-notes.md`.

The Android app is published by `.github/workflows/android.yml` on `main`, in its own `android-v` release with the notes in `.github/android-release-notes.md`. It is the exact build named in `Android/tested.txt`, and never the latest release, so the links to the iPhone and Windows apps stay.

On a Mac:

```bash
brew install xcodegen
bash scripts/build-ipa.sh
```

## Targets

| Target | Role |
| --- | --- |
| `FlowVoice` | Main SwiftUI app: dictation pad, meetings, notes, personalization, settings, App Intents |
| `FlowVoiceKeyboard` | Lightweight custom keyboard (`UIInputViewController`) that stays within the keyboard memory budget |
| `FlowVoiceCore` | Shared Swift package: models, hybrid router, cloud/on-device providers, cleanup/snippet/dictionary engine, App Group IPC |
| `OfflineSpeech` | Swift package used by the app only: runs the downloaded models, Nemotron with [FluidAudio](https://github.com/FluidInference/FluidAudio) and [TinyASR](https://github.com/dkaraush/tinyasr) with its own library |

## Requirements

- macOS with Xcode 26 or later. `OfflineSpeech` needs Swift 6.2
- [XcodeGen](https://github.com/yonaskolb/XcodeGen), which makes the Xcode project from `project.yml`
- iPhone or iPad with iOS 17 or later (keyboard dictation and background audio are device features)
- Apple ID for signing. A free personal team is enough for sideloading
- Optional: ElevenLabs API key for cloud transcription, and an OpenAI or Groq key for cloud cleanup

## Open the project

1. Clone this repository.
2. Run `brew install xcodegen`, then `bash scripts/get-tinyasr.sh` (builds TinyASR from source into `Packages/OfflineSpeech`) and `xcodegen generate` in the repository folder, and open `FlowVoice.xcodeproj` in Xcode. Do this first: the project file in the repository is out of date and does not include `OfflineSpeech`.
3. Select the **FlowVoice** target → **Signing & Capabilities**.
4. Choose your Team for both **FlowVoice** and **FlowVoiceKeyboard**.
5. Confirm both targets include the App Group `group.com.jugaltaneja.flowvoice`. If Xcode asks you to register the group, do that for your team, or change the group ID in:
   - `FlowVoice/Supporting/FlowVoice.entitlements`
   - `FlowVoiceKeyboard/Supporting/FlowVoiceKeyboard.entitlements`
   - `Packages/FlowVoiceCore/Sources/FlowVoiceCore/IPC/SharedContainer.swift`

   Sideloaders such as Flarestore rewrite App Groups from the signing profile. At runtime FlowVoice reads `embedded.mobileprovision` from the app and, inside the keyboard, from the containing `.app`, then uses the first group that can open a shared container. Settings → Diagnostics shows the resolved ID.
6. Connect an iPhone or iPad and run the **FlowVoice** scheme.

The project intentionally avoids paid-only entitlements such as CloudKit and Push Notifications so it can be signed and sideloaded with a personal team.

## First-run setup on device

1. Launch FlowVoice and allow Microphone and Speech Recognition.
2. Install the keyboard:
   - Settings → General → Keyboard → Keyboards → Add New Keyboard → FlowVoice
   - Open FlowVoice in the keyboard list and enable **Allow Full Access** so the extension can read the shared App Group
3. In any text field, tap the globe key and switch to FlowVoice.
4. Tap the microphone. With Full Access, FlowVoice records in the keyboard, transcribes on device, and inserts cleaned text. If in-keyboard capture is unavailable, the keyboard opens `flowvoice://dictate` and times out after 5 seconds with Retry / Open FlowVoice if the handoff fails.
5. Optional speech setup: Settings → Speech Engine → paste an ElevenLabs API key, tap Test Connection, and pick realtime or batch Scribe models. Custom model IDs override the picker so a future model works with no code change.
6. Optional cleanup setup: Settings → paste an OpenAI or Groq key. Keys are stored in the Keychain. You can override base URL and model names.

## Hybrid AI

`HybridAIRouter` chooses an engine in this order:

- **On-Device Only** or **Offline / Privacy Mode** → Apple `SFSpeechRecognizer` (`requiresOnDeviceRecognition = true`) plus the local cleanup / extractive meeting analyzer
- **Auto** → cloud cleanup when the device is online and a key is present; otherwise on-device
- **Cloud Only** → cloud cleanup, and surfaces a clear error if the device is offline or the key is missing

Speech-to-text is chosen separately under Settings → Transcription: Apple Speech, TinyASR, Nemotron or ElevenLabs. OpenAI and Groq are used for cleanup, not transcription.

Cloud cleanup defaults:

- OpenAI: `gpt-6-luna` at `https://api.openai.com/v1`
- Groq: `openai/gpt-oss-120b` at `https://api.groq.com/openai/v1`

The on-device path works with no account. `WhisperKitHookEngine` is the drop-in point if you later add WhisperKit.

## Keyboard handoff

On iOS 26+, FlowVoice prefers in-keyboard capture adapted from OpenWhispr: a hidden `WKWebView` records the microphone, Apple Speech transcribes the take, and cleanup runs locally or with Apple Foundation Models. If that path fails, FlowVoice falls back to the container-app pattern:

1. Keyboard checks the App Group heartbeat.
2. If the container audio session is idle, the keyboard opens `flowvoice://dictate`.
3. Recording state, partial status, and final cleaned text move through App Group `UserDefaults` / container files.
4. Darwin notifications (`CFNotificationCenterGetDarwinNotifyCenter()`) wake the other process.
5. The keyboard on the screen inserts the result with `textDocumentProxy.insertText(...)` once it is connected to a text box, then checks that the text arrived. iOS says nothing when it drops text, so the keyboard offers **Insert again** when the app's text has not changed. A result that is more than two minutes old is offered instead of typed.

Fields that ask for `numberPad`, `decimalPad` or `asciiCapableNumberPad` get a pad of large number keys. iOS shows its own keyboard for passwords and telephone numbers, and an app can refuse other keyboards altogether.

## App Intents

- **Record Quick Note** (`RecordQuickNoteIntent`)
- **Start Dictation Session** (`StartDictationSessionIntent`)

Both appear in Shortcuts and can be assigned to the Lock Screen or Action Button.

## Tests

Shared logic lives in `FlowVoiceCore` and is covered by `FlowVoiceCoreTests`:

```bash
cd Packages/FlowVoiceCore
swift test
```

The suite covers hybrid routing and fallback, filler / self-correction cleanup, unchanged values and terms in ordinary sentences, the four style presets, dictionary replacement, snippet expansion, keyboard launch timeouts, App Group IPC encoding/decoding, provisioning-profile App Group parsing, and keyboard final-transcript insertion.

On a Mac you can also run the same tests from Xcode by opening `Packages/FlowVoiceCore`.

## Project layout

```
project.yml                 # The Xcode project is generated from this
FlowVoice/                  # SwiftUI app, SwiftData models, App Intents
FlowVoiceKeyboard/          # Custom keyboard extension
Packages/FlowVoiceCore/     # Shared package + unit tests
Packages/OfflineSpeech/     # Downloaded speech models for iPhone and iPad
Windows/                    # Windows app, installer script and its own README
supabase/                   # Database migrations for account sync
scripts/                    # IPA build, publishing, and keyboard and microphone checks
.github/                    # Build workflows and release notes
THIRD_PARTY_NOTICES.md      # Licences of the code, models and data used
```

## Notes for sideloading

- Use a unique bundle ID if `com.jugaltaneja.flowvoice` is already taken on your team.
- Full Access is required for the keyboard App Group bridge.
- Background Modes → Audio must stay enabled so dictation can continue after the app leaves the foreground.
- Cloud features send audio and text to the provider you configure. Privacy Mode keeps processing on device.
