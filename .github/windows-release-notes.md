## Windows 0.17.0 (x64)

- **Correct yourself while you speak.** "Let's meet Thursday, no, Wednesday" becomes "Let's meet Wednesday". It works in English, Hindi and Hinglish. When it is not clear that you corrected yourself, your words stay as you said them, and History keeps the original. Switch it off in **Settings → Speech**.
- **A backup AI model.** When your Groq model reaches its limit, FlowVoice asks a second Groq model at once, and says so on the bar. Your text stays with the service you chose. Pick the model, or None, in **Settings → Speech**. OpenAI and custom services have the same choice, which is None until you pick one.
- **Hands-free dictation.** Press your shortcut twice quickly to keep recording, then press it once to finish. It works for the mouse button too. Switch it off in **Settings → Shortcuts**.
- **Say "press enter" to send.** End a dictation with these words and FlowVoice presses Enter, but only once your text shows in the same field. It is off until you switch it on in **Settings → Speech**.
- **Quiet while you talk.** Music and videos are muted while you dictate, and come back as they were. Not during a call or a meeting recording. Switch it off in **Settings → General**.

Also new since 0.15.3:

- **Long meetings need far less memory.** A recording is now read five minutes at a time while it is transcribed, so a two hour call no longer has to fit in memory at once. Imports and Transcribe again work the same way.
- **Choose your microphone.** Pick one in **Settings → General**. If it is not connected, FlowVoice uses the Windows default and says so.
- **A warning when nothing is heard.** The bar tells you when no sound arrives from your microphone. A silent dictation is not sent for transcription.
- **Paste your last dictation again.** Press **Ctrl + Alt + Shift + V** in any text field. Change it in **Settings → Shortcuts**.
- **Esc cancels a dictation.** During a meeting, Esc stays with your other apps.
- **Dictate with the mouse.** Turn on the back or forward side button in **Settings → Shortcuts**, then hold it to talk. It is off until you choose it.

Quit FlowVoice from the tray before running the installer. It is unsigned, so Windows may show a warning.
