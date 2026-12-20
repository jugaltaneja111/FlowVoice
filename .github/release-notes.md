Unsigned iPhone app with a custom keyboard extension. Sideloadly, Feather, ESign, or Flarestore signs it with your Apple ID.

Download **FlowVoice.ipa** from the assets below. Keep the keyboard extension when you install it; do not strip PlugIns.

FlowVoice 1.1.1 fixes the 1.1.0 real-device issues:

- **Flarestore App Group.** The app and keyboard now read `embedded.mobileprovision` at runtime, including the containing `.app` from inside the keyboard appex, and pick the same rewritten App Group. Settings → Diagnostics shows the resolved group and the profile candidates.
- **Keyboard error banner.** Retry and Open FlowVoice stay fully visible inside the keyboard height.
- **Full-sentence insertion.** The keyboard keeps Listening on its own canvas and inserts the final cleaned transcript once when you tap Done, so a sentence such as “Hello how are you” is not cut off or doubled.
- **Native iOS 26 chrome.** The custom tab bar is gone. The app uses a native `TabView`, `NavigationStack`, and toolbar, with tighter Dictation history cards.

FlowVoice 1.1.0 is the real-device follow-up to 1.0.1:

- **Keyboard dictation no longer hangs** on “Opening FlowVoice / Starting background audio…”. With Full Access, the keyboard records in place through a hidden WebKit microphone session, transcribes on device, and inserts cleaned text without bouncing to the app.
- **Handoff timeout.** If the container app still has to open, FlowVoice waits 5 seconds and then shows an actionable error with Retry and Open FlowVoice. Full Access, App Group, and blocked URL-open failures are named explicitly.
- **Apple Intelligence cleanup.** On iOS 26+ devices with Apple Foundation Models, dictation cleanup runs on device with no API keys. Older devices keep the deterministic local cleanup engine.
- **Wispr-style app.** Warm editorial light theme, four tabs (Notetaker, Dictation, My Voice, Scratchpad), Style presets Formal. / Casual / very casual / Excited!, and a Diagnostics section in Settings.

A free Apple ID signature lasts 7 days. Reinstall the same IPA with the same Apple ID and the same bundle ID to keep notes, meetings, and the personal dictionary.
