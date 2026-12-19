import SwiftUI

enum AppSection: String, CaseIterable, Identifiable {
    case overview
    case browse
    case browse2
    case search
    case semanticSearch
    case knowledgeBase
    case product

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: "Overview"
        case .browse: "Browse"
        case .browse2: "Browse 2"
        case .search: "Seek and Ask"
        case .semanticSearch: "Semantic Search"
        case .knowledgeBase: "Knowledge Base"
        case .product: "Product"
        }
    }

    var symbol: String {
        switch self {
        case .overview: "square.grid.2x2"
        case .browse: "folder"
        case .browse2: "rectangle.split.3x1"
        case .search: "magnifyingglass"
        case .semanticSearch: "sparkles"
        case .knowledgeBase: "books.vertical"
        case .product: "shippingbox"
        }
    }
}
