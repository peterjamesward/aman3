import Foundation

extension OllamaService {
    func connection(at baseURL: URL) async throws -> OllamaConnection {
        let url = baseURL.appendingPathComponent("api/tags")
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 2
        let (data, response) = try await sendLoggedRequest(
            request,
            stage: "model discovery",
            model: "(not selected)"
        )
        guard let response = response as? HTTPURLResponse,
              (200..<300).contains(response.statusCode) else {
            let status = (response as? HTTPURLResponse)?.statusCode ?? -1
            throw OllamaServiceError.invalidResponse("HTTP status \(status) from \(baseURL.absoluteString).")
        }
        let availableModels: [OllamaModel]
        do {
            availableModels = try JSONDecoder().decode(TagsResponse.self, from: data).models
                .filter(\.supportsSummarization)
                .sorted {
                    if $0.isCloud != $1.isCloud { return !$0.isCloud }
                    return $0.name.localizedStandardCompare($1.name) == .orderedAscending
                }
        } catch {
            throw diagnosticFailure(
                error.localizedDescription,
                stage: "model discovery response",
                model: "(not selected)",
                response: data
            )
        }
        return OllamaConnection(baseURL: baseURL, models: availableModels)
    }

    func candidateURLs(preferredURL: String) -> [URL] {
        var candidates: [URL] = []
        if !preferredURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           let preferred = normalizedURL(preferredURL) {
            candidates.append(preferred)
        }
        if let configuredHost = ProcessInfo.processInfo.environment["OLLAMA_HOST"],
           let environmentURL = normalizedURL(configuredHost) {
            candidates.append(environmentURL)
        }
        candidates.append(Self.defaultURL)

        var seen = Set<String>()
        return candidates.filter { seen.insert($0.absoluteString).inserted }
    }

    func normalizedURL(_ value: String) -> URL? {
        var value = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }
        if !value.contains("://") {
            value = "http://" + value
        }
        guard var components = URLComponents(string: value),
              let scheme = components.scheme?.lowercased(),
              ["http", "https"].contains(scheme),
              let host = components.host,
              !host.isEmpty else {
            return nil
        }
        if host == "0.0.0.0" {
            components.host = "127.0.0.1"
        }
        components.path = components.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if !components.path.isEmpty {
            components.path = "/" + components.path
        }
        return components.url
    }

    func startLocalServer() throws {
        if serverProcess?.isRunning == true { return }
        guard let executableURL = ollamaExecutableURL() else {
            throw OllamaServiceError.executableNotFound
        }

        let process = Process()
        process.executableURL = executableURL
        process.arguments = ["serve"]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            serverProcess = process
        } catch {
            throw OllamaServiceError.couldNotStart(error.localizedDescription)
        }
    }

    func ollamaExecutableURL() -> URL? {
        let paths = (ProcessInfo.processInfo.environment["PATH"] ?? "")
            .split(separator: ":")
            .map { URL(fileURLWithPath: String($0), isDirectory: true).appendingPathComponent("ollama").path }
            + ["/usr/local/bin/ollama", "/opt/homebrew/bin/ollama"]
        return paths.first(where: { FileManager.default.isExecutableFile(atPath: $0) })
            .map { URL(fileURLWithPath: $0) }
    }
}
