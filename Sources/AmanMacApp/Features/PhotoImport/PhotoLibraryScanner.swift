import Photos

enum PhotoLibraryScanner {
    static func topLevelFolders() -> [PhotoFolderSummary] {
        let collections = PHCollectionList.fetchTopLevelUserCollections(with: nil)
        var folders: [PhotoFolderSummary] = []

        collections.enumerateObjects { collection, _, _ in
            guard let folder = collection as? PHCollectionList,
                  folder.collectionListType == .folder else {
                return
            }

            folders.append(
                PhotoFolderSummary(
                    id: folder.localIdentifier,
                    name: folder.localizedTitle ?? "Untitled Folder",
                    photoCount: photoCount(in: folder)
                )
            )
        }

        return folders.sorted {
            $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }

    private static func photoCount(in folder: PHCollectionList) -> Int {
        let collections = PHCollectionList.fetchCollections(in: folder, options: nil)
        var count = 0
        let imageOptions = PHFetchOptions()
        imageOptions.predicate = NSPredicate(
            format: "mediaType == %d",
            PHAssetMediaType.image.rawValue
        )

        collections.enumerateObjects { collection, _, _ in
            if let album = collection as? PHAssetCollection {
                count += PHAsset.fetchAssets(in: album, options: imageOptions).count
            } else if let nestedFolder = collection as? PHCollectionList,
                      nestedFolder.collectionListType == .folder {
                count += photoCount(in: nestedFolder)
            }
        }

        return count
    }
}
