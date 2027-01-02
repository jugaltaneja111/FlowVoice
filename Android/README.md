# FlowVoice for Android

Dictation in any app: a floating microphone appears over whichever keyboard is open, and FlowVoice types what was said, tidied. It also has meeting notes, quick notes, snippets, calendar reminders, and sign-in with sync to the iPhone and Windows apps. Version 0.3 adds what the iPhone app had and this one lacked, listed below. It needs Android 11 or later on a 64-bit phone.

## Speech and cleanup

| Engine | Where | Download |
| --- | --- | --- |
| TinyASR | On the phone | 30 to 40 MB for one to six languages, and 6 MB once |
| Nemotron 3.5 | On the phone | about 680 MB, and about 1 GB of memory while it listens |
| ElevenLabs Scribe | ElevenLabs, with your own key | none |

Recordings leave the phone only for ElevenLabs, and only when it is chosen. Cleanup and meeting summaries use rules on the phone. OpenAI, Groq or any service in OpenAI's format can be chosen for each in Settings with your own key, and then get the text, never the recording.

The two offline engines were compared on January 2, 2027, on the same recordings of real people: 150 sentences each from FLEURS in English and Hindi, and 150 from MUCS 2021 that mix both. The numbers are wrong words in 100.

| | English | Hindi | Hinglish | Hinglish, all in English letters |
| --- | --- | --- | --- | --- |
| TinyASR | 7.8 | 9.9 | 28.0 | 23.3 |
| Nemotron 3.5 | 14.7 | 12.4 | 55.1 | 33.8 |

TinyASR wrote 81% of the English words in the mixed sentences in English letters, and Nemotron 4%. Nemotron writes numbers as words, which counts against it: without those sentences English is 6.8 and 10.8. The MUCS recordings are tutorials from YouTube, and TinyASR learnt mostly from YouTube, so it may have heard some of them before.

With ElevenLabs the words can also come while the person speaks (`speech/LiveWords.kt`, off by default). The recording is kept aside meanwhile, and if the connection breaks or the words are not confirmed within four seconds, the whole recording is sent in the usual way. Quiet mode makes a whispered recording louder before it is recognised, so it needs the whole recording and turns live words off.

Privacy Mode leaves every choice as it is and keeps recordings and text on the phone anyway: `FlowVoice.rules()` gives the settings as they may be used, and everything that could send something reads those.

## Languages, paragraphs and "scratch that" (0.4)

TinyASR writes 73 languages, in 37 files. `speech/Tongues.kt` lists them as its makers offer them, and `checks/packs.py` compares sizes, checksums and languages with the files on every build. People download the languages they want from a list, see which ones share a file, and turn on the ones they speak. Only those are candidates when the language is detected, phrase by phrase. At most two language models are in memory at a time. English and Hindi were measured on real recordings (above), and Marathi and Gujarati are tried in the emulator with one recording each. The others are as their makers publish them.

Someone who comes from 0.3 keeps the Hindi and English files and the same behaviour, without a download.

Long dictations are split into paragraphs by TinyASR's small model for that, which is in the app (0.8 MB). FlowVoice recognises a dictation phrase by phrase, so paragraphs are found afterwards in the whole text. The engine's C interface has no call for that, so `paragraphs.rs` adds one when `get-tinyasr.sh` builds it. It works on text from every engine.

"Scratch that", said on its own within 15 seconds of a dictation, removes that dictation. `TextField.takeBack` does so only when the same field still has exactly that text right before the cursor. Within a dictation it goes on working on the words before it.

## What came from the iPhone app in 0.3

| On iPhone | Here |
| --- | --- |
| The keyboard's styles, Translate, Proofread and "say what to change" for selected text | FlowVoice in Android's text selection menu, or hold the floating microphone. Text shared to FlowVoice opens the same window. With a text service a style rewords the text; without one it only sets capitals, punctuation and layout, and the window says so |
| Words learned from corrections | The same rules (`text/Learner.kt`). Off until the person turns it on, because it looks at the field for up to a minute after a dictation |
| Edit and rewrite, clean up again, read aloud, favourite styles | The same, in the history |
| Insights | 7, 14 or 30 days, time saved, a daily goal, share the totals |
| Meeting minutes from templates | The same six templates, as PDF or Word |
| Encrypted backup, storage, removing old history | The same file (`data/Backup.kt`), so a backup made on one opens on the other |
| Shortcuts | A long press on the icon, a Quick Settings tile and a small widget. A voice message shared from another app becomes text |
| Words as you speak, model choice, newer models | The same, for ElevenLabs. A service of one's own can also list its models |
| Privacy Mode, light or dark, quiet mode, 120 languages, search in a transcript | The same |

