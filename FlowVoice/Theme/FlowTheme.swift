import SwiftUI

enum FlowTheme {
    static let background = Color(red: 0.969, green: 0.965, blue: 0.949) // #F7F6F2
    static let card = Color.white
    static let ink = Color(red: 0.12, green: 0.11, blue: 0.10)
    static let secondary = Color(red: 0.45, green: 0.43, blue: 0.40)
    static let lavender = Color(red: 0.486, green: 0.361, blue: 0.902) // #7C5CE6
    static let lavenderTint = Color(red: 0.937, green: 0.918, blue: 0.988) // #EFEAFC
    static let hairline = Color.black.opacity(0.06)
    static let tabBar = Color.white.opacity(0.94)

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
            .background(colorScheme == .dark ? FlowTheme.cardDark : FlowTheme.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .stroke(FlowTheme.hairline, lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.25 : 0.04), radius: 10, y: 4)
    }
}

struct FlowScreenBackground: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        (colorScheme == .dark ? FlowTheme.backgroundDark : FlowTheme.background)
            .ignoresSafeArea()
    }
}

struct FlowTopBar: View {
    var title: String
    var onMenu: () -> Void
    var trailing: AnyView? = nil

    var body: some View {
        HStack {
            Button(action: onMenu) {
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(FlowTheme.ink)
                    .frame(width: 36, height: 36)
                    .background(.white, in: Circle())
                    .overlay(Circle().stroke(FlowTheme.hairline, lineWidth: 1))
            }
            Spacer()
            Text(title)
                .font(.system(size: 17, weight: .semibold))
            Spacer()
            if let trailing {
                trailing
            } else {
                Color.clear.frame(width: 36, height: 36)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 4)
    }
}

struct FlowTabBar: View {
    @Binding var selection: AppTab

    var body: some View {
        HStack(spacing: 0) {
            tab(.notetaker, title: "Notetaker", icon: "pencil")
            tab(.dictation, title: "Dictation", icon: "mic")
            tab(.myVoice, title: "My Voice", icon: "person.text.rectangle")
            tab(.scratchpad, title: "Scratchpad", icon: "doc.plaintext")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().stroke(FlowTheme.hairline, lineWidth: 1))
        .shadow(color: Color.black.opacity(0.08), radius: 16, y: 6)
        .padding(.horizontal, 18)
        .padding(.bottom, 8)
    }

    private func tab(_ tab: AppTab, title: String, icon: String) -> some View {
        Button {
            selection = tab
        } label: {
            VStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .semibold))
                Text(title)
                    .font(.system(size: 10, weight: .medium))
            }
            .foregroundStyle(selection == tab ? FlowTheme.ink : FlowTheme.secondary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .background(selection == tab ? Color.black.opacity(0.05) : Color.clear, in: Capsule())
        }
        .buttonStyle(.plain)
    }
}
