import AppKit
import SwiftUI

struct ResearchWorkspaceCommandActions {
    let workspaceID: UUID
    let saveCopy: () -> Void
}

private struct ResearchWorkspaceCommandActionsKey: FocusedValueKey {
    typealias Value = ResearchWorkspaceCommandActions
}

extension FocusedValues {
    var researchWorkspaceCommandActions: ResearchWorkspaceCommandActions? {
        get { self[ResearchWorkspaceCommandActionsKey.self] }
        set { self[ResearchWorkspaceCommandActionsKey.self] = newValue }
    }
}

struct ResearchWorkspaceCommands: Commands {
    @ObservedObject var store: ResearchWorkspaceStore
    @Environment(\.openWindow) private var openWindow
    @FocusedValue(\.researchWorkspaceCommandActions) private var workspaceActions

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Research Window") {
                createAndOpenWorkspace()
            }
            .keyboardShortcut("n", modifiers: .command)
        }

        CommandGroup(after: .newItem) {
            Menu("Open Research Window") {
                if store.workspaces.isEmpty {
                    Text(store.errorMessage ?? "No saved research windows")
                } else {
                    ForEach(store.workspaces) { workspace in
                        Button(workspace.name) {
                            openWorkspace(workspace)
                        }
                        .disabled(store.openWorkspaceIDs.contains(workspace.id))
                    }
                }
            }

            Button("Save a Copy…") {
                workspaceActions?.saveCopy()
            }
            .disabled(workspaceActions == nil)

            Menu("Delete Research Window…") {
                if store.workspaces.isEmpty {
                    Text(store.errorMessage ?? "No saved research windows")
                } else {
                    ForEach(store.workspaces) { workspace in
                        Button(workspace.name, role: .destructive) {
                            confirmDelete(workspace)
                        }
                        .disabled(store.openWorkspaceIDs.contains(workspace.id))
                    }
                }
            }

            Button("Import Photos…") {
                openWindow(id: PhotoImportView.windowID)
            }
            .keyboardShortcut("i", modifiers: [.command, .option])
        }
    }

    private func createAndOpenWorkspace() {
        do {
            let workspace = try store.createWorkspace()
            openWindow(id: MainAppWindow.windowGroupID, value: workspace.id)
        } catch {
            presentError("Could not create a research window", error: error)
        }
    }

    private func openWorkspace(_ workspace: ResearchWorkspace) {
        guard !store.openWorkspaceIDs.contains(workspace.id) else { return }
        openWindow(id: MainAppWindow.windowGroupID, value: workspace.id)
    }

    private func confirmDelete(_ workspace: ResearchWorkspace) {
        guard !store.openWorkspaceIDs.contains(workspace.id) else { return }
        let alert = NSAlert()
        alert.messageText = "Delete “\(workspace.name)”?"
        alert.informativeText = "This permanently deletes the saved research window. Archive material is not affected."
        alert.addButton(withTitle: "Delete")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        do {
            try store.delete(workspace.id)
        } catch {
            presentError("Could not delete the research window", error: error)
            return
        }

        do {
            try OCRIndexStore().deleteResearchNotes(workspaceID: workspace.id)
        } catch {
            presentError("The research window was deleted, but its notes could not be removed", error: error)
        }

        let workspaceID = workspace.id.uuidString
        ContentCardParkStore().clear(windowID: workspaceID)
        OpenContentCardStore().clear(windowID: workspaceID)
        UserDefaults.standard.removeObject(forKey: "recentSemanticQuestions.\(workspaceID)")
        ResearchWorkspaceSceneStore().removeAssociations(for: workspace.id)
    }

    private func presentError(_ title: String, error: Error) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = error.localizedDescription
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }
}
