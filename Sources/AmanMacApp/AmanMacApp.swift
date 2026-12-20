import SwiftUI
import AppKit

@main
struct AmanMacApp: App {
    @NSApplicationDelegateAdaptor(AppWindowAppDelegate.self) private var appDelegate
    @AppStorage("appearance") private var appearance = AppearancePreference.system.rawValue
    @AppStorage(MarkdownOutputPreferences.zoomKey) private var outputTextZoom = 1.0
    @StateObject private var workspaceStore = ResearchWorkspaceStore()
    @StateObject private var researchNotesCatalog = ResearchNotesCatalog()

    var body: some Scene {
        WindowGroup(id: MainAppWindow.windowGroupID, for: UUID.self) { $workspaceID in
            MainAppWindow(workspaceID: $workspaceID)
                .environmentObject(workspaceStore)
                .environmentObject(researchNotesCatalog)
                .frame(minWidth: 850, minHeight: 560)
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
            ResearchWorkspaceCommands(store: workspaceStore)
        }
        .windowToolbarStyle(.unified)

        WindowGroup(id: PhotoImportView.windowID) {
            PhotoImportView()
                .frame(minWidth: 520, minHeight: 380)
                .navigationTitle("Import Photos")
        }
        .defaultSize(width: 640, height: 480)

        WindowGroup(id: ImageViewerWindow.windowID, for: ImageViewerRequest.self) { $request in
            ImageViewerWindow(request: $request)
                .environmentObject(researchNotesCatalog)
                .frame(minWidth: 720, minHeight: 520)
                .preferredColorScheme(AppearancePreference(rawValue: appearance)?.colorScheme)
        }
        .defaultSize(width: 1000, height: 760)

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
