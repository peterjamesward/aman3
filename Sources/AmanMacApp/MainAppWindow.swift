import AppKit
import SwiftUI

private struct ResearchWindowTitlebar: NSViewRepresentable {
    let title: String

    func makeNSView(context: Context) -> TitlebarTitleHiderView {
        let view = TitlebarTitleHiderView()
        view.update(title: title)
        return view
    }

    func updateNSView(_ nsView: TitlebarTitleHiderView, context: Context) {
        nsView.update(title: title)
    }
}

private final class TitlebarTitleHiderView: NSView {
    private var title = ""

    func update(title: String) {
        self.title = title
        updateWindow()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateWindow()
    }

    private func updateWindow() {
        guard let window else { return }
        window.title = title
        window.titleVisibility = .hidden
    }
}

struct MainAppWindow: View {
    static let windowGroupID = "main-app-window"

    @Binding var workspaceID: UUID?
    @SceneStorage("cardParkWindowID") private var sceneWindowID = UUID().uuidString
    @State private var windowID: String?
    @State private var shouldRestoreOrphans = false
    @State private var setupError: String?
    @State private var draftWorkspaceName = ""
    @FocusState private var isWorkspaceNameFocused: Bool
    @StateObject private var navigationHistory = AppNavigationHistory()
    @EnvironmentObject private var workspaceStore: ResearchWorkspaceStore
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Group {
            if let windowID,
               let workspaceID,
               let workspace = workspaceStore.workspace(id: workspaceID) {
                AppShellView(
                    windowID: workspace.id.uuidString,
                    sceneWindowID: windowID,
                    workspace: workspace,
                    shouldRestoreOrphans: shouldRestoreOrphans,
                    navigationHistory: navigationHistory
                )
                .environment(\.researchWorkspaceID, workspace.id)
                .toolbar {
                    ToolbarItem(placement: .navigation) {
                        TextField("Research window name", text: $draftWorkspaceName)
                            .textFieldStyle(.plain)
                            .font(.title2.weight(.semibold))
                            .multilineTextAlignment(.leading)
                            .padding(.leading, 12)
                            .frame(width: 280)
                            .focused($isWorkspaceNameFocused)
                            .help("Edit the research window name")
                            .accessibilityLabel("Research window name")
                            .onSubmit {
                                commitWorkspaceName(workspace)
                            }
                            .onChange(of: isWorkspaceNameFocused) { _, isFocused in
                                if !isFocused {
                                    commitWorkspaceName(workspace)
                                }
                            }
                            .onChange(of: workspace.name) { _, name in
                                if !isWorkspaceNameFocused {
                                    draftWorkspaceName = name
                                }
                            }
                    }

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
                .background(ResearchWindowTitlebar(title: workspace.name))
                .focusedSceneValue(
                    \.researchWorkspaceCommandActions,
                    ResearchWorkspaceCommandActions(workspaceID: workspace.id) {
                        saveCopy(of: workspace.id)
                    }
                )
                .onAppear {
                    if draftWorkspaceName.isEmpty {
                        draftWorkspaceName = workspace.name
                    }
                }
            } else if let setupError {
                VStack(spacing: 12) {
                    Label("Could not open this research window", systemImage: "exclamationmark.triangle")
                        .font(.headline)
                    Text(setupError)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .padding(32)
            } else {
                ProgressView()
            }
        }
        .onAppear {
            registerWindow()
        }
        .onDisappear {
            if let windowID {
                AppWindowRegistry.shared.closeWindow(windowID)
                if !AppWindowRegistry.shared.appIsTerminating {
                    ResearchWorkspaceSceneStore().removeAssociation(for: windowID)
                    if let workspaceID {
                        workspaceStore.markClosed(workspaceID)
                    }
                }
            }
        }
        .onChange(of: workspaceID) { _, id in
            guard let id, workspaceStore.workspace(id: id) != nil else { return }
            workspaceStore.markOpen(id)
            if let workspace = workspaceStore.workspace(id: id) {
                draftWorkspaceName = workspace.name
            }
        }
    }

    private func registerWindow() {
        guard windowID == nil else { return }
        let sceneStore = ResearchWorkspaceSceneStore()
        let isNewWorkspaceWindow = workspaceID.map {
            sceneStore.workspaceID(for: sceneWindowID) != $0
        } ?? false
        let registration = AppWindowRegistry.shared.registerWindow(
            sceneID: sceneWindowID,
            isNewWindow: isNewWorkspaceWindow
        ) {
            openWindow(id: Self.windowGroupID)
        }
        sceneWindowID = registration.windowID
        windowID = registration.windowID
        shouldRestoreOrphans = registration.restoresOrphans

        do {
            let resolvedWorkspaceID: UUID
            if let workspaceID {
                guard workspaceStore.workspace(id: workspaceID) != nil else {
                    throw ResearchWorkspaceError.notFound
                }
                resolvedWorkspaceID = workspaceID
            } else if let restoredID = sceneStore.workspaceID(for: registration.windowID),
                      workspaceStore.workspace(id: restoredID) != nil {
                resolvedWorkspaceID = restoredID
                workspaceID = restoredID
            } else {
                let workspace = try workspaceStore.createWorkspace()
                resolvedWorkspaceID = workspace.id
                workspaceID = workspace.id
                ResearchWorkspaceSceneStore().associate(workspace.id, with: registration.windowID)
            }

            if workspaceID != nil {
                sceneStore.associate(resolvedWorkspaceID, with: registration.windowID)
            }
            workspaceStore.markOpen(resolvedWorkspaceID)
            draftWorkspaceName = workspaceStore.workspace(id: resolvedWorkspaceID)?.name ?? ""
        } catch {
            setupError = error.localizedDescription
        }
    }

    private func commitWorkspaceName(_ workspace: ResearchWorkspace) {
        do {
            try workspaceStore.rename(workspace.id, to: draftWorkspaceName)
            draftWorkspaceName = workspaceStore.workspace(id: workspace.id)?.name ?? draftWorkspaceName
        } catch {
            draftWorkspaceName = workspace.name
            presentError("Could not save the research window name", error: error)
        }
    }

    private func saveCopy(of id: UUID) {
        let copy: ResearchWorkspace
        do {
            copy = try workspaceStore.saveCopy(of: id)
        } catch {
            presentError("Could not save a copy", error: error)
            return
        }

        do {
            try copyAuxiliaryData(from: id, to: copy.id)
            openWindow(id: Self.windowGroupID, value: copy.id)
        } catch {
            let copyID = copy.id.uuidString
            ContentCardParkStore().clear(windowID: copyID)
            OpenContentCardStore().clear(windowID: copyID)
            UserDefaults.standard.removeObject(forKey: "recentSemanticQuestions.\(copyID)")
            do {
                try workspaceStore.delete(copy.id)
            } catch {
                presentError("A partial copy could not be removed", error: error)
                return
            }
            presentError("Could not save a copy", error: error)
        }
    }

    private func copyAuxiliaryData(from sourceID: UUID, to destinationID: UUID) throws {
        let sourceKey = sourceID.uuidString
        let destinationKey = destinationID.uuidString
        let parkStore = ContentCardParkStore()
        let parkedCards = try parkStore.load(windowID: sourceKey, legacyData: Data())
            .map { ParkedContentCard(card: $0.card) }
        try parkStore.save(parkedCards, windowID: destinationKey)

        let openCardStore = OpenContentCardStore()
        let openCard = try openCardStore.load(windowID: sourceKey)
        try openCardStore.save(openCard, windowID: destinationKey)

        let recentQuestionsKey = "recentSemanticQuestions.\(sourceKey)"
        if let questions = UserDefaults.standard.stringArray(forKey: recentQuestionsKey) {
            UserDefaults.standard.set(questions, forKey: "recentSemanticQuestions.\(destinationKey)")
        }

        try OCRIndexStore().copyResearchNotes(from: sourceID, to: destinationID)
    }

    private func presentError(_ title: String, error: Error) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = error.localizedDescription
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }
}
