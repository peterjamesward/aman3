import SwiftUI

struct MainAppWindow: View {
    static let windowGroupID = "main-app-window"

    @SceneStorage("cardParkWindowID") private var sceneWindowID = UUID().uuidString
    @State private var windowID: String?
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Group {
            if let windowID {
                AppShellView(windowID: windowID)
            } else {
                ProgressView()
            }
        }
        .onAppear {
            guard windowID == nil else { return }
            let registeredWindowID = AppWindowRegistry.shared.registerWindow(sceneID: sceneWindowID) {
                openWindow(id: Self.windowGroupID)
            }
            sceneWindowID = registeredWindowID
            windowID = registeredWindowID
        }
        .onDisappear {
            if let windowID {
                AppWindowRegistry.shared.closeWindow(windowID)
            }
        }
    }
}
