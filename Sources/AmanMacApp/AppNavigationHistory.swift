import Combine
import Foundation

@MainActor
final class AppNavigationHistory: ObservableObject {
    struct Destination: Equatable {
        let section: AppSection
        let imagePageID: String?
        let contentCard: ContentCard?
        let browseSearchQuery: String
        let searchQuery: String
        let semanticSearchQuery: String
        let knowledgeBaseSearchQuery: String
        let searchTermMode: SearchTermMode
    }

    struct Request: Identifiable {
        let id = UUID()
        let destination: Destination
    }

    @Published private(set) var canGoBack = false
    @Published private(set) var canGoForward = false
    @Published private(set) var request: Request?

    private var destinations: [Destination] = []
    private var currentIndex = -1
    private(set) var isApplyingNavigation = false

    func record(_ destination: Destination) {
        guard !isApplyingNavigation else { return }
        if currentIndex >= 0, destinations[currentIndex] == destination {
            return
        }

        destinations = Array(destinations.prefix(currentIndex + 1))
        destinations.append(destination)
        currentIndex = destinations.count - 1
        updateAvailability()
    }

    func goBack() {
        guard currentIndex > 0 else { return }
        currentIndex -= 1
        applyCurrentDestination()
    }

    func goForward() {
        guard currentIndex + 1 < destinations.count else { return }
        currentIndex += 1
        applyCurrentDestination()
    }

    func finishApplyingNavigation() {
        isApplyingNavigation = false
    }

    private func applyCurrentDestination() {
        isApplyingNavigation = true
        request = Request(destination: destinations[currentIndex])
        updateAvailability()
    }

    private func updateAvailability() {
        canGoBack = currentIndex > 0
        canGoForward = currentIndex + 1 < destinations.count
    }
}
