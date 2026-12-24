import SwiftUI
import UIKit

/// Opens the container app from a keyboard extension on iOS 18–26+.
/// Adapted from OpenWhispr's SwiftUI Link / OpenURLAction pattern, with
/// NSExtensionContext and responder-chain fallbacks.
struct KeyboardOpenURLLink: View {
    let url: URL
    var onOpenURLAvailable: ((OpenURLAction) -> Void)?
    @Environment(\.openURL) private var openURL

    var body: some View {
        Color.clear
            .onAppear { onOpenURLAvailable?(openURL) }
    }
}

@MainActor
final class KeyboardURLOpener {
    private var openURLAction: OpenURLAction?
    private var hosting: UIHostingController<KeyboardOpenURLLink>?

    func install(on controller: UIViewController, url: URL) {
        let hosting = UIHostingController(rootView: KeyboardOpenURLLink(url: url) { [weak self] action in
            self?.openURLAction = action
        })
        hosting.view.backgroundColor = .clear
        hosting.view.isOpaque = false
        hosting.view.isUserInteractionEnabled = false
        hosting.view.translatesAutoresizingMaskIntoConstraints = false
        controller.addChild(hosting)
        controller.view.addSubview(hosting.view)
        hosting.didMove(toParent: controller)
        NSLayoutConstraint.activate([
            hosting.view.widthAnchor.constraint(equalToConstant: 1),
            hosting.view.heightAnchor.constraint(equalToConstant: 1),
            hosting.view.leadingAnchor.constraint(equalTo: controller.view.leadingAnchor),
            hosting.view.topAnchor.constraint(equalTo: controller.view.topAnchor)
        ])
        self.hosting = hosting
    }

    func open(_ url: URL, extensionContext: NSExtensionContext?, completion: @escaping (Bool) -> Void) {
        if let openURLAction {
            openURLAction(url) { accepted in
                if accepted {
                    completion(true)
                } else {
                    self.openWithFallbacks(url, extensionContext: extensionContext, completion: completion)
                }
            }
            return
        }
        openWithFallbacks(url, extensionContext: extensionContext, completion: completion)
    }

    private func openWithFallbacks(_ url: URL, extensionContext: NSExtensionContext?, completion: @escaping (Bool) -> Void) {
        if let extensionContext {
            extensionContext.open(url) { success in
                Task { @MainActor in
                    if success {
                        completion(true)
                    } else {
                        completion(Self.openViaResponderChain(url))
                    }
                }
            }
            return
        }
        Task { @MainActor in
            completion(Self.openViaResponderChain(url))
        }
    }

    @discardableResult
    static func openViaResponderChain(_ url: URL, from responder: UIResponder? = nil) -> Bool {
        let modern = NSSelectorFromString("openURL:options:completionHandler:")
        var current = responder
        while let node = current {
            // A window scene has a method of the same name, but it takes an options object. A dictionary
            // there ends the keyboard, and iOS then shows Apple's instead. Only an application fits.
            if node is UIApplication, node.responds(to: modern) {
                typealias OpenURLFunction = @convention(c) (
                    AnyObject,
                    Selector,
                    NSURL,
                    NSDictionary,
                    (@convention(block) (Bool) -> Void)?
                ) -> Void
                let implementation = node.method(for: modern)
                let function = unsafeBitCast(implementation, to: OpenURLFunction.self)
                function(node, modern, url as NSURL, NSDictionary(), nil)
                return true
            }
            current = node.next
        }
        return false
    }
}
