import Darwin
import Foundation

enum ProductMySTExporter {
    private enum ExportError: LocalizedError {
        case invalidEmbeddedImage

        var errorDescription: String? {
            "A pasted image contains invalid PNG data."
        }
    }

    static func export(
        product: Product,
        markdown: String? = nil,
        includeBibTeX: Bool = false,
        authorName: String = "",
        to parentDirectoryURL: URL
    ) throws -> URL {
        let projectDirectoryURL = try createProjectDirectory(for: product, in: parentDirectoryURL)
        do {
            let references = includeBibTeX ? ProductArchiveBibliography.references(for: product) : []
            let configuration = configurationYAML(
                for: product,
                includesBibliography: !references.isEmpty,
                authorName: authorName
            )
            let source = try markdownSource(
                title: product.name,
                markdown: markdown ?? product.consolidatedMarkdown(
                    citationLocality: .block,
                    citationDetailLevel: .albumTitle,
                    useBibTeXCitations: includeBibTeX
                ),
                projectDirectoryURL: projectDirectoryURL
            )
            if !references.isEmpty {
                try Data(bibTeX(references).utf8).write(
                    to: projectDirectoryURL.appendingPathComponent("references.bib"),
                    options: .atomic
                )
            }
            try Data(configuration.utf8).write(
                to: projectDirectoryURL.appendingPathComponent("myst.yml"),
                options: .atomic
            )
            try Data(source.utf8).write(
                to: projectDirectoryURL.appendingPathComponent("index.md"),
                options: .atomic
            )
            return projectDirectoryURL
        } catch {
            try? FileManager.default.removeItem(at: projectDirectoryURL)
            throw error
        }
    }

    static func projectFolderName(for productName: String) -> String {
        let foldedName = productName
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .lowercased()
        var slug = ""
        var previousWasSeparator = true
        for scalar in foldedName.unicodeScalars {
            if CharacterSet.alphanumerics.contains(scalar) {
                slug.unicodeScalars.append(scalar)
                previousWasSeparator = false
            } else if !previousWasSeparator {
                slug.append("-")
                previousWasSeparator = true
            }
        }
        while slug.last == "-" {
            slug.removeLast()
        }
        return slug.isEmpty ? "product" : slug
    }

    private static func configurationYAML(
        for product: Product,
        includesBibliography: Bool,
        authorName: String
    ) -> String {
        var metadata = ""
        let trimmedAuthorName = authorName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedAuthorName.isEmpty {
            metadata += "  authors:\n    - name: \(yamlString(trimmedAuthorName))\n"
        }
        if includesBibliography {
            metadata += "  bibliography:\n    - references.bib\n"
        }
        return """
        version: 1

        project:
          id: \(yamlString(product.id.uuidString.lowercased()))
          title: \(yamlString(product.name))
        \(metadata)
          toc:
            - file: index.md
          exports:
            - format: pdf
              article: index.md
              output: exports/\(projectFolderName(for: product.name)).pdf
            - format: docx
              article: index.md
              output: exports/\(projectFolderName(for: product.name)).docx

        site:
          template: book-theme
        """
    }

    private static func bibTeX(_ references: [ProductArchiveBibliography.Reference]) -> String {
        references.map { reference in
            """
            @misc{\(reference.key),
              title = {\(bibTeXValue(reference.albumTitle))},
              howpublished = {Aman photo archive},
              note = {Author unknown. Archive folder: \(bibTeXValue(reference.location))}
            }
            """
        }
        .joined(separator: "\n\n") + "\n"
    }

    private static func bibTeXValue(_ value: String) -> String {
        value
            .split(whereSeparator: \.isWhitespace)
            .map(String.init)
            .joined(separator: " ")
            .unicodeScalars
            .map { scalar in
                switch scalar {
                case "\\": "\\textbackslash{}"
                case "{": "\\{"
                case "}": "\\}"
                case "#": "\\#"
                case "$": "\\$"
                case "%": "\\%"
                case "&": "\\&"
                case "_": "\\_"
                case "~": "\\textasciitilde{}"
                case "^": "\\textasciicircum{}"
                default: String(scalar)
                }
            }
            .joined()
    }

    private static func markdownSource(
        title: String,
        markdown: String,
        projectDirectoryURL: URL
    ) throws -> String {
        let expression = try NSRegularExpression(pattern: #"data:image/png;base64,([A-Za-z0-9+/=]+)"#)
        let originalMarkdown = markdown as NSString
        let matches = expression.matches(
            in: markdown,
            range: NSRange(location: 0, length: originalMarkdown.length)
        )
        let mutableMarkdown = NSMutableString(string: markdown)
        var assetDirectoryURL: URL?

        for (index, match) in matches.enumerated().reversed() {
            let imageBase64 = originalMarkdown.substring(with: match.range(at: 1))
            guard let imageData = Data(base64Encoded: imageBase64) else {
                throw ExportError.invalidEmbeddedImage
            }
            let directoryURL: URL
            if let assetDirectoryURL {
                directoryURL = assetDirectoryURL
            } else {
                let newAssetDirectoryURL = projectDirectoryURL.appendingPathComponent("assets", isDirectory: true)
                try FileManager.default.createDirectory(
                    at: newAssetDirectoryURL,
                    withIntermediateDirectories: false
                )
                assetDirectoryURL = newAssetDirectoryURL
                directoryURL = newAssetDirectoryURL
            }
            let imageName = "image-\(index + 1).png"
            try imageData.write(
                to: directoryURL.appendingPathComponent(imageName),
                options: .atomic
            )
            mutableMarkdown.replaceCharacters(in: match.range, with: "assets/\(imageName)")
        }

        let content = mutableMarkdown.length == 0 ? "" : "\n\n\(mutableMarkdown)\n"
        return "---\ntitle: \(yamlString(title))\n---\(content)"
    }

    private static func yamlString(_ value: String) -> String {
        var escaped = "\""
        for scalar in value.unicodeScalars {
            switch scalar.value {
            case 0x00: escaped += "\\0"
            case 0x07: escaped += "\\a"
            case 0x08: escaped += "\\b"
            case 0x09: escaped += "\\t"
            case 0x0A: escaped += "\\n"
            case 0x0B: escaped += "\\v"
            case 0x0C: escaped += "\\f"
            case 0x0D: escaped += "\\r"
            case 0x1B: escaped += "\\e"
            case 0x22: escaped += "\\\""
            case 0x5C: escaped += "\\\\"
            case 0x85: escaped += "\\N"
            case 0xA0: escaped += "\\_"
            case 0x2028: escaped += "\\L"
            case 0x2029: escaped += "\\P"
            case 0x01...0x06, 0x0E...0x1F, 0x7F...0x84, 0x86...0x9F:
                escaped += String(format: "\\x%02X", scalar.value)
            default:
                escaped.unicodeScalars.append(scalar)
            }
        }
        return escaped + "\""
    }

    private static func createProjectDirectory(for product: Product, in parentURL: URL) throws -> URL {
        let baseName = projectFolderName(for: product.name)
        var suffix = 1
        while true {
            let folderName = suffix == 1 ? baseName : "\(baseName)-\(suffix)"
            let directoryURL = parentURL.appendingPathComponent(folderName, isDirectory: true)
            let result = directoryURL.path.withCString { Darwin.mkdir($0, mode_t(0o755)) }
            if result == 0 {
                return directoryURL
            }
            let errorCode = errno
            if errorCode == EEXIST {
                suffix += 1
                continue
            }
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errorCode))
        }
    }
}
