import Foundation
import Photos
import UIKit
import UniformTypeIdentifiers

@MainActor
final class PhotoLibraryManager: NSObject, ObservableObject {
    static let shared = PhotoLibraryManager()
    nonisolated static let photoLibraryURLScheme = "rawdirect-ph"

    @Published private(set) var authorizationStatus: PHAuthorizationStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    @Published private(set) var photos: [RAWPhotoItem] = []
    @Published private(set) var totalPhotoCount: Int = 0
    @Published private(set) var isLoading: Bool = false
    @Published private(set) var isLoadingMore: Bool = false
    @Published var favoritesOnly: Bool = false
    @Published var newestFirst: Bool = true

    private nonisolated let imageManager = PHCachingImageManager()
    private let mapLock = NSLock()
    private nonisolated(unsafe) var urlToAsset: [URL: PHAsset] = [:]
    private nonisolated(unsafe) var urlToPreferredResource: [URL: PHAssetResource] = [:]

    /// Lazy SQLite cursor over the user's entire iPhone Photo Library (ordered like Recents: newest-added first).
    private var fetchResult: PHFetchResult<PHAsset>?
    private var loadedCount: Int = 0
    private let pageSize: Int = 200
    private var loadTask: Task<Void, Never>?
    private var isRegisteredObserver = false

    private override init() {
        super.init()
        imageManager.allowsCachingHighQualityImages = true
    }

    deinit {
        if isRegisteredObserver {
            PHPhotoLibrary.shared().unregisterChangeObserver(self)
        }
    }

    nonisolated static func isPhotoLibraryURL(_ url: URL) -> Bool {
        url.scheme == photoLibraryURLScheme
    }

    var isAuthorized: Bool {
        authorizationStatus == .authorized || authorizationStatus == .limited
    }

    var hasMorePhotos: Bool {
        loadedCount < totalPhotoCount
    }

    /// Checks current Photo Library permission; requests permission if `.notDetermined`, and loads Recents.
    func requestAccessAndLoadIfNeeded() {
        let current = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        authorizationStatus = current

        switch current {
        case .authorized, .limited:
            registerObserverIfNeeded()
            if photos.isEmpty && !isLoading {
                reloadPhotos()
            }
        case .notDetermined:
            Task {
                let granted = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
                self.authorizationStatus = granted
                if granted == .authorized || granted == .limited {
                    self.registerObserverIfNeeded()
                    self.reloadPhotos()
                }
            }
        case .denied, .restricted:
            break
        @unknown default:
            break
        }
    }

    func toggleFavoritesOnly() {
        favoritesOnly.toggle()
        loadedCount = 0
        totalPhotoCount = 0
        photos = []
        reloadPhotos()
    }

    func toggleSortOrder() {
        newestFirst.toggle()
        loadedCount = 0
        photos = []
        reloadPhotos()
    }

    /// Refreshes the full Photo Library cursor and loads only the initial 200-photo page for instant startup;
    /// further pages load lazily as the user scrolls.
    func reloadPhotos() {
        guard isAuthorized else { return }
        loadTask?.cancel()
        isLoading = photos.isEmpty
        isLoadingMore = false

        let targetInitialCount = max(pageSize, loadedCount)
        let onlyFavs = favoritesOnly
        let descOrder = newestFirst

        loadTask = Task {
            let firstStage = await Task.detached(priority: .userInitiated) {
                let cursor = Self.makeFetchResult(favoritesOnly: onlyFavs, newestFirst: descOrder)
                // When using smartAlbumUserLibrary in newestFirst mode (without explicit sortDescriptors),
                // assets are in ascending date-added order so we read from the end backwards.
                let reverseRead = !onlyFavs && descOrder
                let page = Self.materializeSlice(from: cursor, startOffset: 0, count: targetInitialCount, reverseOrder: reverseRead)
                return (cursor, page)
            }.value

            guard !Task.isCancelled else { return }

            let cursor = firstStage.0
            self.fetchResult = cursor
            self.totalPhotoCount = cursor.count
            self.loadedCount = firstStage.1.items.count
            self.replaceAssetMappings(
                assets: firstStage.1.urlToAsset,
                resources: firstStage.1.urlToResource
            )
            self.photos = firstStage.1.items
            self.isLoading = false
        }
    }

    /// Seamlessly loads the next page of photos as the user scrolls near the bottom of the grid.
    func loadMoreIfNeeded(currentItem: RAWPhotoItem) {
        guard hasMorePhotos, !isLoadingMore, !isLoading else { return }
        guard let idx = photos.lastIndex(where: { $0.url == currentItem.url }),
              idx >= photos.count - 24 else {
            return
        }
        loadNextPage()
    }

    func loadNextPage() {
        guard hasMorePhotos, !isLoadingMore, let cursor = fetchResult else { return }
        let startOffset = loadedCount
        let countToLoad = pageSize
        isLoadingMore = true

        let reverseRead = !favoritesOnly && newestFirst
        Task {
            let page = await Task.detached(priority: .userInitiated) {
                Self.materializeSlice(from: cursor, startOffset: startOffset, count: countToLoad, reverseOrder: reverseRead)
            }.value

            guard self.fetchResult === cursor else { return }
            self.appendAssetMappings(assets: page.urlToAsset, resources: page.urlToResource)
            self.photos.append(contentsOf: page.items)
            self.loadedCount += page.items.count
            self.isLoadingMore = false
        }
    }

