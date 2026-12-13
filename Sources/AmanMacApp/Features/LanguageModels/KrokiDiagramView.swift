import AppKit
import OSLog
import SwiftUI

enum KrokiDiagramType: String, CaseIterable {
    case blockdiag
    case bpmn
    case bytefield
    case c4plantuml
    case d2
    case dbml
    case diagramsnet
    case ditaa
    case erd
    case excalidraw
    case graphviz
    case mermaid
    case nomnoml
    case nwdiag
    case packetdiag
    case pikchr
    case plantuml
    case rackdiag
    case seqdiag
    case structurizr
    case svgbob
    case symbolator
    case tikz
    case umlet
    case vega
    case vegalite
    case wavedrom
    case wireviz

    init?(language: String?) {
        guard let language = language?
            .split(whereSeparator: \.isWhitespace)
            .first
            .map(String.init)?
            .lowercased() else {
            return nil
        }

        switch language {
        case "dot":
            self = .graphviz
        case "puml", "uml":
            self = .plantuml
        case "vega-lite":
            self = .vegalite
        default:
            guard let type = Self(rawValue: language) else { return nil }
            self = type
        }
    }
}

enum KrokiDiagramRenderer {
    static let defaultBaseURL = "https://kroki.io/"

    private static let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "Aman",
        category: "Kroki"
    )
    private static let maximumSourceBytes = 512 * 1_024
    private static let maximumImageBytes = 10 * 1_024 * 1_024

    static func endpointURL(baseURL: String, type: KrokiDiagramType) throws -> URL {
        guard var components = URLComponents(string: baseURL.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = components.scheme?.lowercased(),
              ["http", "https"].contains(scheme),
              components.host != nil,
              components.user == nil,
              components.password == nil,
              components.query == nil,
              components.fragment == nil else {
            throw KrokiDiagramRenderingError.invalidBaseURL
        }

        let basePath = components.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        components.path = "/\(basePath.isEmpty ? "" : "\(basePath)/")\(type.rawValue)/png"
        guard let endpoint = components.url else {
            throw KrokiDiagramRenderingError.invalidBaseURL
        }
        return endpoint
    }

    static func render(source: String, type: KrokiDiagramType, baseURL: String) async throws -> Data {
        let sourceData = Data(source.utf8)
        guard sourceData.count <= maximumSourceBytes else {
            throw KrokiDiagramRenderingError.sourceTooLarge
        }

        let endpoint = try endpointURL(baseURL: baseURL, type: type)
        logger.info("Rendering \(type.rawValue, privacy: .public) diagram via \(endpoint.host ?? "unknown", privacy: .public)")

        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue("text/plain; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.setValue("image/png", forHTTPHeaderField: "Accept")
        request.httpBody = sourceData

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let response = response as? HTTPURLResponse else {
                throw KrokiDiagramRenderingError.invalidResponse
            }
            guard (200..<300).contains(response.statusCode) else {
                let details = String(data: data.prefix(500), encoding: .utf8) ?? ""
                throw KrokiDiagramRenderingError.httpFailure(response.statusCode, details)
            }
            guard data.count <= maximumImageBytes else {
                throw KrokiDiagramRenderingError.imageTooLarge
            }
            logger.info("Rendered \(type.rawValue, privacy: .public) diagram: \(data.count) image bytes")
            return data
        } catch {
            logger.error("Kroki request failed for \(type.rawValue, privacy: .public): \(error.localizedDescription, privacy: .public)")
            throw error
        }
    }
}

private enum KrokiDiagramRenderingError: LocalizedError {
    case invalidBaseURL
    case sourceTooLarge
    case imageTooLarge
    case invalidResponse
    case httpFailure(Int, String)

    var errorDescription: String? {
        switch self {
        case .invalidBaseURL:
            "Enter a valid HTTP or HTTPS Kroki URL without query parameters."
        case .sourceTooLarge:
            "The diagram source exceeds the 512 KB rendering limit."
        case .imageTooLarge:
            "The rendered image exceeds the 10 MB limit."
        case .invalidResponse:
            "The Kroki service returned an invalid response."
        case let .httpFailure(statusCode, details):
            details.isEmpty
                ? "The Kroki service returned HTTP \(statusCode)."
                : "The Kroki service returned HTTP \(statusCode): \(details)"
        }
    }
}

struct KrokiDiagramView: View {
    let type: KrokiDiagramType
    let source: String
    let baseURL: String

    @State private var image: NSImage?
    @State private var errorMessage: String?

    private var requestID: String {
        "\(baseURL)\u{0}\(type.rawValue)\u{0}\(source)"
    }

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity)
                    .padding(8)
            } else if let errorMessage {
                VStack(alignment: .leading, spacing: 8) {
                    Label("Could not render \(type.rawValue) diagram", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.red)
                    Text(errorMessage)
                        .font(.callout)
                        .textSelection(.enabled)
                    Text(source)
                        .font(.system(.body, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                        .background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
                }
                .padding(12)
            } else {
                ProgressView("Rendering \(type.rawValue) diagram…")
                    .frame(maxWidth: .infinity)
                    .padding(16)
            }
        }
        .frame(maxWidth: .infinity)
        .task(id: requestID) {
            image = nil
            errorMessage = nil
            do {
                let data = try await KrokiDiagramRenderer.render(
                    source: source,
                    type: type,
                    baseURL: baseURL
                )
                guard !Task.isCancelled else { return }
                guard let renderedImage = NSImage(data: data) else {
                    throw KrokiDiagramRenderingError.invalidResponse
                }
                image = renderedImage
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                errorMessage = error.localizedDescription
            }
        }
    }
}
