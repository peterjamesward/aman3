import XCTest
@testable import AmanMacApp

final class AmanStorageUsageTests: XCTestCase {
    func testFileSizeIncludesNestedAndHiddenFiles() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("AmanStorageUsageTests.\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let nestedDirectory = directory.appendingPathComponent("Products", isDirectory: true)
        try FileManager.default.createDirectory(at: nestedDirectory, withIntermediateDirectories: true)
        try Data(repeating: 1, count: 12).write(to: directory.appendingPathComponent("photos.sqlite"))
        try Data(repeating: 2, count: 7).write(to: nestedDirectory.appendingPathComponent("product.json"))
        try Data(repeating: 3, count: 5).write(to: directory.appendingPathComponent(".hidden-log"))

        XCTAssertEqual(try AmanStorageUsage.fileSize(in: directory), 24)
    }

    func testFileSizeForMissingDirectoryIsZero() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("AmanStorageUsageTests.\(UUID().uuidString)", isDirectory: true)

        XCTAssertEqual(try AmanStorageUsage.fileSize(in: directory), 0)
    }
}