    private func registerObserverIfNeeded() {
        guard !isRegisteredObserver else { return }
        isRegisteredObserver = true
        PHPhotoLibrary.shared().register(self)
    }

    private func replaceAssetMappings(assets: [URL: PHAsset], resources: [URL: PHAssetResource]) {
        mapLock.withLock {
            urlToAsset = assets
            urlToPreferredResource = resources
        }
    }

    private func appendAssetMappings(assets: [URL: PHAsset], resources: [URL: PHAssetResource]) {
        mapLock.withLock {
            for (k, v) in assets { urlToAsset[k] = v }
            for (k, v) in resources { urlToPreferredResource[k] = v }
        }
    }

    private nonisolated func asset(for url: URL) -> PHAsset? {
        mapLock.withLock { urlToAsset[url] }
    }

    private nonisolated func preferredResource(for url: URL) -> PHAssetResource? {
        mapLock.withLock { urlToPreferredResource[url] }
    }

    // MARK: - Zero-Copy Thumbnail & Full RAW / Image Streaming

    nonisolated func requestThumbnailImage(for url: URL, maxPixelSize: CGFloat = 400) async -> UIImage? {
        guard !Task.isCancelled else { return nil }
        guard let asset = asset(for: url) else { return nil }

        let targetSize = CGSize(width: maxPixelSize, height: maxPixelSize)
        let options = PHImageRequestOptions()
        options.deliveryMode = .highQualityFormat
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = true
        options.isSynchronous = false

        return await withCheckedContinuation { continuation in
            var didResume = false
            let resumeLock = NSLock()
            imageManager.requestImage(
                for: asset,
                targetSize: targetSize,
                contentMode: .aspectFill,
                options: options
            ) { image, info in
                let isDegraded = (info?[PHImageResultIsDegradedKey] as? Bool) ?? false
                let isCancelled = (info?[PHImageCancelledKey] as? Bool) ?? false
                let hasError = info?[PHImageErrorKey] != nil
                if isDegraded && !isCancelled && !hasError {
                    return
                }
                resumeLock.lock()
                let shouldResume = !didResume
                didResume = true
                resumeLock.unlock()
                if shouldResume {
                    continuation.resume(returning: image)
                }
            }
        }
    }

    /// Streams full-resolution RAW (e.g., Apple ProRAW DNG / imported ARW/RAF) or full-res JPEG/HEIC
    /// directly into RAM from PHAssetResourceManager with zero Sandbox disk copy.
    nonisolated func readFileData(for url: URL) async throws -> Data {
        guard let asset = asset(for: url) else {
            throw RAWProcessingError.failedToReadFile(L("在系統相簿中找不到此照片。"))
        }

        let resource: PHAssetResource? = preferredResource(for: url) ?? Self.pickBestResource(for: asset)
        guard let resource else {
            throw RAWProcessingError.failedToReadFile(L("無法取得系統相簿原檔資源。"))
        }

        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = true

        return try await withCheckedThrowingContinuation { continuation in
            var buffer = Data()
            PHAssetResourceManager.default().requestData(
                for: resource,
                options: options,
                dataReceivedHandler: { chunk in
                    buffer.append(chunk)
                },
                completionHandler: { error in
                    if let error {
                        continuation.resume(throwing: RAWProcessingError.failedToReadFile(error.localizedDescription))
                    } else if buffer.isEmpty {
                        continuation.resume(throwing: RAWProcessingError.failedToReadFile(L("相簿回傳空的檔案資料。")))
                    } else {
                        continuation.resume(returning: buffer)
                    }
                }
            )
        }
    }

