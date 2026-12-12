import SwiftUI

private enum SettingsSection: String, CaseIterable, Identifiable {
    case general
    case appearance
    case sidebar

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: "General"
        case .appearance: "Appearance"
        case .sidebar: "Sidebar"
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .appearance: "paintbrush"
        case .sidebar: "sidebar.left"
        }
    }
}

enum AppearancePreference: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: "System"
        case .light: "Light"
        case .dark: "Dark"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

struct SettingsView: View {
    @State private var selection: SettingsSection? = .general
    @AppStorage("showSampleActivity") private var showSampleActivity = true
    @AppStorage("appearance") private var appearance = AppearancePreference.system.rawValue
    @AppStorage("compactLayout") private var compactLayout = false
    @AppStorage("sortViewsAlphabetically") private var sortViewsAlphabetically = false

    var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                ForEach(SettingsSection.allCases) { section in
                    Label(section.title, systemImage: section.symbol)
                        .tag(section as SettingsSection?)
                }
            }
            .listStyle(.sidebar)
            .navigationTitle("Settings")
            .navigationSplitViewColumnWidth(min: 170, ideal: 190)
        } detail: {
            settingsDetail
                .navigationTitle((selection ?? .general).title)
                .frame(minWidth: 400, maxWidth: .infinity, maxHeight: .infinity)
        }
        .navigationSplitViewStyle(.prominentDetail)
    }

    @ViewBuilder
    private var settingsDetail: some View {
        switch selection ?? .general {
        case .general:
            Form {
                Section("Overview") {
                    Toggle("Show sample activity on Overview", isOn: $showSampleActivity)
                    Text("Useful while you are exploring the starter app.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }

                Section("About") {
                    LabeledContent("Version", value: "1.0")
                    LabeledContent("Platform", value: "macOS 13 or later")
                }
            }
            .formStyle(.grouped)
            .padding(24)
        case .appearance:
            Form {
                Section("Appearance") {
                    Picker("Appearance", selection: $appearance) {
                        ForEach(AppearancePreference.allCases) { preference in
                            Text(preference.title).tag(preference.rawValue)
                        }
                    }
                    .pickerStyle(.radioGroup)

                    Picker("Content density", selection: $compactLayout) {
                        Text("Comfortable").tag(false)
                        Text("Compact").tag(true)
                    }
                    .pickerStyle(.segmented)
                }
            }
            .formStyle(.grouped)
            .padding(24)
        case .sidebar:
            Form {
                Section("Views list") {
                    Toggle("Sort views alphabetically", isOn: $sortViewsAlphabetically)
                    Text("When off, views use the order defined by the app.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
            .padding(24)
        }
    }
}
