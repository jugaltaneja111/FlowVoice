import UIKit
import FlowVoiceCore

/// Finds out which app the keyboard is in, so FlowVoice can return there after it has turned the microphone on.
///
/// iOS sends the app only to keyboards that have registered, and forgets them when they leave the screen. The
/// keyboard therefore registers each time it appears, before the app announces itself. What iOS says can be about
/// the previous app, so the answer is only used for the process it names.
/// Every step is checked. When iOS changes one, the person goes back by hand. Adapted from Dictus (MIT).
@MainActor
enum KeyboardHost {
    private static var last = ""
    /// The app and its process, as far as iOS said.
    static var current: String? { last.isEmpty ? nil : last }

    static func register() {
        guard let client else { return }
        let connection = NSSelectorFromString("connection"), start = NSSelectorFromString("startConnection")
        if client.responds(to: connection), client.responds(to: start), client.perform(connection) == nil {
            _ = client.perform(start)
        }
        read()
    }

    static func read() {
        let now = NSSelectorFromString("currentClientState"), source = NSSelectorFromString("sourceBundleIdentifier")
        guard let client, client.responds(to: now),
              let state = client.perform(now)?.takeUnretainedValue() as? NSObject, state.responds(to: source),
              let app = state.perform(source)?.takeUnretainedValue() as? String, !app.isEmpty,
              let process = HostProcess.number(of: state, "processIdentifier") else { return }
        let found = "\(process) \(app)"
        guard found != last else { return }
        last = found
        HostProcess.remember(app, process: process)
    }

    private static var client: NSObject? {
        let shared = NSSelectorFromString("automaticSharedArbiterClient")
        guard let type = NSClassFromString("_UIKeyboardArbiterClient") as? NSObject.Type, type.responds(to: shared) else { return nil }
        return type.perform(shared)?.takeUnretainedValue() as? NSObject
    }
}
