import SwiftUI
import MarkdownUI
import OSLog

enum MarkdownOutputStyle {
    case standard
    case unified
}

enum MarkdownOutputPreferences {
    static let zoomKey = "markdownOutputZoom"
    static let minimumZoom = 0.6
    static let maximumZoom = 2.0
    static let zoomStep = 0.1
}

struct MarkdownAnswerView: View {
    let markdown: String
    var style: MarkdownOutputStyle = .unified
    @AppStorage("krokiURL") private var krokiURL = KrokiDiagramRenderer.defaultBaseURL
    @AppStorage(MarkdownOutputPreferences.zoomKey)
    private var zoom = 1.0

    private static let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "Aman",
        category: "Kroki"
    )

    private static func recordRecognition(
        language: String?,
        type: KrokiDiagramType
    ) -> KrokiDiagramType {
        logger.info(
            "Recognized \(language ?? "unknown", privacy: .public) code fence as \(type.rawValue, privacy: .public)"
        )
        return type
    }

    private var markdownTheme: Theme {
        switch style {
        case .standard:
            return Theme.gitHub.text {
                ForegroundColor(.primary)
                FontSize(.rem(CGFloat(16 * zoom)))
            }
        case .unified:
            return unifiedMarkdownTheme
        }
    }

    private var unifiedMarkdownTheme: Theme {
        let normalSize = 10.0 * zoom
        return Theme.gitHub
            .text {
                ForegroundColor(.primary)
                FontSize(.rem(CGFloat(normalSize)))
            }
            .heading1 { styledHeading($0, pointSize: 14 * zoom) }
            .heading2 { styledHeading($0, pointSize: 12 * zoom) }
            .heading3 { styledHeading($0, pointSize: normalSize) }
            .heading4 { styledHeading($0, pointSize: normalSize) }
            .heading5 { styledHeading($0, pointSize: normalSize) }
            .heading6 { styledHeading($0, pointSize: normalSize) }
            .paragraph { configuration in
                configuration.label
                    .fixedSize(horizontal: false, vertical: true)
                    .relativeLineSpacing(.em(0.15))
                    .markdownMargin(top: .zero, bottom: .em(0.8))
            }
            .blockquote { configuration in
                configuration.label
                    .markdownTextStyle {
                        FontSize(.rem(CGFloat(normalSize)))
                        FontStyle(.italic)
                        ForegroundColor(Color.primary.opacity(0.7))
                    }
                    .markdownMargin(top: .zero, bottom: .em(0.8))
            }
    }

    private func styledHeading(
        _ configuration: BlockConfiguration,
        pointSize: Double
    ) -> some View {
        configuration.label
            .markdownMargin(top: .em(1.2), bottom: .em(0.4))
            .markdownTextStyle {
                FontWeight(.semibold)
                FontSize(.rem(CGFloat(pointSize)))
                ForegroundColor(.primary)
            }
    }

    private var fallbackFontSize: Double {
        switch style {
        case .standard: 16 * zoom
        case .unified: 10 * zoom
        }
    }

    var body: some View {
        Group {
            if (try? AttributedString(markdown: markdown)) != nil {
                Markdown(markdown)
                    .markdownTheme(
                        markdownTheme.codeBlock { configuration in
                            if let diagramType = KrokiDiagramType(language: configuration.language) {
                                KrokiDiagramView(
                                    type: Self.recordRecognition(
                                        language: configuration.language,
                                        type: diagramType
                                    ),
                                    source: configuration.content,
                                    baseURL: krokiURL
                                )
                            } else {
                                configuration.label
                            }
                        }
                    )
            } else {
                Text(markdown)
                    .font(.system(size: fallbackFontSize))
            }
        }
        .foregroundStyle(.primary)
    }
}

extension View {
    func markdownOutputSurface() -> some View {
        background(.background, in: RoundedRectangle(cornerRadius: 8))
            .overlay {
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(.quaternary, lineWidth: 1)
            }
    }
}
