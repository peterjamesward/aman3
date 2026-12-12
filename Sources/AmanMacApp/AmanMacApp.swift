import SwiftUI

@main
struct AmanMacApp: App {
    @AppStorage("appearance") private var appearance = AppearancePreference.system.rawValue

    var body: some Scene {
        WindowGroup {
            AppShellView()
                .frame(minWidth: 850, minHeight: 560)
                .navigationTitle("Aman")
                .preferredColorScheme(AppearancePreference(rawValue: appearance)?.colorScheme)
                .toolbar {
                    ToolbarItem {
                        Button("Toggle Views", systemImage: "sidebar.left") {
                            NotificationCenter.default.post(name: .toggleViewsSidebar, object: nil)
                        }
                        .help("Show or hide the views list")
                    }
                }
        }
        .commands {
            CommandGroup(after: .sidebar) {
                Button("Toggle Views") {
                    NotificationCenter.default.post(name: .toggleViewsSidebar, object: nil)
                }
                .keyboardShortcut("s", modifiers: [.command, .option])
            }
            PhotoImportCommands()
        }
        .windowToolbarStyle(.unified)

        WindowGroup(id: PhotoImportView.windowID) {
            PhotoImportView()
                .frame(minWidth: 520, minHeight: 380)
                .navigationTitle("Import Photos")
        }
        .defaultSize(width: 640, height: 480)

        Settings {
            SettingsView()
                .frame(minWidth: 680, minHeight: 440)
                .preferredColorScheme(AppearancePreference(rawValue: appearance)?.colorScheme)
        }
    }

}

extension Notification.Name {
    static let toggleViewsSidebar = Notification.Name("toggleViewsSidebar")
}
