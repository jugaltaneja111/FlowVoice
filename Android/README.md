# FlowVoice for Android

Dictation in any app: a floating microphone appears over whichever keyboard is open, and FlowVoice types what was said, tidied. Version 0.2 also has meeting notes, quick notes, snippets, calendar reminders, and sign-in with sync to the iPhone and Windows apps. It needs Android 11 or later on a 64-bit phone.

## Speech and cleanup

| Engine | Where | Download |
| --- | --- | --- |
| TinyASR | On the phone | about 71 MB |
| Nemotron 3.5 | On the phone | about 680 MB, and about 1 GB of memory while it listens |
| ElevenLabs Scribe | ElevenLabs, with your own key | none |

Recordings leave the phone only for ElevenLabs, and only when it is chosen. Cleanup and meeting summaries use rules on the phone. OpenAI, Groq or any service in OpenAI's format can be chosen for each in Settings with your own key, and then get the text, never the recording.

The two offline engines were compared on January 2, 2027, on the same recordings of real people: 150 sentences each from FLEURS in English and Hindi, and 150 from MUCS 2021 that mix both. The numbers are wrong words in 100.

| | English | Hindi | Hinglish | Hinglish, all in English letters |
| --- | --- | --- | --- | --- |
| TinyASR | 7.8 | 9.9 | 28.0 | 23.3 |
| Nemotron 3.5 | 14.7 | 12.4 | 55.1 | 33.8 |

TinyASR wrote 81% of the English words in the mixed sentences in English letters, and Nemotron 4%. Nemotron writes numbers as words, which counts against it: without those sentences English is 6.8 and 10.8. The MUCS recordings are tutorials from YouTube, and TinyASR learnt mostly from YouTube, so it may have heard some of them before.

## Meetings

`meeting/Recorder.kt` writes the microphone straight to an AAC file in pieces that each stand on their own, so a long meeting never sits in memory and a recording that is cut off can still be read. `MeetingService` keeps it going with the screen off or the app closed. `Transcripts` then turns the file into text a pause at a time, saves each piece, and goes on from there after an interruption.

The recording holds what the phone's microphone hears. Android gives the sound of a call to no ordinary app, and during a call it silences other apps' microphones, so the other people in a call on the same phone cannot be recorded. The app says this before the first recording and while it happens.

Reminders read the calendars already on the phone, after the person allows it. Nothing is asked of Google.

## Sign-in and sync

The same account, address and encryption as on iPhone and Windows (see `supabase/migrations`). Sign-in opens the browser and comes back to `flowvoice://auth/callback`. `sync/SyncEngine.kt` is the engine of `AccountSync.swift` and `SyncEngine.cs`, and the three share their tests and test values. What is different on Android is only `PhoneSide.kt`, which reads and writes this app's own tables.

`checks/account.py` stands in for the account server in the emulator checks. A build for it is made with `-Pcloud=http://10.0.2.2:8787`. No check touches a real account.

## The accessibility permission

Android lets an app type into other apps only with this permission. FlowVoice uses it to see when a keyboard is open, to check that the field is not a password field, to read the text just before the cursor for spacing, and to type. Nothing from the screen is saved or sent. The app says so before it opens Android's settings.

Android's page for the permission also has a switch called Shortcut. It shows Android's own icon with FlowVoice's logo, and a tap on that icon turns FlowVoice's permission off or on. An app can get those taps instead only by asking for the icon to be on the screen all the time (`flagRequestAccessibilityButton`), so FlowVoice leaves it alone, asks people to keep it off, and says what happened when it is tapped.

## Code

- `app/src/main/java/.../text` is the iPhone app's cleanup, written again in Kotlin. The shared Swift code builds for Android, but it would add about 22 MB to the app. `Cases` writes down what the Swift code answers, and the checks compare every answer, so a change on one side alone makes them fail.
- `speech` holds the engines. The offline ones run in their own process, which ends after three quiet minutes to give the memory back.
- `typing` holds the floating button and the text field it types into. `dictation` records and runs a dictation. `meeting`, `calendar` and `sync` are described above. `data` holds settings, keys and everything that is saved. `ui` holds the screens.
- `get-tinyasr.sh` builds TinyASR from a fixed commit. `checks` uses the app in an emulator.

## Build

`.github/workflows/android.yml` builds the APK, checks it in emulators and attaches it to the run. It publishes nothing. To build on a computer with the Android SDK, NDK and Rust:

```
ANDROID_NDK_HOME=... ./get-tinyasr.sh arm64-v8a
./gradlew :app:assembleRelease
```

Without a signing key the build is signed with a throwaway test key, which differs from computer to computer, so Android asks to remove the old version before it installs the next one. For a lasting key set `ANDROID_KEYSTORE_FILE`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS` and `ANDROID_KEY_PASSWORD` in the build environment. On GitHub, add the repository secrets `ANDROID_KEYSTORE_BASE64` (the key file in base64, also read as `ANDROID_KEYSTORE_B64`) and the last three of those names. Builds of pull requests never get them. Never add the key to the repository.
