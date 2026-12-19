import Combine
import Foundation

enum ResearchPlanStatus: String, Codable, CaseIterable, Identifiable {
    case notStarted
    case inProgress
    case complete

    var id: String { rawValue }

    var title: String {
        switch self {
        case .notStarted: "Not started"
        case .inProgress: "In progress"
        case .complete: "Complete"
        }
    }

    var symbol: String {
        switch self {
        case .notStarted: "circle"
        case .inProgress: "arrow.triangle.2.circlepath"
        case .complete: "checkmark.circle.fill"
        }
    }
}

struct ResearchPlanFolder: Codable, Equatable, Identifiable {
    let id: String
    var name: String
    var path: [String]
    var status: ResearchPlanStatus

    init(
        id: String,
        name: String,
        path: [String],
        status: ResearchPlanStatus = .notStarted
    ) {
        self.id = id
        self.name = name
        self.path = path
        self.status = status
    }
}

struct ResearchWorkspaceState: Codable, Equatable {
    var selectedSection: AppSection = .overview
    var browseSearchQuery = ""
    var searchQuery = ""
    var semanticSearchQuery = ""
    var knowledgeBaseSearchQuery = ""
    var searchTermMode: SearchTermMode = .all
    var planningFolders: [ResearchPlanFolder] = []

    init(
        selectedSection: AppSection = .overview,
        browseSearchQuery: String = "",
        searchQuery: String = "",
        semanticSearchQuery: String = "",
        knowledgeBaseSearchQuery: String = "",
        searchTermMode: SearchTermMode = .all,
        planningFolders: [ResearchPlanFolder] = []
    ) {
        self.selectedSection = selectedSection
        self.browseSearchQuery = browseSearchQuery
        self.searchQuery = searchQuery
        self.semanticSearchQuery = semanticSearchQuery
        self.knowledgeBaseSearchQuery = knowledgeBaseSearchQuery
        self.searchTermMode = searchTermMode
        self.planningFolders = planningFolders
    }

    private enum CodingKeys: String, CodingKey {
        case selectedSection
        case browseSearchQuery
        case searchQuery
        case semanticSearchQuery
        case knowledgeBaseSearchQuery
        case searchTermMode
        case planningFolders
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            selectedSection: try container.decodeIfPresent(AppSection.self, forKey: .selectedSection) ?? .overview,
            browseSearchQuery: try container.decodeIfPresent(String.self, forKey: .browseSearchQuery) ?? "",
            searchQuery: try container.decodeIfPresent(String.self, forKey: .searchQuery) ?? "",
            semanticSearchQuery: try container.decodeIfPresent(String.self, forKey: .semanticSearchQuery) ?? "",
            knowledgeBaseSearchQuery: try container.decodeIfPresent(String.self, forKey: .knowledgeBaseSearchQuery) ?? "",
            searchTermMode: try container.decodeIfPresent(SearchTermMode.self, forKey: .searchTermMode) ?? .all,
            planningFolders: try container.decodeIfPresent([ResearchPlanFolder].self, forKey: .planningFolders) ?? []
        )
    }
}

struct ResearchWorkspace: Codable, Equatable, Identifiable {
    let id: UUID
    var name: String
    var state: ResearchWorkspaceState

    init(
        id: UUID = UUID(),
        name: String,
        state: ResearchWorkspaceState = ResearchWorkspaceState()
    ) {
        self.id = id
        self.name = name
        self.state = state
    }
}

struct ResearchWorkspaceRepository {
    private let directoryURL: URL?
    private let fileManager: FileManager

    init(directoryURL: URL? = nil, fileManager: FileManager = .default) {
        self.directoryURL = directoryURL
        self.fileManager = fileManager
    }

    func workspaces() throws -> [ResearchWorkspace] {
        let directory = try prepareDirectory()
        let urls = try fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil
        )
        return try urls
            .filter { $0.lastPathComponent.hasPrefix("workspace-") && $0.pathExtension == "json" }
            .map { url in
                try JSONDecoder().decode(ResearchWorkspace.self, from: Data(contentsOf: url))
            }
            .sorted {
                $0.name.localizedStandardCompare($1.name) == .orderedAscending
            }
    }

    func load(id: UUID) throws -> ResearchWorkspace? {
        let url = try workspaceURL(for: id)
        guard fileManager.fileExists(atPath: url.path) else { return nil }
        return try JSONDecoder().decode(ResearchWorkspace.self, from: Data(contentsOf: url))
    }

    func save(_ workspace: ResearchWorkspace) throws {
        guard !workspace.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ResearchWorkspaceError.emptyName
        }
        let data = try JSONEncoder().encode(workspace)
        try data.write(to: workspaceURL(for: workspace.id), options: .atomic)
    }

    func delete(id: UUID) throws {
        let url = try workspaceURL(for: id)
        guard fileManager.fileExists(atPath: url.path) else {
            throw ResearchWorkspaceError.notFound
        }
        try fileManager.removeItem(at: url)
    }

    private func workspaceURL(for id: UUID) throws -> URL {
        try prepareDirectory()
            .appendingPathComponent("workspace-\(id.uuidString.lowercased()).json")
    }

    private func prepareDirectory() throws -> URL {
        let directory: URL
        if let directoryURL {
            directory = directoryURL
        } else {
            let applicationSupport = try fileManager.url(
                for: .applicationSupportDirectory,
                in: .userDomainMask,
                appropriateFor: nil,
                create: true
            )
            directory = applicationSupport
                .appendingPathComponent("Aman", isDirectory: true)
                .appendingPathComponent("Research Windows", isDirectory: true)
        }
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }
}

