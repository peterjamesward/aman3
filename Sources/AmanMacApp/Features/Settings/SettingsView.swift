import SwiftUI

private enum SettingsSection: String, CaseIterable, Identifiable {
    case general
    case appearance
    case sidebar
    case navigation
    case draftingStyles
    case storage
    case languageModels
    case diagrams
    case myst

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: "General"
        case .appearance: "Appearance"
        case .sidebar: "Sidebar"
        case .navigation: "Navigation"
        case .draftingStyles: "Drafting styles"
        case .storage: "Storage"
        case .languageModels: "Language models"
        case .diagrams: "Diagrams"
        case .myst: "MyST"
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .appearance: "paintbrush"
        case .sidebar: "sidebar.left"
        case .navigation: "arrow.left.arrow.right"
        case .draftingStyles: "text.alignleft"
        case .storage: "externaldrive"
        case .languageModels: "cpu"
        case .diagrams: "arrow.triangle.branch"
        case .myst: "book.closed"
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
    @AppStorage("settingsSelectedSection") private var selectedSectionRaw = SettingsSection.general.rawValue
    @AppStorage("showSampleActivity") private var showSampleActivity = true
    @AppStorage("appearance") private var appearance = AppearancePreference.system.rawValue
    @AppStorage("compactLayout") private var compactLayout = false
    @AppStorage("showInnerFolders") private var showInnerFolders = true
    @AppStorage("sortViewsAlphabetically") private var sortViewsAlphabetically = false
    @AppStorage("mystExportBibTeX") private var mystExportBibTeX = false
    @AppStorage("mystAuthorName") private var mystAuthorName = ""
    @State private var isDeleteConfirmationPresented = false
    @State private var isDeletingPhotoData = false
    @State private var storageError: String?

    var body: some View {
        NavigationSplitView {
            List(selection: selectionBinding) {
                ForEach(SettingsSection.allCases) { section in
                    Label(section.title, systemImage: section.symbol)
                        .tag(section as SettingsSection?)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            selectedSectionRaw = section.rawValue
                        }
                        .appListRow(isSelected: selectedSection == section)
                }
            }
            .appListSurface()
            .navigationTitle("Settings")
            .navigationSplitViewColumnWidth(min: 170, ideal: 190)
        } detail: {
            settingsDetail
                .navigationTitle(selectedSection.title)
                .frame(minWidth: 400, maxWidth: .infinity, maxHeight: .infinity)
        }
        .navigationSplitViewStyle(.prominentDetail)
        .alert("Delete all photo data?", isPresented: $isDeleteConfirmationPresented) {
            Button("Delete Data", role: .destructive) {
                deletePhotoData()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This removes imported text and index data from Aman. Photos in your library will not be changed.")
        }
    }

    private var selectedSection: SettingsSection {
        SettingsSection(rawValue: selectedSectionRaw) ?? .general
    }

    private var selectionBinding: Binding<SettingsSection?> {
        Binding(
            get: { selectedSection },
            set: { selectedSectionRaw = ($0 ?? .general).rawValue }
        )
    }

    @ViewBuilder
    private var settingsDetail: some View {
        switch selectedSection {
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
                    LabeledContent("Platform", value: "macOS 26 or later")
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

                    Toggle("Show inner folders", isOn: $showInnerFolders)
                    Text("Show nested folders in the Photos browser.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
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
        case .navigation:
            NavigationSettingsView()
        case .draftingStyles:
            DraftingStylesSettingsView()
        case .storage:
            Form {
                Section("Photos index") {
                    Text("Remove all text and index data imported from Photos. This is useful for testing a fresh import.")
                        .font(.callout)
                        .foregroundStyle(.secondary)

                    Button("Delete All Photo Data…", role: .destructive) {
                        isDeleteConfirmationPresented = true
                    }
                    .disabled(isDeletingPhotoData)

                    if isDeletingPhotoData {
                        ProgressView("Deleting photo data…")
                    }

                    if let storageError {
                        Label(storageError, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.red)
                            .textSelection(.enabled)
                    }
                }
            }
            .formStyle(.grouped)
            .padding(24)
        case .languageModels:
            LanguageModelsSettingsView()
        case .diagrams:
            DiagramsSettingsView()
        case .myst:
            Form {
                Section("Product exports") {
                    TextField("Author's name", text: $mystAuthorName)
                    Toggle("Include BibTeX archive references", isOn: $mystExportBibTeX)
                    Text("This name is included in exported MyST project metadata. BibTeX archive entries continue to leave each source's author and publication date unspecified.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
            .padding(24)
        }
    }

    private func deletePhotoData() {
        isDeletingPhotoData = true
        storageError = nil
        Task {
            do {
                try await Task.detached(priority: .userInitiated) {
                    try OCRIndexStore(migrateLegacyJSON: false).deleteAllIndexedData()
                }.value
                NotificationCenter.default.post(name: .photoLibraryIndexDidChange, object: nil)
            } catch {
                storageError = error.localizedDescription
            }
            isDeletingPhotoData = false
        }
    }
}
