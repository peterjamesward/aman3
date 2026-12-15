import Foundation

enum AmanStorageUsage {
    static func applicationSupportDirectoryURL(fileManager: FileManager = .default) throws -> URL {
        try fileManager.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: false
        )
        .appendingPathComponent("Aman", isDirectory: true)
    }

    static func fileSize(in directoryURL: URL, fileManager: FileManager = .default) throws -> Int64 {
        guard fileManager.fileExists(atPath: directoryURL.path) else { return 0 }

        let resourceValues = try directoryURL.resourceValues(
            forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
        )
        guard resourceValues.isSymbolicLink != true else { return 0 }
        if resourceValues.isRegularFile == true {
            return Int64(resourceValues.fileSize ?? 0)
        }

        let children = try fileManager.contentsOfDirectory(
            at: directoryURL,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey],
            options: []
        )
        return try children.reduce(Int64.zero) { total, childURL in
            total + (try fileSize(in: childURL, fileManager: fileManager))
        }
    }
}