enum ResearchWorkspaceError: LocalizedError {
    case emptyName
    case notFound
    case alreadyOpen
    case repositoryUnavailable(String)

    var errorDescription: String? {
        switch self {
        case .emptyName:
            "A research window must have a name."
        case .notFound:
            "The selected research window is no longer saved."
        case .alreadyOpen:
            "Close this research window before deleting it."
        case .repositoryUnavailable(let message):
            "Saved research windows could not be loaded: \(message)"
        }
    }
}

@MainActor
final class ResearchWorkspaceStore: ObservableObject {
    @Published private(set) var workspaces: [ResearchWorkspace] = []
    @Published private(set) var openWorkspaceIDs = Set<UUID>()
    @Published private(set) var errorMessage: String?

    private let repository: ResearchWorkspaceRepository
    private let repositoryLoadError: String?

    init(repository: ResearchWorkspaceRepository = ResearchWorkspaceRepository()) {
        self.repository = repository
        do {
            workspaces = try repository.workspaces()
            repositoryLoadError = nil
        } catch {
            repositoryLoadError = error.localizedDescription
            errorMessage = "Could not read saved research windows: \(error.localizedDescription)"
        }
    }

    func workspace(id: UUID) -> ResearchWorkspace? {
        workspaces.first { $0.id == id }
    }

    func createWorkspace() throws -> ResearchWorkspace {
        try ensureRepositoryLoaded()
        let workspace = ResearchWorkspace(name: nextUnnamedName())
        try persist(workspace)
        return workspace
    }

    func saveCopy(of id: UUID) throws -> ResearchWorkspace {
        try ensureRepositoryLoaded()
        guard let source = workspace(id: id) else {
            throw ResearchWorkspaceError.notFound
        }
        let copy = ResearchWorkspace(
            name: "Copy of \(source.name)",
            state: source.state
        )
        try persist(copy)
        return copy
    }

    func rename(_ id: UUID, to requestedName: String) throws {
        try ensureRepositoryLoaded()
        guard var workspace = workspace(id: id) else {
            throw ResearchWorkspaceError.notFound
        }
        let name = requestedName.trimmingCharacters(in: .whitespacesAndNewlines)
        workspace.name = name.isEmpty ? nextUnnamedName(excluding: id) : name
        try persist(workspace)
    }

    func saveState(_ state: ResearchWorkspaceState, for id: UUID) throws {
        try ensureRepositoryLoaded()
        guard var workspace = workspace(id: id) else {
            throw ResearchWorkspaceError.notFound
        }
        workspace.state = state
        try persist(workspace)
    }

    func delete(_ id: UUID) throws {
        try ensureRepositoryLoaded()
        guard !openWorkspaceIDs.contains(id) else {
            throw ResearchWorkspaceError.alreadyOpen
        }
        try repository.delete(id: id)
        workspaces.removeAll { $0.id == id }
        errorMessage = nil
    }

    func markOpen(_ id: UUID) {
        openWorkspaceIDs.insert(id)
    }

    func markClosed(_ id: UUID) {
        openWorkspaceIDs.remove(id)
    }

    private func ensureRepositoryLoaded() throws {
        if let repositoryLoadError {
            throw ResearchWorkspaceError.repositoryUnavailable(repositoryLoadError)
        }
    }

    private func persist(_ workspace: ResearchWorkspace) throws {
        do {
            try repository.save(workspace)
            workspaces.removeAll { $0.id == workspace.id }
            workspaces.append(workspace)
            workspaces.sort {
                $0.name.localizedStandardCompare($1.name) == .orderedAscending
            }
            errorMessage = nil
        } catch {
            errorMessage = "Could not save the research window: \(error.localizedDescription)"
            throw error
        }
    }

    private func nextUnnamedName(excluding id: UUID? = nil) -> String {
        let names = Set(
            workspaces
                .filter { $0.id != id }
                .map { $0.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        )
        var index = 1
        while names.contains("unnamed \(index)") {
            index += 1
        }
        return "Unnamed \(index)"
    }
}

struct ResearchWorkspaceSceneStore {
    private static let storageKey = "researchWorkspaceIDsByScene"
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func workspaceID(for sceneID: String) -> UUID? {
        guard let workspaceIDs = defaults.dictionary(forKey: Self.storageKey) as? [String: String],
              let value = workspaceIDs[sceneID] else {
            return nil
        }
        return UUID(uuidString: value)
    }

    func associate(_ workspaceID: UUID, with sceneID: String) {
        var workspaceIDs = defaults.dictionary(forKey: Self.storageKey) as? [String: String] ?? [:]
        workspaceIDs[sceneID] = workspaceID.uuidString
        defaults.set(workspaceIDs, forKey: Self.storageKey)
    }

    func removeAssociations(for workspaceID: UUID) {
        var workspaceIDs = defaults.dictionary(forKey: Self.storageKey) as? [String: String] ?? [:]
        workspaceIDs = workspaceIDs.filter { $0.value.caseInsensitiveCompare(workspaceID.uuidString) != .orderedSame }
        defaults.set(workspaceIDs, forKey: Self.storageKey)
    }

    func removeAssociation(for sceneID: String) {
        var workspaceIDs = defaults.dictionary(forKey: Self.storageKey) as? [String: String] ?? [:]
        workspaceIDs.removeValue(forKey: sceneID)
        defaults.set(workspaceIDs, forKey: Self.storageKey)
    }
}
