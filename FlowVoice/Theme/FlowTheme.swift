import SwiftUI

enum FlowTheme {
    static let background = Color(red: 0.969, green: 0.965, blue: 0.949) // #F7F6F2
    static let card = Color.white
    static let ink = Color(red: 0.12, green: 0.11, blue: 0.10)
    static let secondary = Color(red: 0.45, green: 0.43, blue: 0.40)
    static let lavender = Color(red: 0.486, green: 0.361, blue: 0.902) // #7C5CE6
    static let lavenderTint = Color(red: 0.937, green: 0.918, blue: 0.988) // #EFEAFC
    static let hairline = Color.black.opacity(0.06)

    static let backgroundDark = Color(red: 0.09, green: 0.09, blue: 0.10)
    static let cardDark = Color(red: 0.16, green: 0.16, blue: 0.17)
}

struct FlowCard<Content: View>: View {
    @Environment(\.colorScheme) private var colorScheme
    var padding: CGFloat = 16
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .background(colorScheme == .dark ? FlowTheme.cardDark : FlowTheme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(FlowTheme.hairline, lineWidth: 1)
            )
    }
}

struct FlowScreenBackground: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        (colorScheme == .dark ? FlowTheme.backgroundDark : FlowTheme.background)
            .ignoresSafeArea()
    }
}

struct FlowToolbarMenuButton: View {
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "line.3.horizontal")
        }
        .accessibilityLabel("Settings")
    }
}
