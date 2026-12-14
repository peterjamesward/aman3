import Foundation
import XCTest
@testable import AmanMacApp

final class ProductMySTExporterTests: XCTestCase {
    func testExportsBookThemeConfigurationAndConsolidatedMarkdown() throws {
        let parentDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: parentDirectory) }
        let card = ContentCard(
            id: "opening",
            origin: .browse,
            title: "Opening",
            context: "A short context",
            content: "Product content",
            citations: [],
            imageName: nil,
            imageAssetIdentifier: nil
        )
        let product = Product(
            name: "Field Notes",
            chapters: [
                ProductChapter(
                    title: "Chapter one",
                    sections: [
                        ProductSection(title: "Section one", contentCards: [ProductContentCard(card: card)])
                    ]
                )
            ],
            usesSections: true,
            usesChapters: true
        )

        let projectDirectory = try ProductMySTExporter.export(product: product, to: parentDirectory)
        let configuration = try String(contentsOf: projectDirectory.appendingPathComponent("myst.yml"), encoding: .utf8)
        let source = try String(contentsOf: projectDirectory.appendingPathComponent("index.md"), encoding: .utf8)

        XCTAssertEqual(projectDirectory.lastPathComponent, "field-notes")
        XCTAssertTrue(configuration.contains("template: book-theme"))
        XCTAssertTrue(configuration.contains("- file: index.md"))
        XCTAssertTrue(configuration.contains(
            "  exports:\n    - format: pdf\n      article: index.md\n      output: exports/field-notes.pdf\n"
                + "    - format: docx\n      article: index.md\n      output: exports/field-notes.docx"
        ))
        XCTAssertTrue(source.hasPrefix("---\ntitle: \"Field Notes\"\n---\n\n"))
        XCTAssertTrue(source.contains("# Chapter one\n\n## Section one\n\n### Opening"))
        XCTAssertTrue(source.contains("Product content"))
    }

    func testYAMLAndFrontmatterEscapeProductTitlesAndFolderNamesStaySafe() throws {
        let parentDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: parentDirectory) }
        let product = Product(name: "../A \"quoted\":\nTitle")

        let projectDirectory = try ProductMySTExporter.export(product: product, markdown: "", to: parentDirectory)
        let configuration = try String(contentsOf: projectDirectory.appendingPathComponent("myst.yml"), encoding: .utf8)
        let source = try String(contentsOf: projectDirectory.appendingPathComponent("index.md"), encoding: .utf8)

        XCTAssertEqual(projectDirectory.deletingLastPathComponent().standardizedFileURL, parentDirectory.standardizedFileURL)
        XCTAssertEqual(projectDirectory.lastPathComponent, "a-quoted-title")
        XCTAssertTrue(configuration.contains(#"title: "../A \"quoted\":\nTitle""#))
        XCTAssertEqual(source, "---\ntitle: \"../A \\\"quoted\\\":\\nTitle\"\n---")
    }

    func testExistingProjectFolderIsPreservedAndExportUsesNextAvailableName() throws {
        let parentDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: parentDirectory) }
        let existingDirectory = parentDirectory.appendingPathComponent("journal", isDirectory: true)
        try FileManager.default.createDirectory(at: existingDirectory, withIntermediateDirectories: false)
        let marker = existingDirectory.appendingPathComponent("keep.txt")
        try Data("keep".utf8).write(to: marker)

        let projectDirectory = try ProductMySTExporter.export(product: Product(name: "Journal"), to: parentDirectory)

        XCTAssertEqual(projectDirectory.lastPathComponent, "journal-2")
        XCTAssertEqual(try String(contentsOf: marker, encoding: .utf8), "keep")
        XCTAssertTrue(FileManager.default.fileExists(atPath: projectDirectory.appendingPathComponent("myst.yml").path))
    }

    func testEmbeddedPastedImagesAreExportedAsLocalMySTAssets() throws {
        let parentDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: parentDirectory) }
        let pngData = try XCTUnwrap(
            Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+/kXcAAAAASUVORK5CYII=")
        )
        let markdown = "![Pasted image](data:image/png;base64,\(pngData.base64EncodedString()))"

        let projectDirectory = try ProductMySTExporter.export(
            product: Product(name: "Pictures"),
            markdown: markdown,
            to: parentDirectory
        )

        let source = try String(contentsOf: projectDirectory.appendingPathComponent("index.md"), encoding: .utf8)
        let exportedImage = try Data(contentsOf: projectDirectory.appendingPathComponent("assets/image-1.png"))
        XCTAssertTrue(source.contains("![Pasted image](assets/image-1.png)"))
        XCTAssertEqual(exportedImage, pngData)
    }

    private func makeTemporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ProductMySTExporterTests.\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        return directory
    }
}
