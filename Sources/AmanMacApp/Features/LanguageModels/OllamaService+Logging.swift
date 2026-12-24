import Foundation

extension OllamaService {
    func unfencedJSON(_ content: String) -> String {
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("```"),
              trimmed.hasSuffix("```"),
              let firstNewline = trimmed.firstIndex(of: "\n") else {
            return content
        }

        let bodyStart = trimmed.index(after: firstNewline)
        let bodyEnd = trimmed.index(trimmed.endIndex, offsetBy: -3)
        return String(trimmed[bodyStart..<bodyEnd]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func diagnosticFailure(
        _ message: String,
        stage: String,
        model: String,
        response: Data,
        rawResponse: Data? = nil
    ) -> OllamaServiceError {
        do {
            let logURL = try appendLogEntry(
                stage: stage,
                model: model,
                event: "DECODE OR HTTP ERROR",
                details: """
                Error: \(message)
                Response:
                \(loggedText(rawResponse ?? response))
                """
            )
            return .invalidResponse(
                "Could not process the \(stage): \(message). Details were saved to \(logURL.path)."
            )
        } catch {
            return .invalidResponse(
                "Could not process the \(stage): \(message). Could not save the interaction log: \(error.localizedDescription)"
            )
        }
    }

    func logHTTPFailure(
        statusCode: Int,
        details: String,
        stage: String,
        model: String
    ) -> OllamaServiceError {
        do {
            let logURL = try appendLogEntry(
                stage: stage,
                model: model,
                event: "HTTP ERROR",
                details: "HTTP status: \(statusCode)\nResponse details: \(details)"
            )
            return .httpFailure(
                statusCode: statusCode,
                message: "Response details are in \(logURL.path)."
            )
        } catch {
            return .invalidResponse(
                "Ollama returned HTTP \(statusCode), and the interaction log could not be saved: \(error.localizedDescription)"
            )
        }
    }

    func sendLoggedRequest(
        _ request: URLRequest,
        stage: String,
        model: String
    ) async throws -> (Data, URLResponse) {
        guard let url = request.url else {
            throw OllamaServiceError.invalidResponse("The \(stage) request has no URL.")
        }
        let requestBody = request.httpBody.map(loggedText) ?? "(empty request body)"
        _ = try appendLogEntry(
            stage: stage,
            model: model,
            event: "REQUEST",
            details: "\(request.httpMethod ?? "GET") \(url.absoluteString)\nRequest body:\n\(requestBody)"
        )

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            _ = try appendLogEntry(
                stage: stage,
                model: model,
                event: "TRANSPORT ERROR",
                details: error.localizedDescription
            )
            throw error
        }

        _ = try appendLogEntry(
            stage: stage,
            model: model,
            event: "RESPONSE",
            details: """
            HTTP status: \((response as? HTTPURLResponse)?.statusCode ?? -1)
            Response body:
            \(loggedText(data))
            """
        )
        return (data, response)
    }

    func appendLogEntry(
        stage: String,
        model: String,
        event: String,
        details: String
    ) throws -> URL {
        let fileManager = FileManager.default
        let supportURL = try fileManager.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let directoryURL = supportURL.appendingPathComponent("Aman", isDirectory: true)
        try fileManager.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        let logURL = directoryURL.appendingPathComponent("ollama-response.log")
        let backupURL = directoryURL.appendingPathComponent("ollama-response.log.1")
        let maxLogBytes = 10 * 1_024 * 1_024
        let timestamp = ISO8601DateFormatter().string(from: Date())
        let entry = """
        ===== Ollama Interaction =====
        Timestamp: \(timestamp)
        Model: \(model)
        Stage: \(stage)
        Event: \(event)
        \(details)

        """

        let data = Data(entry.utf8)
        if fileManager.fileExists(atPath: logURL.path) {
            let attributes = try fileManager.attributesOfItem(atPath: logURL.path)
            if let size = attributes[.size] as? NSNumber, size.intValue + data.count > maxLogBytes {
                if fileManager.fileExists(atPath: backupURL.path) {
                    try fileManager.removeItem(at: backupURL)
                }
                try fileManager.moveItem(at: logURL, to: backupURL)
            }
        }
        if !fileManager.fileExists(atPath: logURL.path) {
            guard fileManager.createFile(atPath: logURL.path, contents: nil) else {
                throw CocoaError(.fileWriteUnknown)
            }
        }
        let handle = try FileHandle(forWritingTo: logURL)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: data)
        return logURL
    }

    func loggedText(_ data: Data) -> String {
        let maxBytes = 256 * 1_024
        let text = String(decoding: data.prefix(maxBytes), as: UTF8.self)
        return data.count > maxBytes
            ? "\(text)\n[truncated; original size: \(data.count) bytes]"
            : text
    }

    func compact(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}
