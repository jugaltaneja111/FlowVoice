# FlowVoice Windows 0.9.1 preview

Exit the old version from the tray and install over it. No account is needed. Google sign-in is optional. It lets you turn on encrypted sync in Settings, Account. Without sync, history and notes stay on this PC.

TinyASR listens only for the languages switched on under Models → Languages. The other local models detect the language when the language code is blank. A fixed code such as hi makes Nemotron fail on English. Clear a previously saved code in Settings → Speech for unrestricted detection. One-word recordings can be misidentified.

## First offline run

1. Open Models → Languages and download the languages you speak. TinyASR reads them, and dictation uses it at once if nothing else is set up. Nemotron is a larger alternative for Hindi, English and mixed speech. It often writes English words in Hindi script. Hinglish writes everything in English letters and is slower. Parakeet covers English and European languages. Whisper Small is no longer offered but keeps working if you already have it. Download Qwen separately for rewriting or translation. Wait for verification and choose Test locally. A speech test uses synthetic silence to check loading, not accuracy.
2. Open Settings → Speech. Pick an installed engine and an optional second local engine. Turn on Offline only and choose Local or Qwen. Save. With ElevenLabs selected as primary, audio goes to ElevenLabs before any fallback. With local speech and cloud cleanup selected, text can leave the PC. Offline only blocks both.
3. Disconnect, try a short dictation in Notepad and inspect the original in History. Test hold, toggle, Scratchpad, mixed Hindi and English, then switch appearance. Try the same phrase after a few minutes to compare cold and warm response.
4. To translate, install Qwen and choose a target in Speech settings, or open a history entry and select a target for that rewrite. Verbatim skips rewriting. Long text is rewritten in parts that end at a sentence. Check names and numbers before using any generated text. Meetings use the same service only for their summary. Parakeet processes long audio in blocks of up to 25 seconds, cut at the quietest point.

## Languages

TinyASR is one small engine with a separate model for each language or group of related ones. Models → Languages lists 73 languages in 37 downloads of about 30 to 40 MB. Languages of Windows, the keyboards and the country come first.

- A download can hold several languages, such as Hindi, Marathi and Urdu. It is downloaded once, and each language in it has its own switch.
- FlowVoice listens only for the languages that are on. With more than one, a language detector picks for each phrase, so the language can change after a pause. Fewer languages mean fewer mix-ups. A phrase that could be either is read as Hindi when Hindi is on, because that model also writes English words. Hindi and Marathi sound alike to the detector: with both on, Marathi often comes out as Hindi, so turn on only the one you dictate in where that matters.
- Hindi and Marathi can be written with English words in English letters, or all in their own script. Serbian, Uzbek, Chinese, Japanese, Norwegian, Arabic and Kurdish have choices too.
- On 150 recordings each, read by this app on a GitHub Windows machine, TinyASR with Hindi and English on had 8 wrong words in 100 in English, 10 in Hindi and 30 in mixed speech. Nemotron had 15, 13 and 55, took five to nine times as long and used about three times the memory. The recordings are from FLEURS and MUCS 2021, and TinyASR may have been trained on them, so your own voice is the better test.
- Dictionary spellings are given to TinyASR as hints. Nothing leaves the PC.
- Removing a download removes all the languages in it. Downloads are checked when they arrive and again when they are loaded. They do not sync, because each device keeps its own files.

The list is in `Speech/Languages.cs`. To add a language or a newer file, add its line there with both sizes and checksums, then run the *languages* job of the Windows workflow, which downloads, loads and removes every one of them.

## Meeting notes

Notetaker records a call or imports an audio or video file of up to 2 hours. Each meeting has its own page:

- **Summary and action items.** Written by the service chosen under Settings → Speech → Dictation cleanup: Qwen on this PC, or OpenAI or Groq, which receive the transcript. With Local, Qwen is used if it is installed. Long meetings are read in parts. Check names, dates and who does what.
- **Playback.** Click a time in the transcript to listen from there. Recordings stay on this PC, take about 29 MB an hour and never sync. Turn off Keep recordings in Settings → Privacy, or delete one recording from the meeting's menu.
- **Minutes.** Choose a template, edit the text, then save a Word document, print, or save a PDF with Microsoft Print to PDF.

