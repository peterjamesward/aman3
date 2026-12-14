import SwiftUI

struct MainAppWindow: View {
    static let windowGroupID = "main-app-window"

    @SceneStorage("cardParkWindowID") private var sceneWindowID = UUID().uuidString
    @State private var windowID: String?
    @State private var shouldRestoreOrphans = false
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Group {
            if let windowID {
                AppShellView(windowID: windowID, shouldRestoreOrphans: shouldRestoreOrphans)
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
    }
}