    func deletePhotos(_ items: [RAWPhotoItem]) async -> Bool {
        let targets = items.compactMap { asset(for: $0.url) }
        guard !targets.isEmpty else { return false }

        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.deleteAssets(targets as NSFastEnumeration)
            }
            let urls = Set(items.map(\.url))
            for url in urls {
                ThumbnailLoader.shared.removeCachedThumbnail(for: url)
            }
            photos.removeAll { urls.contains($0.url) }
            totalPhotoCount = max(0, totalPhotoCount - urls.count)
            loadedCount = photos.count
            return true
        } catch {
            return false
        }
    }

    // MARK: - Background Asset Enumeration (Recents Order: Newest-Added First)

    private struct PageOutput: @unchecked Sendable {
        let items: [RAWPhotoItem]
        let urlToAsset: [URL: PHAsset]
        let urlToResource: [URL: PHAssetResource]
    }

    /// Fetches either the official Favorites smart album or the full Photo Library in the requested sort order.
    /// Note: PhotoKit's predicate key for favorites is `favorite` (NOT `isFavorite`), and `.smartAlbumFavorites`
    /// is Apple's canonical source that matches the iOS Photos app 1:1.
    private nonisolated static func makeFetchResult(favoritesOnly: Bool, newestFirst: Bool) -> PHFetchResult<PHAsset> {
        let fetchOptions = PHFetchOptions()
        fetchOptions.predicate = NSPredicate(format: "mediaType == %d", PHAssetMediaType.image.rawValue)

        if favoritesOnly {
            fetchOptions.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: !newestFirst)]
            let favAlbums = PHAssetCollection.fetchAssetCollections(
                with: .smartAlbum,
                subtype: .smartAlbumFavorites,
                options: nil
            )
            if let favorites = favAlbums.firstObject {
                return PHAsset.fetchAssets(in: favorites, options: fetchOptions)
            }
            fetchOptions.predicate = NSPredicate(format: "mediaType == %d AND favorite == YES", PHAssetMediaType.image.rawValue)
            return PHAsset.fetchAssets(with: .image, options: fetchOptions)
        }

        if newestFirst {
            // Natural Recents order (date-added ascending in cursor -> reversed during slice read)
            // so newly exported RawDirect JPEGs always appear #1!
            let collections = PHAssetCollection.fetchAssetCollections(
                with: .smartAlbum,
                subtype: .smartAlbumUserLibrary,
                options: nil
            )
            if let recents = collections.firstObject {
                return PHAsset.fetchAssets(in: recents, options: fetchOptions)
            }
        }

        // Oldest-first (or fallback): explicit chronological creationDate sort
        fetchOptions.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: !newestFirst)]
        return PHAsset.fetchAssets(with: .image, options: fetchOptions)
    }

    /// Materializes a page starting at `startOffset` (optionally reading from the END of `fetchResult` for Recents).
    private nonisolated static func materializeSlice(
        from fetchResult: PHFetchResult<PHAsset>,
        startOffset: Int,
        count: Int,
        reverseOrder: Bool
    ) -> PageOutput {
        let total = fetchResult.count
        guard total > 0, startOffset < total, count > 0 else {
            return PageOutput(items: [], urlToAsset: [:], urlToResource: [:])
        }

        let endOffset = min(total, startOffset + count)
        var items: [RAWPhotoItem] = []
        var assetMap: [URL: PHAsset] = [:]
        var resourceMap: [URL: PHAssetResource] = [:]
        items.reserveCapacity(endOffset - startOffset)

        for offset in startOffset..<endOffset {
            if Task.isCancelled { break }
            let assetIndex = reverseOrder ? (total - 1 - offset) : offset
            let asset = fetchResult.object(at: assetIndex)

            let bestResource = pickBestResource(for: asset)
            let originalName = bestResource?.originalFilename ?? "IMG.HEIC"
            let ext = (originalName as NSString).pathExtension.lowercased()
            let uti = bestResource?.uniformTypeIdentifier
            let isRawByUTI = uti.flatMap { UTType($0)?.conforms(to: .rawImage) } ?? false
            let isRaw = isRawByUTI || ExternalStorageManager.supportedRAWExtensions.contains(ext)

            let resolvedExt: String
            if !ext.isEmpty {
                resolvedExt = ext.uppercased()
            } else if isRaw {
                resolvedExt = "DNG"
            } else {
                resolvedExt = "HEIC"
            }

            let encodedID = asset.localIdentifier.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed)
                ?? UUID().uuidString
            let encodedName = originalName.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed)
                ?? "photo.\(resolvedExt.lowercased())"
            guard let virtualURL = URL(string: "\(photoLibraryURLScheme)://asset/\(encodedID)/\(encodedName)") else {
                continue
            }

            let fileSize: Int64 = (bestResource?.value(forKey: "fileSize") as? NSNumber)?.int64Value ?? 0

            let item = RAWPhotoItem(
                url: virtualURL,
                fileName: originalName,
                fileExtension: resolvedExt,
                fileSize: fileSize,
                creationDate: asset.creationDate ?? asset.modificationDate,
                fileKind: isRaw ? .raw : .jpeg
            )

            items.append(item)
            assetMap[virtualURL] = asset
            if let bestResource {
                resourceMap[virtualURL] = bestResource
            }
        }

        return PageOutput(items: items, urlToAsset: assetMap, urlToResource: resourceMap)
    }

    private nonisolated static func pickBestResource(for asset: PHAsset) -> PHAssetResource? {
        let resources = PHAssetResource.assetResources(for: asset)
        if let rawRes = resources.first(where: { res in
            let ext = (res.originalFilename as NSString).pathExtension.lowercased()
            let isRawUTI = UTType(res.uniformTypeIdentifier)?.conforms(to: .rawImage) ?? false
            return isRawUTI || ExternalStorageManager.supportedRAWExtensions.contains(ext)
        }) {
            return rawRes
        }
        return resources.first(where: { $0.type == .fullSizePhoto })
            ?? resources.first(where: { $0.type == .photo })
            ?? resources.first
    }
}

// MARK: - PHPhotoLibraryChangeObserver

extension PhotoLibraryManager: PHPhotoLibraryChangeObserver {
    nonisolated func photoLibraryDidChange(_ changeInstance: PHChange) {
        Task { @MainActor [weak self] in
            self?.reloadPhotos()
        }
    }
}
