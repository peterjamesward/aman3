import SwiftUI

enum AppSection: String, CaseIterable, Identifiable {
    case overview
    case browse
    case search

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: "Overview"
        case .browse: "Browse"
        case .search: "Seek and Ask"
        }
    }

    var symbol: String {
        switch self {
        case .overview: "square.grid.2x2"
        case .browse: "folder"
        case .search: "magnifyingglass"
        }
    }
}
