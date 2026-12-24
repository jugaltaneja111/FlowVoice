import SwiftUI

@main
struct HostApp: App {
    var body: some Scene { WindowGroup { HostView() } }
}

struct HostView: View {
    @State private var text = ""
    @FocusState private var focused: Bool
    var body: some View {
        VStack {
            Text("Host")
            TextField("Type here", text: $text, axis: .vertical)
                .textFieldStyle(.roundedBorder).focused($focused).accessibilityIdentifier("field")
            Spacer()
        }
        .padding().onAppear { focused = true }
    }
}
