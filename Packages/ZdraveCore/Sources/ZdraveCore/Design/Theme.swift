import SwiftUI

/// Zdrave design tokens. Direction: dark, big confident numerals (Whoop-like weight), airy rounded cards and
/// soft charts (Bevel-like calm) - with Zdrave's own palette. Phase 5 does the full identity pass.
public enum Theme {
    // Surfaces
    public static let background = Color(red: 0.047, green: 0.051, blue: 0.063)      // #0C0D10
    public static let card = Color(red: 0.090, green: 0.098, blue: 0.118)            // #17191E
    public static let cardRaised = Color(red: 0.125, green: 0.133, blue: 0.157)      // #202228
    public static let hairline = Color.white.opacity(0.08)

    // Text
    public static let textPrimary = Color(red: 0.96, green: 0.96, blue: 0.97)
    public static let textSecondary = Color(red: 0.62, green: 0.64, blue: 0.69)
    public static let textTertiary = Color(red: 0.40, green: 0.42, blue: 0.47)

    // Metric hues (own palette)
    public static let recoveryHigh = Color(red: 0.24, green: 0.86, blue: 0.62)     // mint   #3DDC9E
    public static let recoveryMid = Color(red: 0.98, green: 0.74, blue: 0.27)      // amber  #F9BD45
    public static let recoveryLow = Color(red: 1.00, green: 0.40, blue: 0.38)      // coral  #FF6661
    public static let strain = Color(red: 0.42, green: 0.53, blue: 1.00)           // periwinkle #6B87FF
    public static let sleep = Color(red: 0.62, green: 0.50, blue: 1.00)            // violet #9E80FF
    public static let stress = Color(red: 1.00, green: 0.55, blue: 0.36)           // tangerine #FF8C5C
    public static let energy = Color(red: 0.36, green: 0.88, blue: 0.85)           // aqua   #5CE0D9
    public static let age = Color(red: 0.93, green: 0.80, blue: 0.55)              // sand   #EDCC8C
    public static let calibrating = Color(red: 0.45, green: 0.47, blue: 0.52)

    public static let cornerRadius: CGFloat = 22

    public static func numeral(_ size: CGFloat) -> Font {
        .system(size: size, weight: .bold, design: .rounded).monospacedDigit()
    }

    public static let label: Font = .system(size: 13, weight: .semibold).smallCaps()
}

public struct CardBackground: ViewModifier {
    public init() {}
    public func body(content: Content) -> some View {
        content
            .padding(18)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous).stroke(Theme.hairline))
    }
}

public extension View {
    func zdraveCard() -> some View { modifier(CardBackground()) }
}
