import SwiftUI
import FlowVoiceCore

/// Shown when the keyboard has opened the app to record.
struct KeyboardRecordingScreen: View {
    @ObservedObject var audio: BackgroundAudioSessionController
    @ObservedObject private var back = ReturnToApp.shared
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
                Text("Keep talking. If FlowVoice stays open, go back to the app you were in. Tap ✓ on the keyboard to insert the text.\n\nRecording continues if the screen turns off.")
                    .multilineTextAlignment(.center).foregroundStyle(.secondary)
                if let problem = back.problem {
                    Text(problem).font(.footnote).multilineTextAlignment(.center).foregroundStyle(.secondary)
                }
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

/// Opens and closes the microphone for the keyboard, from the top of every tab.
struct MicrophoneSwitch: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var audio: BackgroundAudioSessionController
    @ObservedObject var recorder: AudioFileRecorder

    var body: some View {
        let on = audio.isListening
        Button { Task { await model.setKeyboardMicrophone(!on) } } label: {
            Capsule()
                .fill(on ? Color.green : Color.secondary.opacity(0.55))
                .frame(width: 34, height: 19)
                .overlay(alignment: on ? .trailing : .leading) {
                    Circle().fill(.white).padding(2.5)
                }
                .animation(.snappy(duration: 0.2), value: on)
        }
        .disabled(audio.isCapturing || recorder.isRecording)
        .accessibilityLabel("Keyboard microphone")
        .accessibilityValue(on ? "On" : "Off")
        .accessibilityAddTraits(.isToggle)
    }
}

/// Confirms a change of the switch for a moment.
struct MicrophoneNotice: View {
    let on: Bool

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: on ? "checkmark.circle.fill" : "minus.circle.fill")
                .font(.title3).foregroundStyle(.white, on ? .green : .red)
            Text(on ? "Microphone is on" : "Microphone is off").font(.subheadline.weight(.semibold)).foregroundStyle(.white)
        }
        .padding(.horizontal, 18).padding(.vertical, 12)
        .background(Color(white: 0.15), in: Capsule())
        .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
        .allowsHitTesting(false)
    }
}
