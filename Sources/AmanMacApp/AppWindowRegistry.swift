import Foundation

@MainActor
final class AppWindowRegistry {
    static let shared = AppWindowRegistry()

    private let defaults: UserDefaults
    private let storageKey = "mainAppWindowIDs"
    private var windowIDs: [String]
    private var activeWindowIDs = Set<String>()
    private var didBeginRestoration = false
    private var isTerminating = false

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.windowIDs = defaults.stringArray(forKey: storageKey) ?? []
    }

    func registerWindow(sceneID: String, openWindow: @escaping () -> Void) -> String {
        if !didBeginRestoration {
            didBeginRestoration = true
            if windowIDs.isEmpty {
                windowIDs = [sceneID]
                activeWindowIDs.insert(sceneID)
                saveWindowIDs()
                return sceneID
            }

            let windowID = windowIDs.contains(sceneID) ? sceneID : windowIDs[0]
            activeWindowIDs.insert(windowID)
            Task { @MainActor in
                await Task.yield()
                let missingWindowCount = windowIDs.filter { !activeWindowIDs.contains($0) }.count
                for _ in 0..<missingWindowCount {
                    openWindow()
                }
            }
            return windowID
        }

        if windowIDs.contains(sceneID), !activeWindowIDs.contains(sceneID) {
            activeWindowIDs.insert(sceneID)
            return sceneID
        }

        if let windowID = windowIDs.first(where: { !activeWindowIDs.contains($0) }) {
            activeWindowIDs.insert(windowID)
            return windowID
        }

        activeWindowIDs.insert(sceneID)
        if !windowIDs.contains(sceneID) {
            windowIDs.append(sceneID)
            saveWindowIDs()
        }
        return sceneID
    }

    func closeWindow(_ windowID: String) {
        activeWindowIDs.remove(windowID)
        guard !isTerminating else { return }
        windowIDs.removeAll { $0 == windowID }
        saveWindowIDs()
    }

    func markAppTerminating() {
        isTerminating = true
    }

    private func saveWindowIDs() {
        defaults.set(windowIDs, forKey: storageKey)
    }
}
