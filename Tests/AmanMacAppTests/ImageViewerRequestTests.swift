import XCTest
@testable import AmanMacApp

final class ImageViewerRequestTests: XCTestCase {
    func testLegacyRequestDefaultsToClosedResearchNotePane() throws {
        let researchID = UUID()
        let data = try JSONSerialization.data(withJSONObject: [
            "pageID": "photo-1",
            "researchID": researchID.uuidString
        ])

        let request = try JSONDecoder().decode(ImageViewerRequest.self, from: data)

        XCTAssertEqual(request.pageID, "photo-1")
        XCTAssertEqual(request.researchID, researchID)
        XCTAssertFalse(request.opensResearchNote)
    }

    func testRequestPersistsResearchNotePaneState() throws {
        let request = ImageViewerRequest(
            pageID: "photo-1",
            researchID: UUID(),
            opensResearchNote: true
        )

        let decoded = try JSONDecoder().decode(
            ImageViewerRequest.self,
            from: JSONEncoder().encode(request)
        )

        XCTAssertEqual(decoded, request)
    }
}
