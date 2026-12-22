# FlowVoice Windows 0.5.1 preview

Exit the old version from the tray and install over it. Use the same Google account as before. The first sign-in requires a connection. Saved sessions can reopen offline. This preview keeps history and notes on this PC.

For short greetings, Settings → Speech → Whisper spoken language defaults to English through four seconds, then automatic detection. Choose English or Hindi to lock a language at any duration. Auto-detect every recording restores the previous behaviour. Existing explicit language codes are respected. Very quiet or suspicious short results can be retried or discarded.

## First offline run

1. Open Models and download Whisper Small for mixed languages or Parakeet for English. Download Qwen separately for rewriting or translation. Wait for verification and choose Test locally. A speech test uses synthetic silence to check loading, not accuracy.
2. Open Settings → Speech. Pick an installed engine and an optional second local engine. Turn on strict offline processing and choose Local (rules) or Qwen. Save. With ElevenLabs selected as primary, audio goes to ElevenLabs before any fallback. With local speech and cloud cleanup selected, text can leave the PC. Strict offline processing blocks both.
3. Disconnect, try a short dictation in Notepad and inspect the original in History. Test hold, toggle, Scratchpad, mixed Hindi and English, then switch appearance. Try the same phrase after a few minutes to compare cold and warm response.
4. To translate, install Qwen and choose a target in Speech settings, or open a history entry and select a target for that rewrite. Verbatim skips rewriting. Input plus instructions over 2,250 UTF-8 bytes falls back to rules. Check names and numbers before using any generated text. Meetings use transcription only. Parakeet processes long audio in 25-second blocks and may split words at boundaries.

## Model storage

Files stay under %LOCALAPPDATA%\FlowVoice\Models until removed. The installer contains the Windows runtimes. Downloads use pinned Hugging Face revisions and SHA-256 checks. The worker rechecks each file before loading. Closing the app or three idle minutes releases loaded models. The Qwen Vulkan switch is optional and retries on CPU. Startup, explicit downloads, authentication and connection tests are separate from offline audio and text processing.

- [Whisper Small](https://huggingface.co/ggerganov/whisper.cpp) via Whisper.net.
- [NVIDIA Parakeet TDT 0.6B v3](https://huggingface.co/nvidia/parakeet-tdt-0.6b-v3), [sherpa-onnx INT8 conversion](https://huggingface.co/csukuangfj/sherpa-onnx-nemo-parakeet-tdt-0.6b-v3-int8), [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/).
- [Qwen 3.5 4B](https://huggingface.co/bartowski/Qwen_Qwen3.5-4B-GGUF) Q4_K_M via LLamaSharp.

On Windows 11 x64 with the .NET 10 SDK, extract the repository and run Windows\Build.cmd. It publishes a self-contained folder under %LOCALAPPDATA%\FlowVoicePreview, runs local checks and launches the unsigned app. Keep the app folder together. Quit via the tray before rebuilding.

Test on a non-sensitive Notepad document first. Hold Ctrl+Shift+D while speaking, then release any part of the shortcut to finish. Settings → Global shortcut also offers press-to-toggle. The floating mic stays click-to-toggle. Automatic insertion requires the same accessible focused edit or document control. Unicode input may fail in some apps. Web editors and multiline text use temporary clipboard paste by default, with restoration for plain text. Disable it in Settings for Unicode typing only. If focus cannot be verified or a rich clipboard must be preserved, use Copy in the floating bar. No Enter key is sent. A sent input event does not guarantee the editor accepted it. Use the history if input is rejected. Hover just above the taskbar to expand the control. The tray is available if the shortcut is already taken.

Enable local meeting suggestions in Settings. Try a Teams Meeting join window. Detection samples foreground app and selected window titles locally. No calendar, screenshot capture or automated recording. Notetaker captures the microphone plus default Windows playback unless disabled in Settings. Ask participants before starting. The 10-minute cooldown limits repeat prompts.

Windows Terminal uses Ctrl+Shift+V and classic console hosts use Ctrl+V when paste is enabled. Keep the same prompt focused and review the single-line text before pressing Enter. Avoid password prompts and programs with immediate single-key actions. Custom bindings and elevated windows may prevent insertion. Test with harmless text in an empty PowerShell prompt and clear it without submitting.