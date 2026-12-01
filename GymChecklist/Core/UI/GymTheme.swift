import SwiftUI
import UIKit

/// Semantic palette, spacing and sizes. Values mirror `design/tokens.json`
/// (the source of truth); `scripts/verify_design_tokens.ps1` fails CI when the
/// two drift. Callers use roles so Light/Dark remain adaptive.
enum GymTheme {
    // MARK: Surfaces and text
    static let surfaceBase = semanticColor(light: rgb(243, 245, 242), dark: rgb(0, 0, 0))
    static let surfaceGrouped = semanticColor(light: rgb(255, 255, 255), dark: rgb(23, 27, 24))
    static let surfaceElevated = semanticColor(light: rgb(248, 250, 247), dark: rgb(37, 42, 38))
    static let textPrimary = semanticColor(light: rgb(20, 26, 22), dark: rgb(241, 244, 241))
    static let textSecondary = semanticColor(light: rgb(91, 100, 93), dark: rgb(161, 170, 163))
    static let separator = semanticColor(light: rgb(211, 217, 211), dark: rgb(62, 70, 64))
    static let borderSubtle = semanticColor(light: rgb(225, 230, 224), dark: rgb(47, 53, 48))

    // MARK: Destructive
    static let destructive = semanticColor(light: rgb(179, 38, 30), dark: rgb(255, 180, 171))
    static let destructiveBorder = semanticColor(light: rgb(179, 38, 30, alpha: 0.55), dark: rgb(255, 180, 171, alpha: 0.55))
    /// Fill behind white swipe-action labels; `destructive` is a text color and
    /// too light as a fill in Dark mode (GYM-26).
    static let swipeDestructive = semanticColor(light: rgb(179, 38, 30), dark: rgb(214, 48, 49))
    static let scrim = semanticColor(light: rgb(0, 0, 0, alpha: 0.28), dark: rgb(0, 0, 0, alpha: 0.48))

    // MARK: Accent (green/lime/mint family)
    static let accentFill = semanticColor(light: rgb(20, 119, 74), dark: rgb(31, 133, 80))
    static let accentForeground = semanticColor(light: rgb(15, 107, 66), dark: rgb(134, 221, 140))
    static let accentSoft = semanticColor(light: rgb(229, 243, 211), dark: rgb(30, 58, 33))
    static let onAccent = semanticColor(light: rgb(255, 255, 255), dark: rgb(255, 255, 255))
    static let selectionFill = semanticColor(light: rgb(15, 107, 66, alpha: 0.12), dark: rgb(134, 221, 140, alpha: 0.12))
    static let todayOutline = semanticColor(light: rgb(0, 0, 0, alpha: 0.65), dark: rgb(255, 255, 255, alpha: 0.65))

    // MARK: Program day status (always paired with a distinct SF Symbol)
    static let statusPlanned = textSecondary
    static let statusCompleted = accentForeground
    static let statusPartial = semanticColor(light: rgb(180, 83, 9), dark: rgb(245, 184, 61))
    static let statusIncomplete = destructive
    static let statusEmpty = semanticColor(light: rgb(91, 100, 93, alpha: 0.45), dark: rgb(161, 170, 163, alpha: 0.45))

    // MARK: Spacing (4pt rhythm; 2 and 6 only inside dense calendars)
    static let spacing2: CGFloat = 2
    static let spacing4: CGFloat = 4
    static let spacing6: CGFloat = 6
    static let spacing8: CGFloat = 8
    static let spacing12: CGFloat = 12
    static let spacing16: CGFloat = 16
    static let spacing20: CGFloat = 20
    static let spacing24: CGFloat = 24
    static let spacing32: CGFloat = 32
    /// Horizontal page margin shared by every tab.
    static let screenEdge: CGFloat = spacing16
    /// Space kept free above the tab bar at the end of scrolling content.
    static let tabBarClearance: CGFloat = spacing24

    // MARK: Radius (GYM-27: one radius per role)
    /// Small badges, chips, calendar days and icon tiles.
    static let radiusBadge: CGFloat = 8
    /// Buttons, text fields and other controls.
    static let radiusControl: CGFloat = 10
    /// Cards, grouped sections and list groups.
    static let radiusCard: CGFloat = 14
    /// Centered dialogs such as the workout-completion popup.
    static let radiusDialog: CGFloat = 20

