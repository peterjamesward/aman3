import SwiftUI

struct AppShellView: View {
    @State private var selection: AppSection? = .overview
    @State private var isSidebarVisible = true
    @AppStorage("sortViewsAlphabetically") private var isAlphabetical = false
    @AppStorage("compactLayout") private var isCompactLayout = false
    @AppStorage("showSampleActivity") private var showSampleActivity = true

    var body: some View {
        HSplitView {
            if isSidebarVisible {
                VStack(spacing: 0) {
                    HStack {
                        Text("Views")
                            .font(.headline)
                        Spacer()
                        Button {
                            isAlphabetical.toggle()
                        } label: {
                            Image(systemName: "arrow.up.arrow.down")
                        }
                        .buttonStyle(.plain)
                        .help(isAlphabetical ? "Show default order" : "Sort views alphabetically")
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)

                    Divider()

                    List(selection: $selection) {
                        Section("Workspace") {
                            ForEach(orderedSections) { section in
                                Label(section.title, systemImage: section.symbol)
                                    .tag(section as AppSection?)
                            }
                        }
                    }
                    .listStyle(.sidebar)
                }
                .frame(minWidth: 210, idealWidth: 260, maxWidth: 420, maxHeight: .infinity)
            }
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    Text((selection ?? .overview).title)
                        .font(.title2.weight(.semibold))
                    Spacer()

                    if selection == .overview {
                        Toggle("Sample activity", isOn: $showSampleActivity)
                            .toggleStyle(.switch)
                            .labelsHidden()
                            .help("Show or hide sample activity")
                    }

                    Button {
                        isCompactLayout.toggle()
                    } label: {
                        Image(systemName: isCompactLayout ? "rectangle.expand.vertical" : "rectangle.compress.vertical")
                    }
                    .buttonStyle(.plain)
                    .help(isCompactLayout ? "Use comfortable spacing" : "Use compact spacing")
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 14)

                Divider()

                Group {
                    switch selection ?? .overview {
                    case .overview:
                        OverviewView(compactLayout: isCompactLayout)
                    case .projects:
                        FeaturePlaceholderView(
                            title: "Projects",
                            description: "A focused space for the work you are building.",
                            symbol: "folder",
                            compactLayout: isCompactLayout
                        )
                    case .activity:
                        FeaturePlaceholderView(
                            title: "Activity",
                            description: "Recent updates from across your workspace.",
                            symbol: "clock.arrow.circlepath",
                            compactLayout: isCompactLayout
                        )
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(minWidth: 500, maxWidth: .infinity, maxHeight: .infinity)
        }
        .onReceive(NotificationCenter.default.publisher(for: .toggleViewsSidebar)) { _ in
            isSidebarVisible.toggle()
        }
    }

    private var orderedSections: [AppSection] {
        isAlphabetical
            ? AppSection.allCases.sorted { $0.title < $1.title }
            : AppSection.allCases
    }
}
