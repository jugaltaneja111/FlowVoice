# FlowVoice

FlowVoice is a voice dictation and note app for iPhone and Windows. No account is needed; Google sign-in is optional and lets you turn on encrypted sync between your devices.

- **iPhone:** described below.
- **Windows:** a separate C# app with offline speech models, in [`Windows/`](Windows/README.md). The installer is on the [Releases page](https://github.com/jugaltaneja111/FlowVoice/releases).

The iPhone app is a native SwiftUI iOS 17+ voice keyboard, meeting notetaker, and quick-note app inspired by Wispr Flow. Speech-to-text can run on-device with Apple Speech or through ElevenLabs Scribe, with automatic fallback when the device is offline, the API key is missing, or Scribe returns an error. Cleanup still uses the hybrid on-device / OpenAI / Groq pipeline.

The iPhone app is an Xcode project. Neither app is a web app.

## Download the app

1. Open the [Releases page](https://github.com/jugaltaneja111/FlowVoice/releases).
2. Open the latest release at the top of the list.
3. Under **Assets**, download **FlowVoice.ipa**.

That file is not signed with a paid Apple certificate. Sideloadly, Feather, ESign, or Flarestore signs it when you install it. Keep the keyboard extension; do not strip PlugIns.

You can also download the same file from a green GitHub Actions run: open the **Actions** tab, open **Build unsigned IPA**, open a successful run, and download the **FlowVoice-ipa** artifact.

GitHub Actions (`.github/workflows/build-ipa.yml`) runs on a Mac for pushes to `main`, pull requests, and manual runs. It generates the Xcode project from `project.yml`, runs the `FlowVoiceCore` tests, builds Release with signing disabled, ad-hoc signs the keyboard and the app so Flarestore can preserve `group.com.jugaltaneja.flowvoice`, then zips `Payload/` into `FlowVoice.ipa`. A successful main build publishes a release tagged `v` plus `MARKETING_VERSION`. If that release already exists, nothing new is published, so raise the version and update `.github/release-notes.md` to ship a new IPA.

The Windows installer is published by `.github/workflows/windows-preview.yml` on `main`. It joins the iPhone release with the same source. When only the Windows version is raised, it gets its own `windows-v` release with the notes in `.github/windows-release-notes.md`.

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

## Requirements

- macOS with Xcode 15 or later
- iOS 17+ iPhone (keyboard dictation and background audio are device features)
- Apple ID for signing. A free personal team is enough for sideloading
- Optional: ElevenLabs API key for cloud transcription, and an OpenAI or Groq key for cloud cleanup

## Open the project

1. Clone this repository.
2. Open `FlowVoice.xcodeproj` in Xcode. If you prefer to regenerate the project from `project.yml`, install [XcodeGen](https://github.com/yonaskolb/XcodeGen) and run `xcodegen generate`.
3. Select the **FlowVoice** target → **Signing & Capabilities**.
4. Choose your Team for both **FlowVoice** and **FlowVoiceKeyboard**.
5. Confirm both targets include the App Group `group.com.jugaltaneja.flowvoice`. If Xcode asks you to register the group, do that for your team, or change the group ID in:
   - `FlowVoice/Supporting/FlowVoice.entitlements`
   - `FlowVoiceKeyboard/Supporting/FlowVoiceKeyboard.entitlements`
   - `Packages/FlowVoiceCore/Sources/FlowVoiceCore/IPC/SharedContainer.swift`

   Sideloaders such as Flarestore rewrite App Groups from the signing profile. At runtime FlowVoice reads `embedded.mobileprovision` from the app and, inside the keyboard, from the containing `.app`, then uses the first group that can open a shared container. Settings → Diagnostics shows the resolved ID.
6. Connect an iPhone and run the **FlowVoice** scheme.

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

Speech-to-text is chosen separately under Settings → Speech Engine: Apple Speech or ElevenLabs. OpenAI and Groq are used for cleanup, not transcription.

Cloud cleanup defaults:

- OpenAI: `gpt-4o-mini` at `https://api.openai.com/v1`
- Groq: `llama-3.3-70b-versatile` at `https://api.groq.com/openai/v1`

The on-device path works with no account. `WhisperKitHookEngine` is the drop-in point if you later add WhisperKit.

## Keyboard handoff

On iOS 26+, FlowVoice prefers in-keyboard capture adapted from OpenWhispr: a hidden `WKWebView` records the microphone, Apple Speech transcribes the take, and cleanup runs locally or with Apple Foundation Models. If that path fails, FlowVoice falls back to the container-app pattern:

1. Keyboard checks the App Group heartbeat.
2. If the container audio session is idle, the keyboard opens `flowvoice://dictate`.
3. Recording state, partial status, and final cleaned text move through App Group `UserDefaults` / container files.
4. Darwin notifications (`CFNotificationCenterGetDarwinNotifyCenter()`) wake the other process.
5. The keyboard inserts the result with `textDocumentProxy.insertText(...)`.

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
FlowVoice.xcodeproj
project.yml
FlowVoice/                  # SwiftUI app, SwiftData models, App Intents
FlowVoiceKeyboard/          # Custom keyboard extension
Packages/FlowVoiceCore/     # Shared package + unit tests
scripts/generate_xcodeproj.py
scripts/build-ipa.sh
```

## Notes for sideloading

- Use a unique bundle ID if `com.jugaltaneja.flowvoice` is already taken on your team.
- Full Access is required for the keyboard App Group bridge.
- Background Modes → Audio must stay enabled so dictation can continue after the app leaves the foreground.
- Cloud features send audio and text to the provider you configure. Privacy Mode keeps processing on device.
