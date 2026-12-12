import SwiftUI

enum AppSection: String, CaseIterable, Identifiable {
    case overview
    case projects
    case activity

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: "Overview"
        case .projects: "Projects"
        case .activity: "Activity"
        }
    }

    var symbol: String {
        switch self {
        case .overview: "square.grid.2x2"
        case .projects: "folder"
        case .activity: "clock.arrow.circlepath"
        }
    }
}
