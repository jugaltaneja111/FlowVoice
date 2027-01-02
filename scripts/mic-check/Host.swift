import SwiftUI
import WebKit

@main
struct HostApp: App {
    var body: some Scene { WindowGroup { HostView() } }
}

/// The ways apps treat their text box. `-box` chooses one.
struct HostView: View {
    private let box = UserDefaults.standard.string(forKey: "box") ?? "plain"
    @State private var text = ""
    @State private var note = ""
    @State private var shown = 0
    @FocusState private var focused: Bool
    @Environment(\.scenePhase) private var phase

    var body: some View {
        VStack {
            Text("Host")
            switch box {
            case "web": WebBox(text: $text).frame(height: 200)
            case "view": TextViewBox(text: $text).frame(height: 120)
            case "amount", "whole", "phone":
                TextField("Amount", text: $text).keyboardType(box == "amount" ? .decimalPad : box == "whole" ? .numberPad : .phonePad)
                    .textFieldStyle(.roundedBorder).focused($focused).accessibilityIdentifier("field")
                TextField("Note", text: $note).textFieldStyle(.roundedBorder).accessibilityIdentifier("note")
            default:
                TextField("Type here", text: $text, axis: .vertical)
                    .textFieldStyle(.roundedBorder).focused($focused).accessibilityIdentifier("field").id(shown)
            }
            Text(text).accessibilityIdentifier("typed")
            if box == "plain" || box == "renew" {
                // Puts the keyboard away and calls it back a little later.
                Button("Hide") { focused = false; DispatchQueue.main.asyncAfter(deadline: .now() + 5) { focused = true } }
            }
            Spacer()
        }
        .padding().onAppear { focused = true }
        .onChange(of: phase) { _, now in
            switch (box, now) {
            // Puts the keyboard away when the app is left, and asks for it again afterwards.
            case ("refocus", .background): focused = false
            case ("refocus", .active): DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { focused = true }
            // Makes a new text box whenever the app comes back.
            case ("renew", .active) where shown >= 0:
                shown += 1
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { focused = true }
            default: break
            }
        }
    }
}

private struct TextViewBox: UIViewRepresentable {
    @Binding var text: String
    final class Coordinator: NSObject, UITextViewDelegate {
        var changed: (String) -> Void = { _ in }
        func textViewDidChange(_ view: UITextView) { changed(view.text) }
    }
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.accessibilityIdentifier = "field"
        view.backgroundColor = .secondarySystemBackground
        view.delegate = context.coordinator
        context.coordinator.changed = { text = $0 }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { view.becomeFirstResponder() }
        return view
    }
    func updateUIView(_ view: UITextView, context: Context) {}
}

/// A message box made with a web page.
private struct WebBox: UIViewRepresentable {
    @Binding var text: String
    final class Coordinator: NSObject, WKScriptMessageHandler {
        var changed: (String) -> Void = { _ in }
        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) { changed(message.body as? String ?? "") }
    }
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeUIView(context: Context) -> WKWebView {
        let setup = WKWebViewConfiguration()
        setup.userContentController.add(context.coordinator, name: "typed")
        context.coordinator.changed = { text = $0 }
        let view = WKWebView(frame: .zero, configuration: setup)
        view.loadHTMLString("""
        <meta name=viewport content="width=device-width"><div id=b contenteditable role=textbox aria-label=field style="font:20px sans-serif;min-height:100px;background:#8883"><p><br></p></div>
        <script>b.addEventListener('input', () => webkit.messageHandlers.typed.postMessage(b.innerText.trim()))</script>
        """, baseURL: nil)
        return view
    }
    func updateUIView(_ view: WKWebView, context: Context) {}
}
