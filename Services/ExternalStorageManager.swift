import Darwin
import Foundation
import UniformTypeIdentifiers

@MainActor
final class ExternalStorageManager: ObservableObject {
    @Published private(set) var selectedFolderURL: URL?
    @Published private(set) var photos: [RAWPhotoItem] = []
    @Published private(set) var isScanning: Bool = false
    @Published private(set) var isCardConnected: Bool = false
    @Published private(set) var connectedCardName: String?
    @Published var errorMessage: String?

    private nonisolated(unsafe) var scopedURLs: [URL] = []
    private var scanTask: Task<Void, Never>?
    private var isCheckingConnection: Bool = false
    private static let bookmarkDefaultsKey = "RawDirect.SmartCardBookmark"
    private static let cardNameDefaultsKey = "RawDirect.SmartCardName"
    private static let mountPointDefaultsKey = "RawDirect.SmartCardMountPoint"

    nonisolated static let supportedRAWExtensions: Set<String> = [
        "arw", "dng", "cr3", "cr2", "nef", "nrw",
        "raf", "orf", "rw2", "pef", "srw", "raw"
    ]

    nonisolated static let supportedJPEGExtensions: Set<String> = [
        "jpg", "jpeg", "heic", "heif"
    ]

    init() {
        Task { [weak self] in
            await self?.refreshCardConnectionStatusAsync()
        }
    }

    deinit {
        for url in scopedURLs {
            url.stopAccessingSecurityScopedResource()
        }
    }

    /// Triggers a live, non-blocking check of whether the saved SD card / external folder is currently mounted.
    func refreshCardConnectionStatus() {
        Task { [weak self] in
            await self?.refreshCardConnectionStatusAsync()
        }
    }

    /// Performs real filesystem & mount-point verification off the main thread so unplugging/replugging
    /// a USB-C SD card updates the status LED accurately without hitching the UI.
    func refreshCardConnectionStatusAsync() async {
        guard !isCheckingConnection else { return }
        guard let bookmarkData = UserDefaults.standard.data(forKey: Self.bookmarkDefaultsKey) else {
            isCardConnected = false
            connectedCardName = nil
            return
        }

        let savedName = UserDefaults.standard.string(forKey: Self.cardNameDefaultsKey)
        let savedMountPoint = UserDefaults.standard.string(forKey: Self.mountPointDefaultsKey)

        isCheckingConnection = true
        defer { isCheckingConnection = false }

        let probe = await Task.detached(priority: .utility) {
            Self.probeBookmarkConnection(
                bookmarkData: bookmarkData,
                expectedMountPoint: savedMountPoint
            )
        }.value

        if probe.shouldPurgeBookmark {
            clearSavedBookmark()
            isCardConnected = false
            connectedCardName = nil
            return
        }

        if let refreshedData = probe.refreshedBookmarkData {
            UserDefaults.standard.set(refreshedData, forKey: Self.bookmarkDefaultsKey)
        }
        if let detectedMount = probe.mountPoint, savedMountPoint == nil {
            UserDefaults.standard.set(detectedMount, forKey: Self.mountPointDefaultsKey)
        }

        if probe.isReachable {
            let displayName = savedName ?? probe.fallbackName ?? L("記憶卡")
            if !isCardConnected { isCardConnected = true }
            if connectedCardName != displayName { connectedCardName = displayName }
        } else {
            if isCardConnected { isCardConnected = false }
            if connectedCardName != nil { connectedCardName = nil }
        }
    }

    /// Smart single-button entry: verifies live mount status and opens the connected SD card directly if detected;
    /// returns false if disconnected so the caller can launch the folder picker instead.
    func openConnectedCardIfAvailable() async -> Bool {
        guard let bookmarkData = UserDefaults.standard.data(forKey: Self.bookmarkDefaultsKey) else {
            isCardConnected = false
            connectedCardName = nil
            return false
        }

        let savedMountPoint = UserDefaults.standard.string(forKey: Self.mountPointDefaultsKey)
        let probe = await Task.detached(priority: .userInitiated) {
            Self.probeBookmarkConnection(
                bookmarkData: bookmarkData,
                expectedMountPoint: savedMountPoint
            )
        }.value

        if probe.shouldPurgeBookmark {
            clearSavedBookmark()
            isCardConnected = false
            connectedCardName = nil
            return false
        }

        guard probe.isReachable, let resolvedURL = probe.resolvedURL else {
            isCardConnected = false
            connectedCardName = nil
            return false
        }

        if let refreshedData = probe.refreshedBookmarkData {
            UserDefaults.standard.set(refreshedData, forKey: Self.bookmarkDefaultsKey)
        }

        selectFolder(resolvedURL)
        return true
    }

