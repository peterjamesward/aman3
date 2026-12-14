import Foundation

struct ProductContentCard: Codable, Equatable, Identifiable {
    let id: UUID
    var card: ContentCard
    var notes: String?

    init(id: UUID = UUID(), card: ContentCard, notes: String? = nil) {
        self.id = id
        self.card = card
        self.notes = notes
    }
}

struct Product: Codable, Equatable, Identifiable {
    let id: UUID
    var name: String
    var contentCards: [ProductContentCard]

    init(id: UUID = UUID(), name: String, contentCards: [ProductContentCard] = []) {
        self.id = id
        self.name = name
        self.contentCards = contentCards
    }

    var consolidatedMarkdown: String {
        Self.markdown(for: contentCards)
    }

    static func markdown(for contentCards: [ProductContentCard]) -> String {
        contentCards.compactMap { productCard in
            let card = productCard.card
            var parts: [String] = []
            if !card.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                parts.append("### \(card.title)")
            }
            if !card.context.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                parts.append("*\(card.context)*")
            }
            if !card.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                parts.append(card.content)
            }
            return parts.isEmpty ? nil : parts.joined(separator: "\n\n")
        }
        .joined(separator: "\n\n")
    }
}

struct ProductRepository {
    private let directoryURL: URL?
    private let fileManager: FileManager

    init(directoryURL: URL? = nil, fileManager: FileManager = .default) {
        self.directoryURL = directoryURL
        self.fileManager = fileManager
    }

    func products() throws -> [Product] {
        let directory = try prepareDirectory()
        let urls = try fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil
        )
        return try urls
            .filter { $0.lastPathComponent.hasPrefix("product-") && $0.pathExtension == "json" }
            .map { url in
                try JSONDecoder().decode(Product.self, from: Data(contentsOf: url))
            }
            .sorted {
                $0.name.localizedStandardCompare($1.name) == .orderedAscending
            }
    }

    func productCount() throws -> Int {
        let directory = try prepareDirectory()
        let urls = try fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil
        )
        return urls.filter {
            $0.lastPathComponent.hasPrefix("product-") && $0.pathExtension == "json"
        }.count
    }

    func load(id: UUID) throws -> Product? {
        let url = try productURL(for: id)
        guard fileManager.fileExists(atPath: url.path) else { return nil }
        return try JSONDecoder().decode(Product.self, from: Data(contentsOf: url))
    }

    func save(_ product: Product) throws {
        guard !product.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ProductRepositoryError.emptyName
        }
        let data = try JSONEncoder().encode(product)
        try data.write(to: productURL(for: product.id), options: .atomic)
    }

    private func productURL(for id: UUID) throws -> URL {
        try prepareDirectory()
            .appendingPathComponent("product-\(id.uuidString.lowercased()).json")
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
                .appendingPathComponent("Products", isDirectory: true)
        }
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }
}

enum ProductRepositoryError: LocalizedError {
    case emptyName
    case notFound

    var errorDescription: String? {
        switch self {
        case .emptyName:
            "Enter a name before saving this product."
        case .notFound:
            "The selected product is no longer in the repository."
        }
    }
}

extension Notification.Name {
    static let productsDidChange = Notification.Name("productsDidChange")
}
