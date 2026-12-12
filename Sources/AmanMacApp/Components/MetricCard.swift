import SwiftUI

struct MetricCard: View {
    let title: String
    let value: String
    let detail: String
    let symbol: String
    let actionTitle: String?
    let actionHelp: String?
    let actionDisabled: Bool
    let action: (() -> Void)?

    init(
        title: String,
        value: String,
        detail: String,
        symbol: String,
        actionTitle: String? = nil,
        actionHelp: String? = nil,
        actionDisabled: Bool = false,
        action: (() -> Void)? = nil
    ) {
        self.title = title
        self.value = value
        self.detail = detail
        self.symbol = symbol
        self.actionTitle = actionTitle
        self.actionHelp = actionHelp
        self.actionDisabled = actionDisabled
        self.action = action
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(title)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Spacer()
                Image(systemName: symbol)
                    .foregroundStyle(Color.accentColor)
            }

            Text(value)
                .font(.system(size: 28, weight: .semibold, design: .rounded))
                .monospacedDigit()

            Text(detail)
                .font(.caption)
                .foregroundStyle(.secondary)

            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(.bordered)
                    .disabled(actionDisabled)
                    .help(actionHelp ?? "")
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: DesignTokens.cardCornerRadius))
        .overlay {
            RoundedRectangle(cornerRadius: DesignTokens.cardCornerRadius)
                .strokeBorder(.quaternary, lineWidth: 1)
        }
    }
}
