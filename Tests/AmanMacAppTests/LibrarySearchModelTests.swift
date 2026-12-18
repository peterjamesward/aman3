import XCTest
@testable import AmanMacApp

final class LibrarySearchModelTests: XCTestCase {
    func testAlbumPrefixFilteringRestrictsPagesToMatchingAlbums() {
        let results = [
            makeResult(id: "matching", albumName: "AB-100 Album"),
            makeResult(id: "nonmatching", albumName: "Records AB-200")
        ]

        let filtered = LibrarySearchModel.filterResults(results, byAlbumPrefix: "  ab- ")

        XCTAssertEqual(filtered.map(\.id), ["matching"])
        XCTAssertEqual(LibrarySearchModel.filterResults(results, byAlbumPrefix: "").map(\.id), [
            "matching",
            "nonmatching"
        ])
    }

    private func makeResult(id: String, albumName: String) -> OCRSearchResult {
        let document = OCRSearchDocument(
            id: id,
            sourceAssetIdentifier: id,
            imageName: "\(id).jpg",
            hierarchy: ["Archive", albumName],
            hierarchyIdentifiers: ["archive", "\(id)-album"],
            albumPosition: 0,
            archiveFields: .parse(albumName),
            text: "",
            textBlocks: [],
            importedAt: Date()
        )
        return OCRSearchResult(document: document, snippet: "")
    }
}
