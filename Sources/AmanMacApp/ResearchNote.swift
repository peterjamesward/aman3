import Foundation
import SwiftUI

struct ResearchNote: Codable, Equatable, Identifiable, Sendable {
    let workspaceID: UUID
    let photoID: String
    var markdown: String
    let createdAt: Date
    var updatedAt: Date
    var citation: ContentCard.Citation? = nil

    var id: String {
        "\(workspaceID.uuidString.lowercased())|\(photoID)"
    }
}

private struct ResearchWorkspaceIDKey: EnvironmentKey {
    static let defaultValue: UUID? = nil
}

extension EnvironmentValues {
    var researchWorkspaceID: UUID? {
        get { self[ResearchWorkspaceIDKey.self] }
        set { self[ResearchWorkspaceIDKey.self] = newValue }
    }
}

@MainActor
final class ResearchNotesCatalog: ObservableObject {
    @Published private var photoIDsByWorkspace: [UUID: Set<String>] = [:]
    @Published private var loadErrors: [UUID: String] = [:]

    private var mutationVersions: [UUID: Int] = [:]

    func hasNote(photoID: String, in workspaceID: UUID) -> Bool {
        photoIDsByWorkspace[workspaceID]?.contains(photoID) == true
    }

    func loadError(for workspaceID: UUID) -> String? {
        loadErrors[workspaceID]
    }

    func load(workspaceID: UUID) async {
        let version = mutationVersions[workspaceID, default: 0]
        do {
            let notes = try await Task.detached(priority: .userInitiated) {
                try OCRIndexStore().researchNotes(workspaceID: workspaceID)
            }.value
            guard mutationVersions[workspaceID, default: 0] == version else { return }
            photoIDsByWorkspace[workspaceID] = Set(notes.map(\.photoID))
            loadErrors.removeValue(forKey: workspaceID)
        } catch {
            guard mutationVersions[workspaceID, default: 0] == version else { return }
            loadErrors[workspaceID] = error.localizedDescription
        }
    }

    func setHasNote(_ hasNote: Bool, photoID: String, in workspaceID: UUID) {
        mutationVersions[workspaceID, default: 0] += 1
        var photoIDs = photoIDsByWorkspace[workspaceID, default: []]
        if hasNote {
            photoIDs.insert(photoID)
        } else {
            photoIDs.remove(photoID)
        }
        photoIDsByWorkspace[workspaceID] = photoIDs
    }
}

struct ResearchNoteBadge: View {
    var body: some View {
        Image(systemName: "note.text")
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(Color.yellow)
            .frame(width: 26, height: 26)
            .background(Color.black.opacity(0.55), in: Circle())
            .accessibilityLabel("Research note")
            .help("Has a research note in this research window")
    }
}

@MainActor
final class ResearchNoteEditorModel: ObservableObject {
    @Published private(set) var note: ResearchNote?
    @Published var markdown = ""
    @Published private(set) var isLoading = false
    @Published private(set) var isSaving = false
    @Published private(set) var errorMessage: String?

    private var workspaceID: UUID?
    private var photoID: String?
    private var pendingSave: ResearchNote?
    private var saveTask: Task<Void, Never>?
    private var contextGeneration = 0

    func load(workspaceID: UUID?, photoID: String) async {
        await waitForPendingSave()
        contextGeneration += 1
        let generation = contextGeneration
        self.workspaceID = workspaceID
        self.photoID = photoID
        note = nil
        markdown = ""
        errorMessage = nil
        isLoading = true

        guard let workspaceID else {
            isLoading = false
            return
        }

        do {
            let note = try await Task.detached(priority: .userInitiated) {
                try OCRIndexStore().researchNote(
                    workspaceID: workspaceID,
                    forPhotoIdentifier: photoID
                )
            }.value
            guard generation == contextGeneration else { return }
            self.note = note
            markdown = note?.markdown ?? ""
        } catch {
            guard generation == contextGeneration else { return }
            errorMessage = error.localizedDescription
        }
        if generation == contextGeneration {
            isLoading = false
        }
    }

    func createNote() async {
        guard let workspaceID, let photoID, note == nil, !isSaving else { return }
        let newNote = ResearchNote(
            workspaceID: workspaceID,
            photoID: photoID,
            markdown: "",
            createdAt: Date(),
            updatedAt: Date()
        )
        isSaving = true
        defer { isSaving = false }

        do {
            let savedNote = try await Task.detached(priority: .userInitiated) {
                try OCRIndexStore().saveResearchNote(newNote)
            }.value
            guard self.workspaceID == workspaceID, self.photoID == photoID else { return }
            note = savedNote
            markdown = savedNote.markdown
            errorMessage = nil
        } catch {
            guard self.workspaceID == workspaceID, self.photoID == photoID else { return }
            errorMessage = error.localizedDescription
        }
    }

    func saveDraft() {
        guard var note, markdown != note.markdown else { return }
        note.markdown = markdown
        note.updatedAt = Date()
        pendingSave = note
        guard saveTask == nil else { return }
        saveTask = Task { @MainActor [weak self] in
            await self?.drainPendingSaves()
        }
    }

    func deleteNote() async {
        guard let note else { return }
        await waitForPendingSave()
        isSaving = true
        defer { isSaving = false }
        do {
            try await Task.detached(priority: .userInitiated) {
                try OCRIndexStore().deleteResearchNote(
                    workspaceID: note.workspaceID,
                    forPhotoIdentifier: note.photoID
                )
            }.value
            guard self.note?.id == note.id else { return }
            self.note = nil
            markdown = ""
            errorMessage = nil
        } catch {
            guard self.note?.id == note.id else { return }
            errorMessage = error.localizedDescription
        }
    }

    private func drainPendingSaves() async {
        while let noteToSave = pendingSave {
            pendingSave = nil
            isSaving = true
            do {
                let savedNote = try await Task.detached(priority: .userInitiated) {
                    try OCRIndexStore().saveResearchNote(noteToSave)
                }.value
                if self.note?.id == noteToSave.id {
                    note = savedNote
                    errorMessage = nil
                }
            } catch {
                if self.note?.id == noteToSave.id {
                    errorMessage = error.localizedDescription
                }
            }
        }
        isSaving = false
        saveTask = nil
    }

    private func waitForPendingSave() async {
        if let saveTask {
            await saveTask.value
        }
    }
}