Calls show you as Me and everyone else as Speaker 1, Speaker 2 and so on. Imported files number every voice. Voices are told apart on this PC, and labels can still be wrong, above all when people talk at once or say very little. Click a label to rename it.

Without headphones, the microphone also hears the call. FlowVoice removes that sound before transcribing, so it is not written down as yours. Words you say while others are talking can be lost with it, so headphones still give the best result. If you only want to follow a call, tick "I'm only listening" when you start. Your microphone is then left out of the recording.

The menu on a meeting page can also transcribe a kept recording again, with the number of people if you know it, and save the recording as M4A or WAV.
 Text, summary and tasks sync with the iPhone app.

## Compare engines with your own voice

Models → Compare with my voice shows 50 short English, Hindi and mixed phrases. Read them aloud, then run every installed model on the same recordings. ElevenLabs is included only when you tick its box. The page reports word errors, key terms kept and typical wait, and can save the full text as a CSV file. Recordings are protected on this PC until you delete them there.

## Hindi in English letters

Settings → Speech → Write Hindi in English letters turns "कल मीटिंग है" into "Kal meeting hai" in every style except Verbatim, and in meeting notes. It runs on this PC and adds no noticeable wait. English words heard in Hindi script usually get their English spelling back. Unusual words are spelled by sound. History keeps the original. Add a Dictionary entry to change a spelling.

