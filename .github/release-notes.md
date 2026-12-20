Unsigned iPhone app with a custom keyboard extension. Sideloadly, Feather, ESign, or Flarestore signs it with your Apple ID.

Download **FlowVoice.ipa** from the assets below. Keep the keyboard extension when you install it; do not strip PlugIns.

FlowVoice 1.0.1 fixes the real-device issues found in 1.0.0:

- **In-app dictation crash.** Finishing a dictation no longer traps in SwiftData while loading the personal dictionary. The model container now lives for the whole app process, including on-device mode with no API keys.
- **Keyboard handoff.** Dictate opens `flowvoice://dictate` through the responder chain, starts the background play-and-record session, and returns cleaned text to the current field.
- **Default language.** First launch uses English (US), or the device language when FlowVoice supports it, instead of an alphabetical fallback such as Catalan.
- **Keyboard redesign.** Idle state is a full dark QWERTY keyboard with a menu and microphone button. Listening uses the cancel / done canvas with a live waveform and the current microphone route.
- **On-device speech.** Permission checks, locale matching, timeouts, and a fallback when the on-device speech model is missing keep Apple Speech working without cloud keys.

A free Apple ID signature lasts 7 days. Reinstall the same IPA with the same Apple ID and the same bundle ID to keep notes, meetings, and the personal dictionary.
