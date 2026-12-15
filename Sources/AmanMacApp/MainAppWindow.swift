import SwiftUI

struct MainAppWindow: View {
    static let windowGroupID = "main-app-window"

    @SceneStorage("cardParkWindowID") private var sceneWindowID = UUID().uuidString
    @State private var windowID: String?
    @State private var shouldRestoreOrphans = false
    @StateObject private var navigationHistory = AppNavigationHistory()
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Group {
            if let windowID {
                AppShellView(
                    windowID: windowID,
                    shouldRestoreOrphans: shouldRestoreOrphans,
                    navigationHistory: navigationHistory
                )
            } else {
                ProgressView()
            }
        }
        .onAppear {
            guard windowID == nil else { return }
            let registration = AppWindowRegistry.shared.registerWindow(sceneID: sceneWindowID) {
                openWindow(id: Self.windowGroupID)
            }
            sceneWindowID = registration.windowID
            windowID = registration.windowID
            shouldRestoreOrphans = registration.restoresOrphans
        }
        .onDisappear {
            if let windowID {
                AppWindowRegistry.shared.closeWindow(windowID)
            }
        }
        .toolbar {
            ToolbarItemGroup {
                Button("Back", systemImage: "chevron.backward") {
                    navigationHistory.goBack()
                }
                .disabled(!navigationHistory.canGoBack)
                .help("Go back")

                Button("Forward", systemImage: "chevron.forward") {
                    navigationHistory.goForward()
                }
                .disabled(!navigationHistory.canGoForward)
                .help("Go forward")

                Button("Toggle Views", systemImage: "sidebar.left") {
                    NotificationCenter.default.post(name: .toggleViewsSidebar, object: nil)
                }
                .help("Show or hide the views list")
            }
        }
    }
}
