import SwiftUI
import MarkdownUI
import OSLog

struct MarkdownAnswerView: View {
    let markdown: String
    @AppStorage("krokiURL") private var krokiURL = KrokiDiagramRenderer.defaultBaseURL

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

    var body: some View {
        Group {
            if (try? AttributedString(markdown: markdown)) != nil {
                Markdown(markdown)
                    .markdownTheme(
                        Theme.gitHub.codeBlock { configuration in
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
            }
        }
        .foregroundStyle(.primary)
    }
}