The word lists are `Roman.gz` and `Words.gz`, built by `MakeRoman.py`. They are adapted from the [Dakshina dataset](https://github.com/google-research-datasets/dakshina) (Google, CC BY-SA 4.0), and [wordfreq](https://github.com/rspeer/wordfreq) (CC BY-SA 4.0), and are shared under [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/). `Roman.gz` also uses the CMU Pronouncing Dictionary, whose notice is in `Roman.LICENSE.txt`.

## Edit selected text by voice

Select text in an editable field, hold Ctrl+Alt+Shift+D, say what to change and release. "Make this shorter", "turn this into bullet points" and "translate this to English" work. Press Ctrl+Z in the app to undo. The text from before is kept with the entry in History when history is on. Change the shortcut in Settings → Shortcuts.

The edit uses the cleanup service chosen in Settings → Speech. OpenAI and Groq receive the selected text, up to 8,000 characters, and your instruction. With Local or Qwen cleanup it uses Qwen on this PC, so Qwen must be installed, and passages are limited to about 350 English words. Nothing is changed if the selection moves or the edit fails. Terminals are not supported.

## Microphone, shortcuts and the mouse

Settings → General chooses the microphone for dictation, meetings and voice comparison. If it is not connected, FlowVoice uses the Windows default and the bar says so. The bar also warns when no sound arrives: after 3 seconds of a dictation, or 15 seconds of a meeting. A dictation without any sound is not transcribed.

- Esc cancels a dictation, a Scratchpad note or a voice edit while it records. In a meeting, Esc stays with your other apps.
- Ctrl+Alt+Shift+V types the latest dictation from this PC again, as it now reads in History. With history off, it is remembered until FlowVoice closes.
- Settings → Shortcuts can turn on the back or forward button of the mouse. Hold it to talk. While it is on, that button does not go back or forward in other apps.

- With Hold to talk, pressing the shortcut or the mouse button twice quickly keeps the recording going with your hands free. The bar says which key finishes it. A single short press is not taken as a dictation. Switch this off in Settings → Shortcuts.
- Settings → General can mute what the PC plays while you dictate. It is on at first. FlowVoice switches the default output off and back on, so sound that was already off stays off, and if you change it meanwhile, your choice stands. It leaves the sound alone while Teams, Zoom, WhatsApp, a browser or another call app uses the microphone, and during meeting recordings. If FlowVoice or the PC stops in between, the sound comes back when FlowVoice next starts.

These choices stay on this PC. FlowVoice follows Esc only while you dictate, and mouse buttons only when a side button is on. Neither works while a window that runs as administrator is in front.

## Correcting yourself, and saying "press enter"

Settings → Speech → Tidy my self-corrections is on at first. "Thursday, no, Wednesday" becomes "Wednesday", and "कल, नहीं, परसों आना" becomes "परसों आना". Rules on this PC change the text only when a day, date, number, code or name clearly stands in for the one before it in the same sentence, or when a sentence starts again after words such as "no wait". Everything else stays as you said it. OpenAI, Groq, a custom service or Qwen can also settle less plain ones. "Scratch that", said on its own within a dictation, removes the sentence before it. Verbatim and meeting notes are never changed, and History keeps the original.

"Scratch that" as a whole dictation takes back the one before it, in the same field and within a minute of it. FlowVoice first selects the text right before the cursor and compares it with what it typed. Only an exact match is deleted, so if you have typed something after it, clicked elsewhere or changed it, nothing is removed and the bar says why. Ctrl+Alt+Shift+V types it again, and History keeps it. It does not work in terminals, in Verbatim, or in fields that other apps cannot read. Switch it off in Settings → Speech.

Say "press enter" to send is off at first. When a dictation ends with "press enter", "enter dabao" or "प्रेस एंटर", the words are left out and Enter is pressed once. FlowVoice presses it only when it could read the field before, sees your text in it now, and the field still has the focus. It never does so in a terminal, in Verbatim, or in fields that other apps cannot read, such as Google Docs. "Then press enter" is taken as text.

## Paragraphs

Settings → Speech → Split long dictations into paragraphs is on at first. From about 300 characters, a small model on this PC places line breaks where the subject changes. It works with every engine, ElevenLabs included, and changes no words. Text with a spoken "new line", Verbatim and WhatsApp style stay as they are. It also needs "Paste into web editors and terminals", because line breaks cannot be typed safely in many apps.

## When an AI model reaches its limit

Groq counts each model separately, so a second one can take over a dictation at once. For gpt-oss-120b this is gpt-oss-20b, and the other way round for the rest. Choose another, or None, in Settings → Speech. OpenAI and custom services have no backup until you pick one, because prices differ. The text always goes to the same service. FlowVoice remembers how long a model has to rest and does not ask it again before then. If both are at their limit, the rules on this PC tidy the text. Offline only blocks both models. Meeting summaries and voice edits wait for the limit instead, as before.

## Styles by type of app

Style lets you pick a writing style for personal messages, work messages and email. FlowVoice recognises the desktop apps, and the same services in a browser by the page title. The title is checked on this PC and not saved. A rule for a single app wins over its group. Casual drops the final full stop. Very casual also starts sentences in lower case. These two are Windows only.

## Learning from your corrections

Fix a misheard word right after FlowVoice inserts it and the word is added to your Dictionary. The floating bar shows what was learned, with Undo. Editing an entry in History or Scratchpad works too. Entries learned this way are marked on the Dictionary page.

- A misheard word that is not a real word, such as nemotrun, is replaced with your spelling from then on.
- A real word, such as juggle for Jugal, is kept as a spelling hint the first time, because you may mean it next time. Hints help ElevenLabs and TinyASR. Correct it again and it is replaced too, unless it is an everyday word such as cloud. Add those by hand if you want them.
- Swapping everyday words, changing numbers, grammar changes and rewrites are ignored. So is one common Hindi spelling for another, such as yeh and ye.
- Change a learned word back and the entry is removed.

FlowVoice reads only the field it inserted into, on this PC, for up to a minute and while it keeps the focus. The field's text is not saved or sent. Password fields and terminals are skipped, and some editors, such as Google Docs, do not let other apps read their text. Fields over 20,000 characters are skipped. Switch it off in Settings → Privacy.

## Dictionary hints

Correct spellings from the Dictionary page are sent to ElevenLabs as hints. ElevenLabs adds 20% to its transcription price when hints are used. Switch this off in Settings → Speech. TinyASR always gets the same spellings, on this PC. The other local models do not use hints, but dictionary corrections still apply to their text.

## Google Calendar sign-in

The Google client ID and client secret are built into the app and can be read from it. Google expects this for desktop apps and [does not treat the secret as confidential](https://developers.google.com/identity/protocols/oauth2#installed). It gives no access to anyone's calendar. Each sign-in is protected by PKCE, a one-time state value and an address that only this PC can reach. The key for your calendar is made when you sign in and is stored encrypted with your Windows account.

## Code layout

| Folder | Holds |
| --- | --- |
| `App` | Start-up, storage, shortcuts, the floating bar and the look |
| `Pages` | One file for each page of the window |
| `Meetings` | Recording, speakers, notes, calendar and call detection |
| `Speech` | Speech engines, models and the list of languages |
| `Tiny` | FlowVoice's addition to TinyASR. The library and its helper files are built into it by `GetTinyAsr.ps1` |
| `Text` | Cleanup, voice edits, spelling and Hindi in English letters |
| `Typing` | Putting text into other apps. Run the browser checks after any change |
| `Sync` | Account and sync |
| `Testing` | Pictures of the pages, and the check with a call in a real browser |
| `Checks` | A separate project that types into real browsers |

Files used when building, such as `Setup.iss`, stay in this folder.

## Model storage

Files stay under %LOCALAPPDATA%\FlowVoice\Models until removed. The installer contains the Windows runtimes. Downloads use pinned Hugging Face revisions and SHA-256 checks. The worker rechecks each file before loading. Closing the app or three idle minutes releases loaded models. The Qwen Vulkan switch is optional and retries on CPU. Startup, explicit downloads, authentication and connection tests are separate from offline audio and text processing.

- [TinyASR](https://huggingface.co/TelegramMessenger/TinyASR), Apache 2.0. The library is built from [its source](https://github.com/dkaraush/tinyasr) at a fixed commit, and comes with the app together with [Silero VAD](https://github.com/snakers4/silero-vad) (MIT), the language detector and the paragraph model.
- [NVIDIA Nemotron 3.5 ASR 0.6B](https://huggingface.co/nvidia/nemotron-3.5-asr-streaming-0.6b), [sherpa-onnx INT8 conversion](https://huggingface.co/csukuangfj2/sherpa-onnx-nemotron-3.5-asr-streaming-0.6b-1120ms-int8-2026-06-11), [OpenMDW 1.1](https://openmdw.ai/license/1-1/).
- [Whisper Hindi2Hinglish Apex](https://huggingface.co/Oriserve/Whisper-Hindi2Hinglish-Apex), [Q5 conversion](https://huggingface.co/Marquestra/Whisper-Hindi2Hinglish-Apex-GGML), Apache 2.0, via Whisper.net.
- [NVIDIA Parakeet TDT 0.6B v3](https://huggingface.co/nvidia/parakeet-tdt-0.6b-v3), [sherpa-onnx INT8 conversion](https://huggingface.co/csukuangfj/sherpa-onnx-nemo-parakeet-tdt-0.6b-v3-int8), [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/).
- [Qwen 3.5 4B](https://huggingface.co/bartowski/Qwen_Qwen3.5-4B-GGUF) Q4_K_M via LLamaSharp.

On Windows 11 x64 with the .NET 10 SDK, Git, [Rust](https://rustup.rs) and the Visual Studio C++ build tools, extract the repository and run Windows\Build.cmd. It publishes a self-contained folder under %LOCALAPPDATA%\FlowVoicePreview, runs local checks and launches the unsigned app. Keep the app folder together. Quit via the tray before rebuilding.

Test on a non-sensitive Notepad document first. Hold Ctrl+Shift+D while speaking, then release any part of the shortcut to finish. Settings → Shortcuts also offers press-to-toggle. The floating mic stays click-to-toggle. Automatic insertion requires the same accessible focused edit or document control. Unicode input may fail in some apps. Web editors and multiline text use temporary clipboard paste by default, with restoration for plain text. Disable it in Settings for Unicode typing only. If focus cannot be verified or a rich clipboard must be preserved, use Copy in the floating bar. No Enter key is sent, unless you switch on Say "press enter" to send. A sent input event does not guarantee the editor accepted it. Use the history if input is rejected. Hover just above the taskbar to expand the control. The tray is available if the shortcut is already taken.

Enable local meeting suggestions in Settings. Try a Teams Meeting join window. Detection samples foreground app and selected window titles locally. No calendar, screenshot capture or automated recording. Notetaker captures the microphone plus default Windows playback unless disabled in Settings. The two are kept separate and labelled Me and Others. Everyone on the call appears under Others. Speech that your microphone picks up from the speakers is dropped where the words match, so headphones give cleaner notes. Each side with sound is transcribed, so ElevenLabs charges for both. Ask participants before starting. The 10-minute cooldown limits repeat prompts.

Windows Terminal uses Ctrl+Shift+V and classic console hosts use Ctrl+V when paste is enabled. Keep the same prompt focused and review the single-line text before pressing Enter. Avoid password prompts and programs with immediate single-key actions. Custom bindings and elevated windows may prevent insertion. Test with harmless text in an empty PowerShell prompt and clear it without submitting.