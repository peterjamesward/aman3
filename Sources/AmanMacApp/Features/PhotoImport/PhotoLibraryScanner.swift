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

    static func photoCount(in folder: PHCollectionList) -> Int {
        collections(in: folder).reduce(into: 0) { count, collection in
            if let album = collection as? PHAssetCollection {
                count += PHAsset.fetchAssets(in: album, options: imageOptions()).count
            } else if let nestedFolder = collection as? PHCollectionList,
                      nestedFolder.collectionListType == .folder {
                count += photoCount(in: nestedFolder)
            }
        }
    }

    static func collections(in folder: PHCollectionList) -> [PHCollection] {
        let result = PHCollectionList.fetchCollections(in: folder, options: nil)
        var collections: [PHCollection] = []
        result.enumerateObjects { collection, _, _ in
            collections.append(collection)
        }
        return collections
    }

    static func imageOptions() -> PHFetchOptions {
        let options = PHFetchOptions()
        options.predicate = NSPredicate(
            format: "mediaType == %d",
            PHAssetMediaType.image.rawValue
        )
        return options
    }
}
