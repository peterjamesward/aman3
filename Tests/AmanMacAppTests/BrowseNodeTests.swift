import XCTest
@testable import AmanMacApp

final class BrowseNodeTests: XCTestCase {
    func testFlatteningInnerFoldersKeepsAlbumsUnderTopLevelFolder() {
        let album = BrowseNode(
            id: "album",
            parentID: "inner-folder",
            name: "Album",
            kind: .album,
            photoCount: 2,
            hierarchy: ["Archive", "Outer", "Inner", "Album"],
            children: nil
        )
        let innerFolder = BrowseNode(
            id: "inner-folder",
            parentID: "outer-folder",
            name: "Inner",
            kind: .folder,
            photoCount: 2,
            hierarchy: ["Archive", "Outer", "Inner"],
            children: [album]
        )
        let outerFolder = BrowseNode(
            id: "outer-folder",
            parentID: "archive",
            name: "Outer",
            kind: .folder,
            photoCount: 2,
            hierarchy: ["Archive", "Outer"],
            children: [innerFolder]
        )
        let root = BrowseNode(
            id: "archive",
            parentID: nil,
            name: "Archive",
            kind: .folder,
            photoCount: 2,
            hierarchy: ["Archive"],
            children: [outerFolder]
        )

        let flattened = root.flatteningInnerFolders()

        XCTAssertEqual(flattened.id, "archive")
        XCTAssertEqual(flattened.children?.map(\.id), ["album"])
        XCTAssertEqual(flattened.children?.first?.hierarchy, ["Archive", "Outer", "Inner", "Album"])
    }

    func testAlbumPrefixFilteringIsAnchoredAndCaseInsensitive() {
        let root = BrowseNode(
            id: "archive",
            parentID: nil,
            name: "Archive",
            kind: .folder,
            photoCount: 7,
            hierarchy: ["Archive"],
            children: [
                BrowseNode(
                    id: "matching-album",
                    parentID: "archive",
                    name: "AB-100 Album",
                    kind: .album,
                    photoCount: 3,
                    hierarchy: ["Archive", "AB-100 Album"],
                    children: nil
                ),
                BrowseNode(
                    id: "nonmatching-album",
                    parentID: "archive",
                    name: "Records AB-200",
                    kind: .album,
                    photoCount: 4,
                    hierarchy: ["Archive", "Records AB-200"],
                    children: nil
                )
            ]
        )

        let filtered = root.filteringAlbums(byPrefix: "  ab- ")

        XCTAssertEqual(filtered?.photoCount, 3)
        XCTAssertEqual(filtered?.children?.map(\.id), ["matching-album"])
    }
}
