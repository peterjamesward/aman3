import SwiftUI

struct OverviewView: View {
    let compactLayout: Bool
    @AppStorage("showSampleActivity") private var showSampleActivity = true

    private let columns = [
        GridItem(.flexible(), spacing: 16),
        GridItem(.flexible(), spacing: 16),
        GridItem(.flexible(), spacing: 16)
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: compactLayout ? 16 : DesignTokens.sectionSpacing) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Your workspace")
                        .font(.largeTitle.weight(.bold))
                    Text("A clear view of what is happening today.")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }

                LazyVGrid(columns: columns, spacing: compactLayout ? 10 : 16) {
                    MetricCard(
                        title: "Active projects",
                        value: "08",
                        detail: "Across your workspace",
                        symbol: "folder"
                    )
                    MetricCard(
                        title: "Tasks completed",
                        value: "24",
                        detail: "This week",
                        symbol: "checkmark.circle"
                    )
                    MetricCard(
                        title: "Team members",
                        value: "06",
                        detail: "Collaborating with you",
                        symbol: "person.2"
                    )
                }

                if showSampleActivity {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack {
                            Text("Recent activity")
                                .font(.title2.weight(.semibold))
                            Spacer()
                            Text("A sample section")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }

                        VStack(spacing: 0) {
                            ActivityRow(
                                title: "Workspace created",
                                subtitle: "Your space is ready to customize",
                                time: "Just now",
                                symbol: "sparkles"
                            )
                            Divider().padding(.leading, 44)
                            ActivityRow(
                                title: "Add your first project",
                                subtitle: "Projects help organize your work",
                                time: "Next step",
                                symbol: "folder.badge.plus"
                            )
                        }
                        .padding(.horizontal, 16)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: DesignTokens.cardCornerRadius))
                        .overlay {
                            RoundedRectangle(cornerRadius: DesignTokens.cardCornerRadius)
                                .strokeBorder(.quaternary, lineWidth: 1)
                        }
                    }
                }
            }
            .padding(compactLayout ? 20 : DesignTokens.pagePadding)
            .frame(maxWidth: 1100, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
    }
}

private struct ActivityRow: View {
    let title: String
    let subtitle: String
    let time: String
    let symbol: String

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: symbol)
                .font(.body)
                .foregroundStyle(Color.accentColor)
                .frame(width: 30, height: 30)
                .background(Color.accentColor.opacity(0.1), in: Circle())

            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.body.weight(.medium))
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Text(time)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 14)
    }
}
