import Foundation

struct ParkedContentCard: Codable, Identifiable {
    let id: UUID
    let contentHash: String
    let card: ContentCard

    private enum CodingKeys: String, CodingKey {
        case id
        case contentHash
        case card
    }

    init(card: ContentCard) {
        self.id = UUID()
        self.contentHash = card.deduplicationHash
        self.card = card
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let card = try container.decode(ContentCard.self, forKey: .card)
        self.id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        self.contentHash = try container.decodeIfPresent(String.self, forKey: .contentHash)
            ?? card.deduplicationHash
        self.card = card
    }
}

struct ContentCardParkStore {
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func load(windowID: String, legacyData: Data) throws -> [ParkedContentCard] {
        let key = storageKey(for: windowID)
        if let data = defaults.data(forKey: key) {
            return try JSONDecoder().decode([ParkedContentCard].self, from: data)
        }
        guard !legacyData.isEmpty else { return [] }

        let cards: [ParkedContentCard]
        do {
            cards = try JSONDecoder().decode([ParkedContentCard].self, from: legacyData)
        } catch {
            let legacyCards = try JSONDecoder().decode([ContentCard].self, from: legacyData)
            cards = legacyCards.map(ParkedContentCard.init(card:))
        }
        try save(cards, windowID: windowID)
        return cards
    }

    func save(_ cards: [ParkedContentCard], windowID: String) throws {
        let data = try JSONEncoder().encode(cards)
        defaults.set(data, forKey: storageKey(for: windowID))
    }

    func clear(windowID: String) {
        defaults.removeObject(forKey: storageKey(for: windowID))
    }

    private func storageKey(for windowID: String) -> String {
        "parkedContentCards.\(windowID)"
    }
}

struct OrphanContentCardStore {
    static let storageKey = "orphanContentCards"

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func load() throws -> [ParkedContentCard] {
        guard let data = defaults.data(forKey: Self.storageKey) else { return [] }
        return try JSONDecoder().decode([ParkedContentCard].self, from: data)
    }

    func save(_ cards: [ParkedContentCard]) throws {
        var mergedCards = try load()
        for card in cards where !mergedCards.contains(where: { $0.contentHash == card.contentHash }) {
            mergedCards.append(card)
        }
        guard !mergedCards.isEmpty else {
            clear()
            return
        }
        defaults.set(try JSONEncoder().encode(mergedCards), forKey: Self.storageKey)
    }

    func clear() {
        defaults.removeObject(forKey: Self.storageKey)
    }
}

struct OpenContentCardStore {
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func load(windowID: String) throws -> ContentCard? {
        guard let data = defaults.data(forKey: storageKey(for: windowID)) else { return nil }
        return try JSONDecoder().decode(ContentCard.self, from: data)
    }

    func save(_ card: ContentCard?, windowID: String) throws {
        let key = storageKey(for: windowID)
        guard let card else {
            defaults.removeObject(forKey: key)
            return
        }
        defaults.set(try JSONEncoder().encode(card), forKey: key)
    }

    func clear(windowID: String) {
        defaults.removeObject(forKey: storageKey(for: windowID))
    }

    private func storageKey(for windowID: String) -> String {
        "openContentCard.\(windowID)"
    }
}
