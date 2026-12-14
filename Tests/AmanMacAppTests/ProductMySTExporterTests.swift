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
        XCTAssertFalse(configuration.contains("authors:"))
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

    func testBibTeXOptionCitesDistinctArchiveFoldersAndWritesCompatibleEntries() throws {
        let parentDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: parentDirectory) }
        let first = makeCard(id: "first", title: "First page", album: "Family & Friends")
        let second = makeCard(id: "second", title: "Second page", album: "Family & Friends")
        let otherAlbum = makeCard(id: "third", title: "Third page", album: "Letters_1900")
        let product = Product(name: "Archive notes", contentCards: [
            ProductContentCard(card: first),
            ProductContentCard(card: second),
            ProductContentCard(card: otherAlbum)
        ])

        let projectDirectory = try ProductMySTExporter.export(
            product: product,
            includeBibTeX: true,
            to: parentDirectory
        )
        let configuration = try String(
            contentsOf: projectDirectory.appendingPathComponent("myst.yml"),
            encoding: .utf8
        )
        let source = try String(contentsOf: projectDirectory.appendingPathComponent("index.md"), encoding: .utf8)
        let bibliography = try String(
            contentsOf: projectDirectory.appendingPathComponent("references.bib"),
            encoding: .utf8
        )

        XCTAssertTrue(configuration.contains("bibliography:\n    - references.bib"))
        XCTAssertTrue(source.contains("[@archive-family-friends-"))
        XCTAssertTrue(source.contains("[@archive-letters-1900-"))
        XCTAssertFalse(source.contains("**Citations**"))
        XCTAssertFalse(source.contains("[^citation-"))
        XCTAssertEqual(occurrences(of: "@misc{", in: bibliography), 2)
        XCTAssertTrue(bibliography.contains("title = {Family \\& Friends}"))
        XCTAssertTrue(bibliography.contains("Archive folder: Old papers › Family \\& Friends"))
        XCTAssertTrue(bibliography.contains("Author unknown"))
        XCTAssertFalse(bibliography.contains("author ="))
        XCTAssertFalse(bibliography.contains("year ="))
    }

    func testBibTeXIsOptInAndExistingExportRemainsUnchanged() throws {
        let parentDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: parentDirectory) }
        let product = Product(name: "No BibTeX", contentCards: [
            ProductContentCard(card: makeCard(id: "page", title: "Page", album: "Archive"))
        ])

        let projectDirectory = try ProductMySTExporter.export(product: product, to: parentDirectory)
        let source = try String(contentsOf: projectDirectory.appendingPathComponent("index.md"), encoding: .utf8)

        XCTAssertTrue(source.contains("**Citations**"))
        XCTAssertFalse(FileManager.default.fileExists(
            atPath: projectDirectory.appendingPathComponent("references.bib").path
        ))
    }

    func testConfiguredAuthorIsWrittenToMySTProjectYAML() throws {
        let parentDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: parentDirectory) }

        let projectDirectory = try ProductMySTExporter.export(
            product: Product(name: "Author metadata"),
            authorName: "Ada \"Augusta\" Lovelace",
            to: parentDirectory
        )
        let configuration = try String(
            contentsOf: projectDirectory.appendingPathComponent("myst.yml"),
            encoding: .utf8
        )

        XCTAssertTrue(configuration.contains("authors:\n    - name: \"Ada \\\"Augusta\\\" Lovelace\""))
    }

    private func makeTemporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ProductMySTExporterTests.\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        return directory
    }

    private func makeCard(id: String, title: String, album: String) -> ContentCard {
        ContentCard(
            id: id,
            origin: .browse,
            title: title,
            context: "Archive",
            content: "Content from \(title)",
            citations: [
                ContentCard.Citation(
                    id: "source-\(id)",
                    title: title,
                    location: "Old papers › \(album)",
                    imageName: "image.png",
                    sourceAssetIdentifier: "asset-\(id)",
                    albumTitle: album
                )
            ],
            imageName: nil,
            imageAssetIdentifier: nil
        )
    }

    private func occurrences(of needle: String, in text: String) -> Int {
        text.components(separatedBy: needle).count - 1
    }
}