Not here, on purpose: a keyboard with letters, because the floating microphone works over whichever keyboard the person already has; how long the microphone stays ready, and the iPhone keyboard's own diagnostics, which only iOS needs; and On-Device Only, because each service is chosen by itself and Privacy Mode covers the rest.

## Meetings

`meeting/Recorder.kt` writes the microphone straight to an AAC file in pieces that each stand on their own, so a long meeting never sits in memory and a recording that is cut off can still be read. `MeetingService` keeps it going with the screen off or the app closed. `Transcripts` then turns the file into text a pause at a time, saves each piece, and goes on from there after an interruption.

The recording holds what the phone's microphone hears. Android gives the sound of a call to no ordinary app, and during a call it silences other apps' microphones, so the other people in a call on the same phone cannot be recorded. The app says this before the first recording and while it happens.

Reminders read the calendars already on the phone, after the person allows it. Nothing is asked of Google.

## Sign-in and sync

The same account, address and encryption as on iPhone and Windows (see `supabase/migrations`). Sign-in opens the browser and comes back to `flowvoice://auth/callback`. `sync/SyncEngine.kt` is the engine of `AccountSync.swift` and `SyncEngine.cs`, and the three share their tests and test values. What is different on Android is only `PhoneSide.kt`, which reads and writes this app's own tables.

`checks/account.py` stands in for the account server in the emulator checks. A build for it is made with `-Pcloud=http://10.0.2.2:8787`. `checks/services.py` stands in for ElevenLabs and a text service in the same way, with `-Pspeech=http://10.0.2.2:8788`. No check touches a real account or a real service.

## The accessibility permission

Android lets an app type into other apps only with this permission. FlowVoice uses it to see when a keyboard is open, to check that the field is not a password field, to read the text just before the cursor for spacing and for "scratch that", and to type. It reads selected text only when the person holds the button and chooses to edit it, and sends it to a text service only when the edit they pick needs one. While learning is on it looks at a dictation for up to a minute and keeps only a corrected word. It never reads a password field. The app says so before it opens Android's settings.

Android's page for the permission also has a switch called Shortcut. It shows Android's own icon with FlowVoice's logo, and a tap on that icon turns FlowVoice's permission off or on. An app can get those taps instead only by asking for the icon to be on the screen all the time (`flagRequestAccessibilityButton`), so FlowVoice leaves it alone, asks people to keep it off, and says what happened when it is tapped.

## Code

- `app/src/main/java/.../text` is the iPhone app's cleanup, written again in Kotlin. The shared Swift code builds for Android, but it would add about 22 MB to the app. `Cases` writes down what the Swift code answers, and the checks compare every answer, so a change on one side alone makes them fail. It also reads a backup made on Android with the iPhone app's own types and writes it again for Android to open.
- `speech` holds the engines. The offline ones run in their own process, which ends after three quiet minutes to give the memory back.
- `typing` holds the floating button and the text field it types into. `dictation` records and runs a dictation. `meeting`, `calendar` and `sync` are described above. `data` holds settings, keys and everything that is saved. `ui` holds the screens.
- `get-tinyasr.sh` builds TinyASR from a fixed commit, with `paragraphs.rs` added. `checks` uses the app in an emulator.

## Build

`.github/workflows/android.yml` builds the APK, checks it in emulators and attaches it to the run. On `main` it also publishes the build named in `tested.txt`, once, as it is. For a new release, raise the version, test that build on a phone, then put its run, commit and checksum in `tested.txt` and its notes in `.github/android-release-notes.md`. To build on a computer with the Android SDK, NDK and Rust:

```
ANDROID_NDK_HOME=... ./get-tinyasr.sh arm64-v8a
./gradlew :app:assembleRelease
```

Without a signing key the build is signed with a throwaway test key, which differs from computer to computer, so Android asks to remove the old version before it installs the next one. For a lasting key set `ANDROID_KEYSTORE_FILE`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS` and `ANDROID_KEY_PASSWORD` in the build environment. On GitHub, add the repository secrets `ANDROID_KEYSTORE_BASE64` (the key file in base64, also read as `ANDROID_KEYSTORE_B64`) and the last three of those names. Builds of pull requests never get them. Never add the key to the repository.
