import UIKit
import OSLog

/// Goes back to the app that the keyboard was used in, once FlowVoice records.
///
/// iOS has no public way to do this. UIKit tells an app which app its keyboard came from, in
/// `_UIRemoteKeyboards.currentState`, for a moment after launch, so it is observed rather than read.
/// Every step is checked: when iOS changes one, the person goes back by hand as before.
/// Observing the state, and the links below, are adapted from OpenWhispr (MIT).
@MainActor
final class ReturnToApp: NSObject {
    static let shared = ReturnToApp()

    private let log = Logger(subsystem: "com.jugaltaneja.flowvoice", category: "return")
    private var keyboards: NSObject?
    private var seen: (bundle: String, at: Date)?
    private var returning = false

    func start() {
        guard keyboards == nil,
              let type = NSClassFromString("_UIRemoteKeyboards") as? NSObject.Type,
              type.responds(to: NSSelectorFromString("sharedRemoteKeyboards")),
              let shared = type.perform(NSSelectorFromString("sharedRemoteKeyboards"))?.takeUnretainedValue() as? NSObject,
              shared.responds(to: NSSelectorFromString("currentState")) else { return }
        keyboards = shared
        shared.addObserver(self, forKeyPath: "currentState", options: [.new, .initial], context: nil)
    }

    nonisolated override func observeValue(forKeyPath keyPath: String?, of object: Any?, change: [NSKeyValueChangeKey: Any]?,
                                           context: UnsafeMutableRawPointer?) {
        let source = NSSelectorFromString("sourceBundleIdentifier")
        ReturnDiagnostics.saw(change)
        guard let state = change?[.newKey] as? NSObject, state.responds(to: source),
              let bundle = state.perform(source)?.takeUnretainedValue() as? String else { return }
        DispatchQueue.main.async { MainActor.assumeIsolated { self.saw(bundle) } }
    }

    private func saw(_ bundle: String) {
        let own = Bundle.main.bundleIdentifier ?? ""
        guard !bundle.isEmpty, bundle != own, !bundle.hasPrefix(own + ".") else { return }
        seen = (bundle, Date())
        log.notice("The keyboard was used in another app")
    }

    /// `opened` is when the keyboard opened FlowVoice. An app seen long before that is not the one.
    func go(opened: Date) async {
        guard !returning else { return }
        returning = true
        defer { returning = false }
        let scene = UIApplication.shared.connectedScenes.first
        ReturnDiagnostics.dump(UIApplication.shared, "app")
        if let scene = scene as? UIWindowScene {
            ReturnDiagnostics.dump(scene, "scene"); ReturnDiagnostics.dump(scene.session, "session")
            if let bar = scene.statusBarManager { ReturnDiagnostics.dump(bar, "bar") }
            for key in ["_FBSScene", "_effectiveSettings", "_effectiveUISettings"] where scene.responds(to: NSSelectorFromString(key)) {
                if let value = scene.perform(NSSelectorFromString(key))?.takeUnretainedValue() as? NSObject {
                    ReturnDiagnostics.dump(value, key); ReturnDiagnostics.say("\(key) = \(value)")
                }
            }
        }
        var target: String?
        // Usually known within a second, later when the app had to start first.
        for _ in 0..<100 {
            if let seen, seen.at > opened.addingTimeInterval(-5) { target = seen.bundle; break }
            try? await Task.sleep(nanoseconds: 50_000_000)
            // The person may have gone back already.
            if UIApplication.shared.applicationState == .background { return }
        }
        log.notice("App known: \(target != nil), observing: \(self.keyboards != nil), state: \(UIApplication.shared.applicationState.rawValue)")
        if let target, open(bundle: target), await left() { return }
        if let link = target.flatMap({ Self.links[$0.lowercased()] }).flatMap(URL.init(string:)) {
            let accepted = await UIApplication.shared.open(link)
            log.notice("Asked with a link: \(accepted)")
            if accepted, await left() { return }
        }
        if followBackLink(), await left() { return }
        log.notice("Stayed in FlowVoice")
    }

    private func left() async -> Bool {
        for _ in 0..<20 {
            try? await Task.sleep(nanoseconds: 50_000_000)
            if UIApplication.shared.applicationState != .active { log.notice("Returned"); return true }
        }
        return false
    }

    /// The small link to the previous app that iOS shows at the top left.
    private func followBackLink() -> Bool {
        let list = NSSelectorFromString("destinations"), send = NSSelectorFromString("sendResponseForDestination:")
        guard let variable = class_getInstanceVariable(UIApplication.self, "_systemNavigationAction"),
              let action = object_getIvar(UIApplication.shared, variable) as? NSObject,
              action.responds(to: list), action.responds(to: send),
              let destination = (action.perform(list)?.takeUnretainedValue() as? [NSNumber])?.first else {
            log.notice("No link back")
            return false
        }
        typealias Send = @convention(c) (NSObject, Selector, UInt) -> Bool
        let accepted = unsafeBitCast(action.method(for: send), to: Send.self)(action, send, destination.uintValue)
        log.notice("Used the link back: \(accepted)")
        return accepted
    }

    /// Brings an app to the front as it was left, without a link that could start something new in it.
    private func open(bundle: String) -> Bool {
        let shared = NSSelectorFromString("defaultWorkspace"), open = NSSelectorFromString("openApplicationWithBundleID:")
        guard let type = NSClassFromString("LSApplicationWorkspace") as? NSObject.Type, type.responds(to: shared),
              let workspace = type.perform(shared)?.takeUnretainedValue() as? NSObject, workspace.responds(to: open) else { return false }
        typealias Open = @convention(c) (NSObject, Selector, NSString) -> Bool
        let accepted = unsafeBitCast(workspace.method(for: open), to: Open.self)(workspace, open, bundle as NSString)
        log.notice("Asked iOS for the app: \(accepted)")
        return accepted
    }

    private static let links = [
        "com.anthropic.claude": "claude://", "com.openai.chat": "chatgpt://",
        "net.whatsapp.whatsapp": "whatsapp://", "net.whatsapp.whatsappsmb": "whatsapp-business://",
        "ph.telegra.telegraph": "tg://", "org.whispersystems.signal": "sgnl://",
        "com.apple.mobilenotes": "mobilenotes://", "com.apple.mobilemail": "message://", "com.apple.mobilesms": "ichat://",
        "com.google.gmail": "googlegmail://", "com.google.docs": "googledocs://", "com.google.chrome.ios": "googlechrome://",
        "com.microsoft.office.outlook": "ms-outlook://", "com.microsoft.skype.teams": "msteams://",
        "com.tinyspeck.chatlyio": "slack://", "com.hammerandchisel.discord": "discord://", "notion.id": "notion://",
        "com.burbn.instagram": "instagram://", "com.facebook.facebook": "fb://", "com.facebook.messenger": "fb-messenger://",
        "com.atebits.tweetie2": "twitter://", "com.linkedin.linkedin": "linkedin://", "us.zoom.videomeetings": "zoomus://"
    ]
}

final class FlowVoiceDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        // Before the keyboard's app is announced, less than a second after launch.
        ReturnToApp.shared.start()
        return true
    }
}
