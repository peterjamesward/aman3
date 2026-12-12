import SwiftUI

struct PhotoImportCommands: Commands {
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(after: .newItem) {
            Button("Import Photos…") {
                openWindow(id: PhotoImportView.windowID)
            }
            .keyboardShortcut("i", modifiers: [.command, .option])
        }
    }
}
