import Foundation
import Combine

struct DraftingStyle: Codable, Equatable, Identifiable {
    let id: UUID
    var name: String
    var instructions: String

    static let defaultStyle = DraftingStyle(
        name: "Default",
        instructions: "Write a clear, well-structured answer that directly addresses the question. Use only information supported by the selected sources, and include the supplied citation markers for factual claims."
    )

    static let samples = [
        DraftingStyle(
            name: "Narrative with quotations",
            instructions: "Write a coherent narrative that advances an argument in response to the research question. Support the argument with relevant evidence, include brief exact quotations where they strengthen the point, and cite every factual claim and quotation using the supplied citation markers. Do not invent or silently alter quoted wording."
        ),
        defaultStyle,
        DraftingStyle(
            name: "Bullet points with citations",
            instructions: "Present the answer as concise, informative bullet points. Each bullet should make one evidence-based point and include the supplied citation marker or markers that support it. Avoid uncited introductory or concluding claims."
        ),
        DraftingStyle(
            name: "Active-voice narrative",
            instructions: "Write a natural, free-flowing narrative in active voice. Keep the prose direct and readable, avoid unnecessary headings, and place the supplied citation references at the end of each paragraph. Use only supported facts and ensure the references support every factual statement in that paragraph."
        ),
        DraftingStyle(
            name: "Publisher's summary",
            instructions: "Write a concise, engaging publisher's summary in the style of copy on the back cover of a book. Introduce the subject, its significance, and the central questions in accessible language without inventing dramatic details or overstating what the selected evidence establishes. Cite factual claims with the supplied citation markers."
        ),
        DraftingStyle(
            name: "Diagram",
            instructions: "Represent the answer as a Mermaid flowchart that makes the key evidence-supported people, events, or relationships easy to understand. Use concise node labels and include the supplied citation marker in each factual node label. Do not add unsupported nodes or connections, and return only a fenced ```mermaid diagram."
        )
    ]

    init(id: UUID = UUID(), name: String, instructions: String) {
        self.id = id
        self.name = name
        self.instructions = instructions
    }
}

@MainActor
final class DraftingStyleStore: ObservableObject {
    @Published private(set) var styles: [DraftingStyle]
    @Published private(set) var persistenceError: String?
    @Published private(set) var requiresReset: Bool

    private let defaults: UserDefaults
    private let storageKey = "draftingStyles"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults

        guard let data = defaults.data(forKey: storageKey) else {
            styles = DraftingStyle.samples
            persistenceError = nil
            requiresReset = false
            save()
            return
        }

        do {
            styles = try JSONDecoder().decode([DraftingStyle].self, from: data)
            persistenceError = nil
            requiresReset = false
        } catch {
            styles = []
            persistenceError = "Saved drafting styles could not be loaded: \(error.localizedDescription)"
            requiresReset = true
        }
    }

    @discardableResult
    func addStyle() -> DraftingStyle {
        let style = DraftingStyle(name: "New style", instructions: "")
        styles.append(style)
        save()
        return style
    }

    func update(_ style: DraftingStyle) {
        guard let index = styles.firstIndex(where: { $0.id == style.id }) else { return }
        styles[index] = style
        save()
    }

    func deleteStyle(id: UUID) {
        styles.removeAll { $0.id == id }
        save()
    }

    func reset() {
        styles = []
        save()
    }

    private func save() {
        do {
            defaults.set(try JSONEncoder().encode(styles), forKey: storageKey)
            persistenceError = nil
            requiresReset = false
        } catch {
            persistenceError = "Drafting styles could not be saved: \(error.localizedDescription)"
        }
    }
}
