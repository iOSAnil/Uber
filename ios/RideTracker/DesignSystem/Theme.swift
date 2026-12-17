import SwiftUI

/// Design tokens. Components read from here instead of hard-coding values.
enum Theme {
    enum Palette {
        static let accent = Color(red: 0.15, green: 0.38, blue: 0.93)
        static let accentSoft = Color(red: 0.93, green: 0.95, blue: 1.0)
        static let ink = Color(white: 0.07)
        static let secondaryInk = Color(white: 0.42)
        static let card = Color(.systemBackground)
        static let fill = Color(white: 0.95)
        static let cash = Color(red: 0.10, green: 0.55, blue: 0.28)
        static let route = Color.black
        static let rider = Color(red: 0.15, green: 0.45, blue: 0.98)
        static let vehicleBody = Color(red: 0.24, green: 0.27, blue: 0.10)
        static let vehicleRoof = Color(red: 0.62, green: 0.58, blue: 0.20)
    }

    enum Spacing {
        static let xs: CGFloat = 4
        static let s: CGFloat = 8
        static let m: CGFloat = 12
        static let l: CGFloat = 16
        static let xl: CGFloat = 24
    }

    enum Radius {
        static let card: CGFloat = 14
        static let control: CGFloat = 22
    }
}

/// White rounded card with a hairline border, as used throughout the sheet.
struct CardStyle: ViewModifier {
    var padding: CGFloat = Theme.Spacing.l

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.Palette.card, in: RoundedRectangle(cornerRadius: Theme.Radius.card))
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card).stroke(Color.black.opacity(0.06)))
            .shadow(color: .black.opacity(0.04), radius: 6, y: 2)
    }
}

extension View {
    func card(padding: CGFloat = Theme.Spacing.l) -> some View { modifier(CardStyle(padding: padding)) }
}

/// Small circular/capsule floating controls drawn over the map.
struct FloatingControlStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Theme.Palette.ink)
            .padding(.horizontal, 12)
            .frame(minWidth: 40, minHeight: 40)
            .background(.white, in: Capsule())
            .shadow(color: .black.opacity(0.18), radius: 6, y: 2)
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .animation(.spring(duration: 0.2), value: configuration.isPressed)
    }
}
