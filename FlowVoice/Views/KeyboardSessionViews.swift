import SwiftUI
import FlowVoiceCore

/// Shown when the keyboard has opened the app to record.
struct KeyboardRecordingScreen: View {
    @ObservedObject var audio: BackgroundAudioSessionController
    @EnvironmentObject private var model: AppModel

    var body: some View {
        if audio.isCapturing {
            VStack(spacing: 22) {
                Spacer()
                TimelineView(.periodic(from: .now, by: 0.1)) { context in
                    VStack(spacing: 18) {
                        ZStack {
                            Circle().fill(FlowTheme.lavender.opacity(0.16))
                                .frame(width: 120 + CGFloat(audio.level) * 60, height: 120 + CGFloat(audio.level) * 60)
                            Image(systemName: "mic.fill").font(.system(size: 44)).foregroundStyle(FlowTheme.lavender)
                        }.frame(height: 184)
                        let seconds = max(0, Int(context.date.timeIntervalSince(audio.captureStarted ?? context.date)))
                        Text(String(format: "%d:%02d", seconds / 60, seconds % 60)).font(.title3.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
                Text("Listening").font(.largeTitle.bold())
                Text("Go back to the app you were in and keep talking. Tap ✓ on the keyboard to insert the text.\n\nRecording continues if the screen turns off.")
                    .multilineTextAlignment(.center).foregroundStyle(.secondary)
                Spacer()
                HStack(spacing: 12) {
                    Button("Cancel", role: .cancel) { model.cancelKeyboardDictation() }
                        .buttonStyle(.bordered)
                    Button("Finish") { Task { await model.finishKeyboardDictation() } }
                        .buttonStyle(.borderedProminent).tint(.indigo)
                }.controlSize(.large)
            }
            .padding(28)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(FlowScreenBackground())
        }
    }
}

/// Reminds the person that the microphone is open, and closes it.
struct MicrophoneReadyBar: View {
    @ObservedObject var audio: BackgroundAudioSessionController

    var body: some View {
        if audio.isListening && !audio.isCapturing {
            HStack {
                Image(systemName: "mic.fill").foregroundStyle(.orange)
                Text("Microphone ready for the keyboard").font(.footnote)
                Spacer()
                Button("Turn off") { audio.deactivate() }.font(.footnote.weight(.semibold))
            }
            .padding(.horizontal, 16).padding(.vertical, 8)
            .background(.bar)
        }
    }
}
