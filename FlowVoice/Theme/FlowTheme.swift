import SwiftUI
import UIKit

enum FlowTheme {
    static let background = Color(uiColor: .systemGroupedBackground)
    static let card = Color(uiColor: .secondarySystemGroupedBackground)
    static let ink = Color(uiColor: .label)
    static let secondary = Color(uiColor: .secondaryLabel)
    static let lavender = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.74, green: 0.68, blue: 1, alpha: 1)
            : UIColor(red: 0.35, green: 0.23, blue: 0.78, alpha: 1)
    })
    static let lavenderTint = lavender.opacity(0.12)
    static let hairline = Color(uiColor: .separator).opacity(0.32)

    static let backgroundDark = Color(red: 0.055, green: 0.055, blue: 0.065)
    static let cardDark = Color(red: 0.12, green: 0.12, blue: 0.13)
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
