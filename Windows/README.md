# FlowVoice Windows 0.3.3 preview

Quit the portable preview from the tray, extract the installer ZIP and run FlowVoice-Setup-0.3.3-x64.exe. Search Start for FlowVoice. Settings → Record shortcut saves immediately. Uninstall through Installed apps. Existing history and preferences stay in the Windows profile.

On Windows 11 x64 with the .NET 10 SDK, extract the repository and run Windows\Build.cmd. It publishes a self-contained folder under %LOCALAPPDATA%\FlowVoicePreview, runs local checks and launches the unsigned app. Keep the app folder together. Quit via the tray before rebuilding.

Use your own ElevenLabs Global key in Settings. Audio stays in memory until Finish. Finish sends audio to Scribe v3 for transcription. Cancel discards the recording before submission. Finish before 10 minutes or the clip is discarded. History and preferences use local SQLite with Windows user protection. Disabling history stops new entries. The latest result remains in memory until replaced or the app exits.

Test on a non-sensitive Notepad document first. Hold Ctrl+Shift+D while speaking, then release any part of the shortcut to finish. Settings → Global shortcut also offers press-to-toggle. The floating mic stays click-to-toggle. Automatic insertion requires the same accessible focused edit or document control. Unicode input may fail in some apps. Web editors and multiline text use temporary clipboard paste by default, with restoration for plain text. Disable it in Settings for Unicode typing only. If focus cannot be verified or a rich clipboard must be preserved, use Copy in the floating bar. No Enter key is sent. A sent input event does not guarantee the editor accepted it. Use the history if input is rejected. Hover just above the taskbar to expand the control. The tray is available if the shortcut is already taken.

Enable local meeting suggestions in Settings. Try a Teams Meeting join window. Detection samples foreground app and selected window titles locally. No calendar, screenshot capture or automated recording. Notetaker captures the microphone only. Ask participants before starting. The 10-minute cooldown limits repeat prompts.

Windows cloud account, sync, system audio are outside this preview. The active workflow packages and tests the installer. Before merging isolate the existing iOS release workflow from Windows-only changes.
