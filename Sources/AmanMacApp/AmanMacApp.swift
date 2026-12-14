import SwiftUI
import AppKit

@main
struct AmanMacApp: App {
    @NSApplicationDelegateAdaptor(AppWindowAppDelegate.self) private var appDelegate
    @AppStorage("appearance") private var appearance = AppearancePreference.system.rawValue

    var body: some Scene {
        WindowGroup(id: MainAppWindow.windowGroupID) {
            MainAppWindow()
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

private final class AppWindowAppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        AppWindowRegistry.shared.markAppTerminating()
        return .terminateNow
    }
}
