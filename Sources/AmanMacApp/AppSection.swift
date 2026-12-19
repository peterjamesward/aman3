import SwiftUI

enum AppSection: String, CaseIterable, Codable, Identifiable {
    case overview
    case browse
    case search
    case semanticSearch
    case knowledgeBase
    case product

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: "Overview"
        case .browse: "Browse"
        case .search: "Seek and Ask"
        case .semanticSearch: "Semantic Search"
        case .knowledgeBase: "Knowledge Base"
        case .product: "Product"
        }
    }

    var symbol: String {
        switch self {
        case .overview: "square.grid.2x2"
        case .browse: "rectangle.split.3x1"
        case .search: "magnifyingglass"
        case .semanticSearch: "sparkles"
        case .knowledgeBase: "books.vertical"
        case .product: "shippingbox"
        }
    }
}
