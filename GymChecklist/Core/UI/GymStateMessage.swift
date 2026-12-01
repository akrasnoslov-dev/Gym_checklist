import SwiftUI

/// SF Symbol on an accent-soft disc: the one icon treatment for empty, rest,
/// offline and history states (GYM-56). Scales with Dynamic Type.
struct GymStateIcon: View {
    let systemImage: String

    @ScaledMetric(relativeTo: .title) private var symbolSize = GymTheme.stateIcon
    @ScaledMetric(relativeTo: .title) private var discSize = GymTheme.iconDiscLarge

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: symbolSize, weight: .semibold))
            .foregroundStyle(GymTheme.accentForeground)
            .frame(width: discSize, height: discSize)
            .background(GymTheme.accentSoft, in: Circle())
            .accessibilityHidden(true)
    }
}

/// Short centered state: icon, title, message and at most one action.
/// Shared by Today and Program so every state reads the same (GYM-56).
struct GymStateMessage: View {
    let systemImage: String
    let title: String
    let message: String
    var titleIdentifier: String?
    var actionTitle: String?
    var actionIdentifier: String?
    var action: (() -> Void)?

    var body: some View {
        VStack(spacing: GymTheme.spacing16) {
            GymStateIcon(systemImage: systemImage)

            VStack(spacing: GymTheme.spacing8) {
                titleText
                Text(message)
                    .font(.body)
                    .foregroundStyle(GymTheme.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: GymTheme.stateTextMaxWidth)
            }

            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(GymPrimaryButtonStyle())
                    .frame(maxWidth: GymTheme.stateActionMaxWidth)
                    .accessibilityIdentifier(actionIdentifier ?? "stateMessageAction")
            }
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private var titleText: some View {
        let text = Text(title)
            .font(.title3.weight(.bold))
            .foregroundStyle(GymTheme.textPrimary)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
        if let titleIdentifier {
            text.accessibilityIdentifier(titleIdentifier)
        } else {
            text
        }
    }
}
