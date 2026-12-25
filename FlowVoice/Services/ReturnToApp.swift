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
        var target: String?
        for _ in 0..<40 {
            if let seen, seen.at > opened.addingTimeInterval(-5) { target = seen.bundle; break }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        // The person may have gone back already.
        guard let target, UIApplication.shared.applicationState == .active else {
            log.notice("No app to return to")
            return
        }
        if open(bundle: target) {
            for _ in 0..<20 {
                try? await Task.sleep(nanoseconds: 50_000_000)
                if UIApplication.shared.applicationState != .active { return log.notice("Returned") }
            }
        }
        guard let link = Self.links[target.lowercased()].flatMap(URL.init(string:)) else { return log.notice("No link for the app") }
        let accepted = await UIApplication.shared.open(link)
        log.notice("Returned with a link: \(accepted)")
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
