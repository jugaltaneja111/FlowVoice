import UIKit
import OSLog
import FlowVoiceCore

/// Goes back to the app that the keyboard was used in, once FlowVoice records.
///
/// iOS has no public way to do this. UIKit tells an app which app its keyboard came from, in
/// `_UIRemoteKeyboards.currentState`, once, as that app's keyboard closes. FlowVoice can start too late for it, so the app is remembered with
/// the number of its process, which the keyboard always knows.
/// Every step is checked: when iOS changes one, the person goes back by hand as before.
/// Observing the state, and the links below, are adapted from OpenWhispr and Dictus (MIT).
@MainActor
final class ReturnToApp: NSObject, ObservableObject {
    static let shared = ReturnToApp()

    /// Why FlowVoice is still open, for its Listening screen.
    @Published private(set) var problem: String?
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
        let process = HostProcess.number(of: state, "processIdentifier")
        DispatchQueue.main.async { MainActor.assumeIsolated { self.saw(bundle, process: process) } }
    }

    private func saw(_ bundle: String, process: Int32?) {
        let own = Bundle.main.bundleIdentifier ?? ""
        guard !bundle.isEmpty, bundle != own, !bundle.hasPrefix(own + ".") else { return }
        seen = (bundle, Date())
        if let process { HostProcess.remember(bundle, process: process) }
        log.notice("The keyboard was used in another app, process known: \(process != nil)")
    }

    /// `opened` is when the keyboard opened FlowVoice. An app seen long before that is not the one.
    func go(opened: Date) async {
        guard !returning else { return }
        returning = true
        problem = nil
        defer { returning = false }
        var target = HostProcess.app
        if target != nil { log.notice("The app was remembered") }
        // Usually known within a second, later when the app had to start first.
        for _ in 0..<100 where target == nil {
            if let seen, seen.at > opened.addingTimeInterval(-5) { target = seen.bundle; continue }
            try? await Task.sleep(nanoseconds: 50_000_000)
            // The person may have gone back already.
            if UIApplication.shared.applicationState == .background { return }
        }
        log.notice("App known: \(target != nil), observing: \(self.keyboards != nil), state: \(UIApplication.shared.applicationState.rawValue)")
        if let target {
            // iOS can refuse while FlowVoice is still coming to the front.
            for attempt in 0..<4 {
                if attempt > 0 { try? await Task.sleep(nanoseconds: 400_000_000) }
                if UIApplication.shared.applicationState == .background { return log.notice("Returned") }
                let accepted = await Self.open(bundle: target)
                log.notice("Asked iOS for the app: \(accepted)")
                if accepted, await left() { return }
            }
        }
        if let link = target.flatMap({ Self.links[$0.lowercased()] }).flatMap(URL.init(string:)) {
            let accepted = await UIApplication.shared.open(link)
            log.notice("Asked with a link: \(accepted)")
            if accepted, await left() { return }
        }
        log.notice("Stayed in FlowVoice")
        problem = target.map { "iOS did not let FlowVoice return to \($0)." } ?? "iOS did not tell FlowVoice which app you were in."
    }

    private func left() async -> Bool {
        for _ in 0..<20 {
            try? await Task.sleep(nanoseconds: 50_000_000)
            if UIApplication.shared.applicationState != .active { log.notice("Returned"); return true }
        }
        return false
    }

    /// Brings an app to the front as it was left, without a link that could start something new in it.
    /// iOS answers only once FlowVoice has finished opening, which needs the main thread: asking from there would
    /// make both wait for each other, for ten seconds, and then fail.
    private nonisolated static func open(bundle: String) async -> Bool {
        await withCheckedContinuation { done in
            DispatchQueue.global(qos: .userInteractive).async { done.resume(returning: request(bundle)) }
        }
    }

    private nonisolated static func request(_ bundle: String) -> Bool {
        let shared = NSSelectorFromString("defaultWorkspace"), open = NSSelectorFromString("openApplicationWithBundleID:")
        guard let type = NSClassFromString("LSApplicationWorkspace") as? NSObject.Type, type.responds(to: shared),
              let workspace = type.perform(shared)?.takeUnretainedValue() as? NSObject, workspace.responds(to: open) else { return false }
        typealias Open = @convention(c) (NSObject, Selector, NSString) -> Bool
        return unsafeBitCast(workspace.method(for: open), to: Open.self)(workspace, open, bundle as NSString)
    }

    // Only links that show an app as it was left. Claude's opens a new chat and Safari's a new search.
    private static let links = [
        "com.openai.chat": "com.openai.chat://",
        "net.whatsapp.whatsapp": "whatsapp-consumer://", "net.whatsapp.whatsappsmb": "whatsapp://",
        "ph.telegra.telegraph": "tg://", "org.whispersystems.signal": "sgnl://",
        "com.apple.mobilenotes": "mobilenotes://", "com.apple.mobilemail": "message://", "com.apple.mobilesms": "ichat://",
        "com.google.gmail": "googlegmail://", "com.google.docs": "googledocs://", "com.google.chrome.ios": "googlechrome://",
        "com.microsoft.office.outlook": "ms-outlook://", "com.microsoft.skype.teams": "msteams://",
        "com.tinyspeck.chatlyio": "slack://open", "com.hammerandchisel.discord": "discord://", "notion.id": "notion://",
        "com.burbn.instagram": "instagram://", "com.facebook.facebook": "fb://", "com.facebook.messenger": "fb-messenger://",
        "com.atebits.tweetie2": "twitter://", "com.linkedin.linkedin": "linkedin://", "us.zoom.videomeetings": "zoomus://",
        "com.brave.ios.browser": "brave://", "org.mozilla.ios.firefox": "firefox://", "com.google.gemini": "gemini-app://",
        "ai.perplexity.app": "perplexity-app://", "com.google.keep": "comgooglekeep://", "com.reddit.reddit": "reddit://",
        "com.apple.reminders": "x-apple-reminderkit://", "com.apple.pages": "pages://", "com.microsoft.office.word": "ms-word://"
    ]
}

final class FlowVoiceDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        // Before the keyboard's app is announced, less than a second after launch.
        ReturnToApp.shared.start()
        return true
    }
}