    private func clearSavedBookmark() {
        UserDefaults.standard.removeObject(forKey: Self.bookmarkDefaultsKey)
        UserDefaults.standard.removeObject(forKey: Self.cardNameDefaultsKey)
        UserDefaults.standard.removeObject(forKey: Self.mountPointDefaultsKey)
    }

    private func saveFolderBookmarkIfExternal(_ url: URL) {
        let mountPoint = Self.mountPoint(for: url.path)
        guard Self.isExternalRemovablePath(url.path, mountPoint: mountPoint) else {
            return
        }
        if let data = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) {
            UserDefaults.standard.set(data, forKey: Self.bookmarkDefaultsKey)
            let name = url.lastPathComponent.isEmpty ? L("記憶卡") : url.lastPathComponent
            UserDefaults.standard.set(name, forKey: Self.cardNameDefaultsKey)
            if let mountPoint {
                UserDefaults.standard.set(mountPoint, forKey: Self.mountPointDefaultsKey)
            }
            isCardConnected = true
            connectedCardName = name
        }
    }

    private struct BookmarkProbeResult: Sendable {
        let isReachable: Bool
        let shouldPurgeBookmark: Bool
        let resolvedURL: URL?
        let fallbackName: String?
        let mountPoint: String?
        let refreshedBookmarkData: Data?

        static let unreachable = BookmarkProbeResult(
            isReachable: false,
            shouldPurgeBookmark: false,
            resolvedURL: nil,
            fallbackName: nil,
            mountPoint: nil,
            refreshedBookmarkData: nil
        )

        static let purge = BookmarkProbeResult(
            isReachable: false,
            shouldPurgeBookmark: true,
            resolvedURL: nil,
            fallbackName: nil,
            mountPoint: nil,
            refreshedBookmarkData: nil
        )
    }

    /// Returns true ONLY for genuinely external USB-C / SD card volumes (never iPhone internal "File Provider Storage").
    private nonisolated static func isExternalRemovablePath(_ path: String, mountPoint: String?) -> Bool {
        if path.contains("File Provider Storage") || path.contains("/Containers/Shared/AppGroup/") {
            return false
        }
        let internalRoots: Set<String> = ["/", "/private/var", "/private/var/mobile", "/System"]
        if let mountPoint, !mountPoint.isEmpty, internalRoots.contains(mountPoint) {
            return false
        }
        if path.contains("/LiveFiles/") {
            return true
        }
        if let mountPoint, !mountPoint.isEmpty, !internalRoots.contains(mountPoint) {
            return true
        }
        return false
    }

    /// Live-probes a saved security-scoped bookmark off the main actor:
    /// verifies it is an actual external removable volume (purging any bogus internal File Provider Storage bookmark),
    /// checks security scope, uncached reachability, `statfs` mount point, and POSIX `opendir` + `readdir`.
    private nonisolated static func probeBookmarkConnection(
        bookmarkData: Data,
        expectedMountPoint: String?
    ) -> BookmarkProbeResult {
        var isStale = false
        guard var url = try? URL(
            resolvingBookmarkData: bookmarkData,
            options: [],
            relativeTo: nil,
            bookmarkDataIsStale: &isStale
        ) else {
            return .unreachable
        }

        let path = url.path
        if path.contains("File Provider Storage") || path.contains("/Containers/Shared/AppGroup/") {
            return .purge
        }

        let granted = url.startAccessingSecurityScopedResource()
        defer { if granted { url.stopAccessingSecurityScopedResource() } }

        guard granted else {
            return .unreachable
        }

        // Bypass Foundation URL's cached resource values to query the live filesystem.
        url.removeAllCachedResourceValues()
        guard (try? url.checkResourceIsReachable()) == true else {
            return .unreachable
        }

        // Verify live mount point via statfs; reject internal storage or unmounted stub directories.
        guard let currentMount = mountPoint(for: path) else {
            return .unreachable
        }
        guard isExternalRemovablePath(path, mountPoint: currentMount) else {
            return .purge
        }

        // Confirm directory descriptor actually opens and responds to a live getdirentries syscall.
        guard let dir = opendir(path) else {
            return .unreachable
        }
        defer { closedir(dir) }

        errno = 0
        let firstEntry = readdir(dir)
        if firstEntry == nil && errno != 0 {
            return .unreachable
        }

        let values = try? url.resourceValues(forKeys: [.isDirectoryKey])
        guard values?.isDirectory == true else {
            return .unreachable
        }

        var refreshedData: Data?
        if isStale {
            refreshedData = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
        }

        let fallbackName = url.lastPathComponent.isEmpty ? L("記憶卡") : url.lastPathComponent
        return BookmarkProbeResult(
            isReachable: true,
            shouldPurgeBookmark: false,
            resolvedURL: url,
            fallbackName: fallbackName,
            mountPoint: currentMount,
            refreshedBookmarkData: refreshedData
        )
    }

    private nonisolated static func mountPoint(for path: String) -> String? {
        var fs = statfs()
        guard statfs(path, &fs) == 0 else { return nil }
        return withUnsafePointer(to: &fs.f_mntonname) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { cStr in
                String(cString: cStr)
            }
        }
    }

    func handlePickedURLs(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        releaseCurrentFolder()

        var granted: [URL] = []
        for url in urls {
            if url.startAccessingSecurityScopedResource() {
                granted.append(url)
            }
        }
        scopedURLs = granted
        errorMessage = nil

        if urls.count == 1, let single = urls.first, isDirectory(single) {
            selectedFolderURL = single
            scanTask?.cancel()
            scanTask = Task {
                await scanFolder(single)
            }
        } else {
            selectedFolderURL = urls.first?.deletingLastPathComponent()
            scanTask?.cancel()
            scanTask = Task {
                await loadPickedFiles(urls)
            }
        }
    }

    func selectFolder(_ url: URL) {
        handlePickedURLs([url])
    }

    private func isDirectory(_ url: URL) -> Bool {
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) {
            return isDir.boolValue
        }
        return (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
    }

    private func loadPickedFiles(_ urls: [URL]) async {
        isScanning = true
        defer { isScanning = false }

        let rawExts = Self.supportedRAWExtensions
        let jpegExts = Self.supportedJPEGExtensions

        let items: [RAWPhotoItem] = await Task.detached(priority: .userInitiated) {
            let keys: Set<URLResourceKey> = [.fileSizeKey, .creationDateKey, .contentModificationDateKey, .isDirectoryKey]
            var results: [RAWPhotoItem] = []

            for url in urls {
                let ext = url.pathExtension.lowercased()
                let kind: PhotoFileKind
                if rawExts.contains(ext) {
                    kind = .raw
                } else if jpegExts.contains(ext) {
                    kind = .jpeg
                } else {
                    continue
                }
                let values = try? url.resourceValues(forKeys: keys)
                guard values?.isDirectory != true else { continue }

                results.append(RAWPhotoItem(
                    url: url,
                    fileName: url.lastPathComponent,
                    fileExtension: ext.uppercased(),
                    fileSize: Int64(values?.fileSize ?? 0),
                    creationDate: values?.creationDate ?? values?.contentModificationDate,
                    fileKind: kind
                ))
            }
            return results
        }.value

        photos = items
        if items.isEmpty {
            errorMessage = L("所選檔案中未包含支援的照片（RAW 或 JPEG）。")
        }
    }

    func releaseCurrentFolder() {
        scanTask?.cancel()
        scanTask = nil
        isScanning = false
        for url in scopedURLs {
            url.stopAccessingSecurityScopedResource()
        }
        scopedURLs = []
        selectedFolderURL = nil
        photos = []
        ThumbnailLoader.shared.clearCache()
    }

    func deletePhotos(_ items: [RAWPhotoItem]) async -> (deletedURLs: Set<URL>, failedCount: Int, errorMessage: String?) {
        guard !items.isEmpty else { return ([], 0, nil) }

        let targetURLs = items.map(\.url)
        let result: (deleted: Set<URL>, failed: Int, lastError: String?) = await Task.detached(priority: .userInitiated) {
            var deleted = Set<URL>()
            var failed = 0
            var lastError: String?

            for url in targetURLs {
                do {
                    try Self.removeFileDirectlyOrCoordinated(at: url)
                    deleted.insert(url)
                } catch {
                    failed += 1
                    lastError = error.localizedDescription
                }
            }
            return (deleted, failed, lastError)
        }.value

        if !result.deleted.isEmpty {
            for url in result.deleted {
                ThumbnailLoader.shared.removeCachedThumbnail(for: url)
            }
            photos.removeAll { result.deleted.contains($0.url) }
        }

        var message: String?
        if result.failed > 0 {
            let reason = result.lastError ?? L("權限不足或記憶卡已鎖定防寫")
            message = LF("有 %d 個檔案無法刪除（請確認 SD 卡防寫開關未鎖定）：%@", result.failed, reason)
            errorMessage = message
        }

        return (result.deleted, result.failed, message)
    }

    private nonisolated static func removeFileDirectlyOrCoordinated(at url: URL) throws {
        let fm = FileManager.default
        do {
            try fm.removeItem(at: url)
            return
        } catch {
            var coordError: NSError?
            var removeError: Error?
            let coordinator = NSFileCoordinator()
            coordinator.coordinate(writingItemAt: url, options: .forDeleting, error: &coordError) { accessibleURL in
                do {
                    try fm.removeItem(at: accessibleURL)
                } catch {
                    removeError = error
                }
            }
            if let coordError { throw coordError }
            if let removeError { throw removeError }
        }
    }

    private func scanFolder(_ folderURL: URL) async {
        isScanning = true
        defer { isScanning = false }

        let rawExts = Self.supportedRAWExtensions
        let jpegExts = Self.supportedJPEGExtensions

        let scannedItems: [RAWPhotoItem] = await Task.detached(priority: .userInitiated) { [weak self] in
            var results: [RAWPhotoItem] = []
            var pendingBatch: [RAWPhotoItem] = []
            let resourceKeys: Set<URLResourceKey> = [
                .isDirectoryKey,
                .fileSizeKey,
                .creationDateKey,
                .contentModificationDateKey
            ]

            let flushBatch: ([RAWPhotoItem]) -> Void = { batch in
                guard !batch.isEmpty else { return }
                Task { @MainActor [weak self] in
                    guard let self, self.selectedFolderURL == folderURL else { return }
                    self.photos.append(contentsOf: batch)
                }
            }

            let scanBlock: (URL) -> Void = { accessibleFolder in
                let fileManager = FileManager.default
                guard let enumerator = fileManager.enumerator(
                    at: accessibleFolder,
                    includingPropertiesForKeys: Array(resourceKeys),
                    options: [.skipsHiddenFiles, .skipsPackageDescendants]
                ) else {
                    return
                }

                for case let fileURL as URL in enumerator {
                    if Task.isCancelled { return }
                    let ext = fileURL.pathExtension.lowercased()
                    let kind: PhotoFileKind
                    if rawExts.contains(ext) {
                        kind = .raw
                    } else if jpegExts.contains(ext) {
                        kind = .jpeg
                    } else {
                        continue
                    }

                    let values = try? fileURL.resourceValues(forKeys: resourceKeys)
                    guard values?.isDirectory != true else { continue }

                    let item = RAWPhotoItem(
                        url: fileURL,
                        fileName: fileURL.lastPathComponent,
                        fileExtension: ext.uppercased(),
                        fileSize: Int64(values?.fileSize ?? 0),
                        creationDate: values?.creationDate ?? values?.contentModificationDate,
                        fileKind: kind
                    )
                    results.append(item)
                    pendingBatch.append(item)

                    if pendingBatch.count >= 24 {
                        flushBatch(pendingBatch)
                        pendingBatch.removeAll(keepingCapacity: true)
                    }
                }
            }

            // Try direct enumeration first, fallback to NSFileCoordinator if needed
            scanBlock(folderURL)
            if results.isEmpty && !Task.isCancelled {
                var coordError: NSError?
                let coordinator = NSFileCoordinator()
                coordinator.coordinate(readingItemAt: folderURL, options: [], error: &coordError) { accessibleFolder in
                    scanBlock(accessibleFolder)
                }
            }

            if !pendingBatch.isEmpty && !Task.isCancelled {
                flushBatch(pendingBatch)
            }

            results.sort { lhs, rhs in
                if let lDate = lhs.creationDate, let rDate = rhs.creationDate, lDate != rDate {
                    return lDate > rDate
                }
                return lhs.fileName.localizedStandardCompare(rhs.fileName) == .orderedAscending
            }

            return results
        }.value

        guard !Task.isCancelled, selectedFolderURL == folderURL else { return }
        photos = scannedItems
        if scannedItems.isEmpty {
            releaseCurrentFolder()
            errorMessage = L("此資料夾內未找到照片檔案（RAW 或 JPEG）。")
        } else {
            saveFolderBookmarkIfExternal(folderURL)
        }
    }
}
