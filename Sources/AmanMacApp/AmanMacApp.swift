import SwiftUI
import AppKit

@main
struct AmanMacApp: App {
    @NSApplicationDelegateAdaptor(AppWindowAppDelegate.self) private var appDelegate
    @AppStorage("appearance") private var appearance = AppearancePreference.system.rawValue
    @AppStorage(MarkdownOutputPreferences.zoomKey) private var outputTextZoom = 1.0

    var body: some Scene {
        WindowGroup(id: MainAppWindow.windowGroupID) {
            MainAppWindow()
                .frame(minWidth: 850, minHeight: 560)
                .navigationTitle("Aman")
                .preferredColorScheme(AppearancePreference(rawValue: appearance)?.colorScheme)
        }
        .commands {
            CommandGroup(after: .sidebar) {
                Button("Toggle Views") {
                    NotificationCenter.default.post(name: .toggleViewsSidebar, object: nil)
                }
                .keyboardShortcut("s", modifiers: [.command, .option])
            }
            CommandMenu("Text Output") {
                Button("Increase Text Size") {
                    outputTextZoom = min(
                        outputTextZoom + MarkdownOutputPreferences.zoomStep,
                        MarkdownOutputPreferences.maximumZoom
                    )
                }
                .keyboardShortcut("+", modifiers: .command)

                Button("Decrease Text Size") {
                    outputTextZoom = max(
                        outputTextZoom - MarkdownOutputPreferences.zoomStep,
                        MarkdownOutputPreferences.minimumZoom
                    )
                }
                .keyboardShortcut("-", modifiers: .command)

                Button("Reset Text Size") {
                    outputTextZoom = 1
                }
                .keyboardShortcut("0", modifiers: .command)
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