    // MARK: Size
    static let hairline: CGFloat = 1
    static let touchMin: CGFloat = 44
    static let rowMin: CGFloat = 52
    static let buttonPrimaryHeight: CGFloat = 48
    static let buttonSecondaryHeight: CGFloat = 46
    static let statusChipHeight: CGFloat = 26
    static let iconDiscLarge: CGFloat = 78
    static let stateIcon: CGFloat = 30
    static let selectionStroke: CGFloat = 1.5
    static let calendarCellMin: CGFloat = 32
    static let weekDayHeight: CGFloat = 58
    static let statusMarker: CGFloat = 16
    static let indexBadgeSize: CGFloat = 24
    static let iconBadgeSize: CGFloat = 26
    static let iconButtonSize: CGFloat = 32
    static let iconTileSize: CGFloat = 38
    static let formRowMin: CGFloat = 48
    static let numericFieldWidth: CGFloat = 100
    static let brandMarkHeight: CGFloat = 64
    static let stateMinHeight: CGFloat = 360
    static let stateTextMaxWidth: CGFloat = 280
    static let stateActionMaxWidth: CGFloat = 240
    static let completionArtWidth: CGFloat = 140
    static let completionArtHeight: CGFloat = 112

    // MARK: Opacity
    static let pressedOpacity: Double = 0.82
    static let statusChipFillOpacity: Double = 0.14

    private static func semanticColor(light: UIColor, dark: UIColor) -> Color {
        Color(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark ? dark : light
        })
    }

    private static func rgb(_ red: Int, _ green: Int, _ blue: Int, alpha: CGFloat = 1) -> UIColor {
        UIColor(
            red: CGFloat(red) / 255,
            green: CGFloat(green) / 255,
            blue: CGFloat(blue) / 255,
            alpha: alpha
        )
    }
}

struct GymCard: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(GymTheme.spacing16)
            .background(
                GymTheme.surfaceGrouped,
                in: RoundedRectangle(cornerRadius: GymTheme.radiusCard, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: GymTheme.radiusCard, style: .continuous)
                    .stroke(GymTheme.borderSubtle, lineWidth: GymTheme.hairline)
            }
    }
}

struct GymSectionHeader: View {
    let title: String

    var body: some View {
        Text(title.uppercased())
            .font(.caption.weight(.semibold))
            .foregroundStyle(GymTheme.textSecondary)
            .tracking(0.5)
    }
}

struct GymPrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .foregroundStyle(GymTheme.onAccent)
            .frame(maxWidth: .infinity, minHeight: GymTheme.buttonPrimaryHeight)
            .padding(.horizontal, GymTheme.spacing16)
            .background(
                GymTheme.accentFill.opacity(configuration.isPressed ? GymTheme.pressedOpacity : 1),
                in: RoundedRectangle(cornerRadius: GymTheme.radiusControl, style: .continuous)
            )
    }
}

struct GymSecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .foregroundStyle(GymTheme.accentForeground)
            .frame(maxWidth: .infinity, minHeight: GymTheme.buttonSecondaryHeight)
            .padding(.horizontal, GymTheme.spacing16)
            .background(
                GymTheme.surfaceGrouped.opacity(configuration.isPressed ? GymTheme.pressedOpacity : 1),
                in: RoundedRectangle(cornerRadius: GymTheme.radiusControl, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: GymTheme.radiusControl, style: .continuous)
                    .stroke(GymTheme.borderSubtle, lineWidth: GymTheme.hairline)
            }
    }
}

extension View {
    func gymCard() -> some View { modifier(GymCard()) }

    func gymPageBackground() -> some View {
        background(GymTheme.surfaceBase.ignoresSafeArea())
    }
}

/// One sheet policy for the whole app (GYM-25, GYM-44): every sheet opens at
/// full height and is usable at once. Compact detents were dropped because the
/// editors' autofocused keyboard pushed them to full height a moment later.
extension View {
    func gymFullSheet() -> some View {
        presentationDetents([.large])
            .presentationDragIndicator(.visible)
    }
}
