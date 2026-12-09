import Foundation
import ImageCaptureCore
import ImageIO
import UIKit

/// Priority-aware USB PTP queue:
/// - Allows up to 3 concurrent lightweight thumbnail requests (skipping cancelled off-screen cells).
/// - Full RAW reads jump to the front and take exclusive USB bandwidth so opening an editor photo is fast.
private actor CameraPTPQueue {
    private let maxConcurrentThumbnails = 2
    private var activeNormalCount = 0
    private var activeHighPriority = false
    private var highPriorityWaiters: [CheckedContinuation<Void, Never>] = []
    private var normalPriorityWaiters: [CheckedContinuation<Void, Never>] = []

    func run<T: Sendable>(highPriority: Bool = false, _ operation: () async throws -> T) async rethrows -> T {
        await acquire(highPriority: highPriority)
        defer { release(highPriority: highPriority) }
        return try await operation()
    }

    private func acquire(highPriority: Bool) async {
        if highPriority {
            if !activeHighPriority && activeNormalCount == 0 {
                activeHighPriority = true
                return
            }
            await withCheckedContinuation { continuation in
                highPriorityWaiters.append(continuation)
            }
        } else {
            if !activeHighPriority && highPriorityWaiters.isEmpty && activeNormalCount < maxConcurrentThumbnails {
                activeNormalCount += 1
                return
            }
            await withCheckedContinuation { continuation in
                normalPriorityWaiters.append(continuation)
            }
        }
    }

    private func release(highPriority: Bool) {
        if highPriority {
            activeHighPriority = false
        } else {
            activeNormalCount = max(0, activeNormalCount - 1)
        }
        dispatchNext()
    }

    private func dispatchNext() {
        if !activeHighPriority && activeNormalCount == 0 && !highPriorityWaiters.isEmpty {
            activeHighPriority = true
            let next = highPriorityWaiters.removeFirst()
            next.resume()
            return
        }
        while !activeHighPriority && highPriorityWaiters.isEmpty
                && activeNormalCount < maxConcurrentThumbnails
                && !normalPriorityWaiters.isEmpty {
            activeNormalCount += 1
            let next = normalPriorityWaiters.removeFirst()
            next.resume()
        }
    }
}

@MainActor
final class CameraConnectionManager: NSObject, ObservableObject {
    static let shared = CameraConnectionManager()
    nonisolated static let cameraURLScheme = "rawdirect-cam"

    @Published private(set) var isCameraConnected: Bool = false
    @Published private(set) var connectedCameraName: String?
    @Published private(set) var isViewingCamera: Bool = false
    @Published private(set) var isScanning: Bool = false
    @Published private(set) var isCatalogLoading: Bool = false
    @Published private(set) var hasOpenedSession: Bool = false
    @Published private(set) var catalogProgress: Int = 0
    @Published private(set) var loadingElapsedSeconds: Int = 0
    @Published private(set) var photos: [RAWPhotoItem] = []
    @Published private(set) var isAuthorizationDenied: Bool = false
    @Published var errorMessage: String?

    private let deviceBrowser = ICDeviceBrowser()
    private var connectedCamera: ICCameraDevice?
    private var hasStartedMonitoring = false
    private var isOpeningSession = false
    private var isResettingSession = false
    private var isCatalogComplete = false
    private var registeredURLs = Set<URL>()
    private var prewarmTask: Task<Void, Never>?
    private var sessionWatchdogTask: Task<Void, Never>?

    private let ptpQueue = CameraPTPQueue()
    private let mapLock = NSLock()
    private nonisolated(unsafe) var urlToCameraFile: [URL: ICCameraFile] = [:]
    private nonisolated(unsafe) var fileIDToURL: [ObjectIdentifier: URL] = [:]
    private var itemCounter: Int = 0

    private override init() {
        super.init()
        Self.cleanupEphemeralTempDirectory()
        deviceBrowser.delegate = self
        if let mask = ICDeviceTypeMask(
            rawValue: ICDeviceTypeMask.camera.rawValue | ICDeviceLocationTypeMask.local.rawValue
        ) {
            deviceBrowser.browsedDeviceTypeMask = mask
        }
    }

    private nonisolated static var ephemeralTempDirectory: URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("RawDirectCameraEphemeral", isDirectory: true)
    }

    private nonisolated static func cleanupEphemeralTempDirectory() {
        try? FileManager.default.removeItem(at: ephemeralTempDirectory)
    }

    nonisolated static func isCameraURL(_ url: URL) -> Bool {
        url.scheme == cameraURLScheme
    }

    /// Starts listening for USB-C PTP cameras (Fujifilm, Sony, Canon, Nikon, Ricoh, etc.).
    /// Important on iOS 17/18: call `deviceBrowser.start()` first to establish the ImageCaptureCore
    /// daemon connection, then request contents authorization if `.notDetermined`, and sync `devices`.
    func startMonitoring() {
        deviceBrowser.delegate = self

        let hadNoDevices = (deviceBrowser.devices?.isEmpty ?? true) && connectedCamera == nil
        if deviceBrowser.isBrowsing && hadNoDevices {
            // Re-kick ICDeviceBrowser when returning to foreground with no camera yet,
            // so already-plugged-in USB-C cameras (or cameras released by iOS Photos) emit didAddDevice!
            deviceBrowser.stop()
        }
        if !deviceBrowser.isBrowsing {
            hasStartedMonitoring = true
            deviceBrowser.start()
        }

        let status = deviceBrowser.contentsAuthorizationStatus
        NSLog("[RawDirect][Camera] startMonitoring status=%@ isBrowsing=%d devices=%d", status.rawValue, deviceBrowser.isBrowsing ? 1 : 0, deviceBrowser.devices?.count ?? 0)
        if status == .authorized {
            isAuthorizationDenied = false
            syncDevicesFromBrowser()
            // Cold-launch safety kick: if camera was already plugged in before app launch and XPC
            // hadn't populated devices yet, re-check after 1.0s.
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(1))
                guard let self, self.connectedCamera == nil else { return }
                self.syncDevicesFromBrowser()
            }
        } else if status == .notDetermined {
            deviceBrowser.requestContentsAuthorization { [weak self] newStatus in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    NSLog("[RawDirect][Camera] requestContentsAuthorization -> %@", newStatus.rawValue)
                    if newStatus == .authorized {
                        self.isAuthorizationDenied = false
                        // Restart browser once authorization flips to .authorized so already-plugged
                        // USB-C cameras emit didAddDevice reliably.
                        if self.deviceBrowser.isBrowsing {
                            self.deviceBrowser.stop()
                        }
                        self.deviceBrowser.start()
                        self.syncDevicesFromBrowser()
                    } else {
                        self.isAuthorizationDenied = true
                    }
                }
            }
        } else {
            isAuthorizationDenied = true
        }
    }

    /// Reconciles `deviceBrowser.devices` in case a camera was already attached before delegate callbacks fired.
    func syncDevicesFromBrowser() {
        let cameras = (deviceBrowser.devices ?? []).compactMap { $0 as? ICCameraDevice }
        if let firstCamera = cameras.first {
            attachCameraIfNeeded(firstCamera)
        } else if connectedCamera != nil {
            handleDeviceRemoved(connectedCamera!)
        }
    }

    private func attachCameraIfNeeded(_ camera: ICCameraDevice) {
        let isNewCamera = connectedCamera !== camera
        if isNewCamera {
            connectedCamera = camera
            camera.delegate = self
            isOpeningSession = false
            isCatalogComplete = false
            registeredURLs.removeAll()
            clearFileMappings()
            photos = []
        }
        let cleanName = camera.name?.trimmingCharacters(in: .whitespacesAndNewlines)
        connectedCameraName = (cleanName?.isEmpty == false) ? cleanName : L("數位相機")
        isCameraConnected = true

        // Do NOT call requestOpenSession() prematurely in the background on Home screen:
        // Fujifilm X-series cameras (e.g. X-M5) frequently stall at 0% if OpenSession is sent
        // before the user opens the camera grid (while iOS ptpcamerad is still finishing USB mount).
        if isNewCamera {
            NSLog("[RawDirect][Camera] attached camera=%@ hasOpenSession=%d", connectedCameraName ?? "unknown", camera.hasOpenSession ? 1 : 0)
            prewarmTask?.cancel()
            prewarmTask = nil
        }
    }

    private func sendOpenSession(to camera: ICCameraDevice) {
        camera.delegate = self
        camera.requestOpenSession()
    }

    private func openSessionIfNeeded(for camera: ICCameraDevice) {
        guard !camera.hasOpenSession, !isOpeningSession else { return }
        isOpeningSession = true
        isCatalogLoading = true
        NSLog("[RawDirect][Camera] requestOpenSession for %@", camera.name ?? "camera")
        sendOpenSession(to: camera)
        startSessionWatchdog(for: camera)
    }

    /// Performs a clean CloseSession -> brief settle -> OpenSession cycle while keeping
    /// `isCatalogLoading = true` (guarded by `isResettingSession` so `didCloseSessionWithError`
    /// never prematurely hides the loading indicator).
    private func resetAndReopenSession(for camera: ICCameraDevice) async {
        NSLog("[RawDirect][Camera] resetting stalled PTP session (hasOpenSession=%d) for %@", camera.hasOpenSession ? 1 : 0, camera.name ?? "camera")
        isResettingSession = true
        isOpeningSession = false
        isCatalogLoading = true
        if camera.hasOpenSession {
            try? await camera.requestCloseSession()
            try? await Task.sleep(for: .milliseconds(600))
        } else {
            try? await Task.sleep(for: .milliseconds(350))
        }
        isResettingSession = false
        guard !Task.isCancelled, connectedCamera === camera, !isCatalogComplete, photos.isEmpty else { return }
        isOpeningSession = true
        isCatalogLoading = true
        hasOpenedSession = false
        sendOpenSession(to: camera)
    }

    private func startSessionWatchdog(for camera: ICCameraDevice) {
        sessionWatchdogTask?.cancel()
        loadingElapsedSeconds = 0
        sessionWatchdogTask = Task { @MainActor [weak self] in
            defer {
                if let self, self.connectedCamera === camera {
                    self.sessionWatchdogTask = nil
                }
            }

            // Never prematurely kill or time out an active USB PTP session while the camera is still
            // connected and building its SD card index (Fujifilm X-series with large cards can take 30-90s).
            // Only retry OpenSession if the USB session itself failed to open (!hasOpenSession).
            var elapsed = 0
            var didRetryUnopenedSession = false

            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, let self, self.connectedCamera === camera else { return }
                if self.isCatalogComplete { return }

                elapsed += 1
                self.loadingElapsedSeconds = elapsed
                self.hasOpenedSession = camera.hasOpenSession
                if camera.contentCatalogPercentCompleted > 0 {
                    self.catalogProgress = Int(camera.contentCatalogPercentCompleted)
                }

                let currentFiles = Self.collectCameraFiles(from: camera)
                if !currentFiles.isEmpty {
                    self.appendCameraItems(currentFiles)
                    self.errorMessage = nil
                }

                if camera.contentCatalogPercentCompleted >= 100 && camera.hasOpenSession {
                    self.catalogProgress = 100
                    self.isCatalogComplete = true
                    self.isCatalogLoading = false
                    self.isScanning = false
                    self.rebuildPhotos(from: camera)
                    return
                }

                // If the USB session itself still hasn't opened after 6s, retry OpenSession once cleanly.
                if elapsed == 6 && !camera.hasOpenSession && !didRetryUnopenedSession {
                    didRetryUnopenedSession = true
                    self.sendOpenSession(to: camera)
                    continue
                }

                // Only time out if USB session NEVER opened after 20s.
                // Once hasOpenSession == true, keep waiting patiently as long as the camera is working!
                if elapsed == 20 && !camera.hasOpenSession && self.photos.isEmpty && self.isViewingCamera {
                    self.isOpeningSession = false
                    self.isScanning = false
                    self.isCatalogLoading = false
                    self.errorMessage = L("無法與相機建立 USB 連線，請確認相機開機未休眠且 USB 模式設為「USB 讀卡機」。")
                    return
                }
            }
        }
    }

    /// Opens the currently connected USB-C camera and enters the grid immediately while photos stream in.
    func openConnectedCamera() {
        guard let camera = connectedCamera else {
            isCameraConnected = false
            connectedCameraName = nil
            errorMessage = L("尚未偵測到已連接的相機，請確認相機已開機並以 USB-C 連接。")
            return
        }

        errorMessage = nil
        isViewingCamera = true
        isScanning = false // Never block the UI with a full-screen spinner; stream directly in the grid!
        catalogProgress = Int(camera.contentCatalogPercentCompleted)

        let existingFiles = Self.collectCameraFiles(from: camera)
        if !existingFiles.isEmpty {
            appendCameraItems(existingFiles)
        }

        if isCatalogComplete || (camera.hasOpenSession && camera.contentCatalogPercentCompleted >= 100) {
            isCatalogComplete = true
            isCatalogLoading = false
            rebuildPhotos(from: camera)
        } else {
            isCatalogLoading = true
            if !camera.hasOpenSession {
                openSessionIfNeeded(for: camera)
            } else if sessionWatchdogTask == nil || sessionWatchdogTask?.isCancelled == true {
                // Session is open (possibly from pre-warm) and watchdog already finished — restart cleanly!
                startSessionWatchdog(for: camera)
            }
        }
    }

    /// Retries opening the PTP session cleanly by forcing a CloseSession -> OpenSession cycle
    /// so stalled Fujifilm/PTP sessions actually recover instead of staying stuck at 0%.
    func retryCameraConnection() {
        guard let camera = connectedCamera else { return }
        errorMessage = nil
        isOpeningSession = false
        isCatalogComplete = false
        isCatalogLoading = true
        catalogProgress = 0
        sessionWatchdogTask?.cancel()

        Task { @MainActor [weak self] in
            guard let self, self.connectedCamera === camera else { return }
            await self.resetAndReopenSession(for: camera)
            self.startSessionWatchdog(for: camera)
        }
    }

    /// Exits the camera photo grid while keeping the warm PTP catalog cached until the cable is unplugged.
    func closeCameraView() {
        isViewingCamera = false
        isScanning = false
    }

    /// Deletes selected files directly on the connected camera (if supported by camera firmware).
    func deletePhotos(_ items: [RAWPhotoItem]) async -> (deletedURLs: Set<URL>, failedCount: Int, errorMessage: String?) {
        guard !items.isEmpty else { return ([], 0, nil) }
        guard let camera = connectedCamera, camera.hasOpenSession else {
            let msg = L("相機連線已中斷，無法刪除檔案。")
            errorMessage = msg
            return ([], items.count, msg)
        }

        let canDelete = camera.capabilities.contains(ICDeviceCapability.cameraDeviceCanDeleteOneFile.rawValue)
            || camera.capabilities.contains(ICDeviceCapability.cameraDeviceCanDeleteAllFiles.rawValue)
        if !canDelete {
            let msg = L("此相機目前不允許透過 USB 遠端刪除檔案，請於相機內刪除或改用 SD 讀卡機。")
            errorMessage = msg
            return ([], items.count, msg)
        }

        var targets: [ICCameraFile] = []
        var fileToURL: [ObjectIdentifier: URL] = [:]
        for item in items {
            if let camFile = cameraFile(for: item.url) {
                targets.append(camFile)
                fileToURL[ObjectIdentifier(camFile)] = item.url
            }
        }
        guard !targets.isEmpty else { return ([], items.count, L("找不到對應的相機檔案。")) }

        let deleteResult: (deleted: Set<URL>, failed: Int, errMsg: String?) = await withCheckedContinuation { continuation in
            camera.requestDeleteFiles(
                targets,
                deleteFailed: { _ in },
                completion: { resultDict, error in
                    var deleted = Set<URL>()
                    if let succeeded = resultDict[ICDeleteResult.successful] {
                        for item in succeeded {
                            if let url = fileToURL[ObjectIdentifier(item)] {
                                deleted.insert(url)
                            }
                        }
                    }
                    let failed = max(0, targets.count - deleted.count)
                    let errMsg = failed > 0 ? (error?.localizedDescription ?? L("相機拒絕刪除部分檔案（可能已受保護或記憶卡鎖定）。")) : nil
                    continuation.resume(returning: (deleted, failed, errMsg))
                }
            )
        }

        if !deleteResult.deleted.isEmpty {
            for url in deleteResult.deleted {
                ThumbnailLoader.shared.removeCachedThumbnail(for: url)
                removeFileMapping(for: url)
            }
            registeredURLs.subtract(deleteResult.deleted)
            photos.removeAll { deleteResult.deleted.contains($0.url) }
        }

        if let errMsg = deleteResult.errMsg {
            errorMessage = errMsg
        }
        return (deleteResult.deleted, deleteResult.failed, deleteResult.errMsg)
    }

    // MARK: - Zero-Copy Thumbnail & Full RAW Streaming (Thread-Safe)

    nonisolated func requestThumbnailImage(for url: URL, maxPixelSize: CGFloat = 400) async -> UIImage? {
        guard !Task.isCancelled else { return nil }
        guard let file = cameraFile(for: url) else { return nil }

        return await ptpQueue.run(highPriority: false) {
            guard !Task.isCancelled else { return nil }
            let thumbData: Data? = await withCheckedContinuation { continuation in
                let options: [ICCameraItemThumbnailOption: Any] = [
                    ICCameraItemThumbnailOption(rawValue: kCGImageSourceThumbnailMaxPixelSize as String): Int(maxPixelSize)
                ]
                file.requestThumbnailData(options: options) { data, _ in
                    continuation.resume(returning: data)
                }
            }

            guard let thumbData, !thumbData.isEmpty else { return nil }

            return autoreleasepool {
                if let source = CGImageSourceCreateWithData(thumbData as CFData, nil) {
                    let decodeOptions: [CFString: Any] = [
                        kCGImageSourceCreateThumbnailFromImageAlways: true,
                        kCGImageSourceCreateThumbnailWithTransform: true,
                        kCGImageSourceThumbnailMaxPixelSize: Int(maxPixelSize),
                        kCGImageSourceShouldCacheImmediately: true
                    ]
                    if let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, decodeOptions as CFDictionary) {
                        return UIImage(cgImage: cg)
                    }
                }
                return UIImage(data: thumbData)
            }
        }
    }

    /// Streams RAW / JPEG bytes from the USB-C camera directly into RAM in safe 2 MB XPC chunks
    /// (preventing iOS `ptpcamerad` daemon Jetsam OOM on large 50–120 MB Sony/Fuji RAW files),
    /// with an automatic ephemeral-download-and-immediate-delete fallback for cameras that do not
    /// support PTP GetPartialObject offsets.
    nonisolated func readFileData(for url: URL) async throws -> Data {
        guard let file = cameraFile(for: url) else {
            throw RAWProcessingError.failedToReadFile(L("找不到相機檔案，請確認相機仍處於連線狀態。"))
        }

        return try await ptpQueue.run(highPriority: true) {
            let totalSize = Int64(file.fileSize)

            // Tier 1: Chunked zero-disk-copy RAM read via PTP GetPartialObject (2 MB per XPC reply)
            if totalSize > 0 {
                let chunkSize: Int64 = 2 * 1024 * 1024 // 2 MB keeps ptpcamerad daemon well under Jetsam limits
                var assembled = Data()
                assembled.reserveCapacity(Int(min(totalSize, 200 * 1024 * 1024)))
                var offset: Int64 = 0
                var chunkedSucceeded = true

                while offset < totalSize {
                    try Task.checkCancellation()
                    let length = min(chunkSize, totalSize - offset)
                    let chunk: Data? = await withCheckedContinuation { continuation in
                        file.requestReadData(atOffset: off_t(offset), length: off_t(length)) { data, error in
                            if error == nil, let data, !data.isEmpty {
                                continuation.resume(returning: data)
                            } else {
                                continuation.resume(returning: nil)
                            }
                        }
                    }
                    guard let chunk, !chunk.isEmpty else {
                        chunkedSucceeded = false
                        break
                    }
                    assembled.append(chunk)
                    offset += Int64(chunk.count)
                }

                if chunkedSucceeded && Int64(assembled.count) >= totalSize {
                    return assembled
                }
            }

            // Tier 2: Ephemeral PTP GetObject fallback (read into RAM, immediately delete temp file)
            let tempDir = Self.ephemeralTempDirectory
            try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

            let ext = URL(fileURLWithPath: file.name ?? "photo.raw").pathExtension
            let tempFileName = "\(UUID().uuidString).\(ext.isEmpty ? "raw" : ext)"
            let tempFileURL = tempDir.appendingPathComponent(tempFileName)
            defer {
                try? FileManager.default.removeItem(at: tempFileURL)
            }

            let downloadedName: String = try await withCheckedThrowingContinuation { continuation in
                let options: [ICDownloadOption: Any] = [
                    .downloadsDirectoryURL: tempDir,
                    .saveAsFilename: tempFileName,
                    .overwrite: true
                ]
                file.requestDownload(options: options) { savedFilename, error in
                    if let error {
                        continuation.resume(throwing: RAWProcessingError.failedToReadFile(error.localizedDescription))
                    } else if let savedFilename {
                        continuation.resume(returning: savedFilename)
                    } else {
                        continuation.resume(throwing: RAWProcessingError.failedToReadFile(L("相機未回傳檔案資料")))
                    }
                }
            }

            let resolvedURL = tempDir.appendingPathComponent(downloadedName)
            defer {
                if resolvedURL != tempFileURL {
                    try? FileManager.default.removeItem(at: resolvedURL)
                }
            }
            return try Data(contentsOf: resolvedURL)
        }
    }

    // MARK: - Internal Mapping Helpers

    private nonisolated func cameraFile(for url: URL) -> ICCameraFile? {
        mapLock.lock()
        defer { mapLock.unlock() }
        return urlToCameraFile[url]
    }

    private func registerAndMakeItem(for file: ICCameraFile) -> RAWPhotoItem? {
        guard let rawName = file.name, !rawName.isEmpty else { return nil }
        let ext = (rawName as NSString).pathExtension.lowercased()

        let kind: PhotoFileKind
        if ExternalStorageManager.supportedRAWExtensions.contains(ext) {
            kind = .raw
        } else if ExternalStorageManager.supportedJPEGExtensions.contains(ext) {
            kind = .jpeg
        } else {
            return nil
        }

        let objID = ObjectIdentifier(file)
        let virtualURL: URL

        mapLock.lock()
        if let existing = fileIDToURL[objID] {
            virtualURL = existing
        } else {
            itemCounter += 1
            let encodedName = rawName.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? rawName
            virtualURL = URL(string: "\(Self.cameraURLScheme)://item/\(itemCounter)/\(encodedName)")
                ?? URL(string: "\(Self.cameraURLScheme)://item/\(itemCounter)/photo.\(ext)")!
            urlToCameraFile[virtualURL] = file
            fileIDToURL[objID] = virtualURL
        }
        mapLock.unlock()

        return RAWPhotoItem(
            url: virtualURL,
            fileName: rawName,
            fileExtension: ext.uppercased(),
            fileSize: Int64(file.fileSize),
            creationDate: file.creationDate ?? file.modificationDate,
            fileKind: kind
        )
    }

    private func removeFileMapping(for url: URL) {
        mapLock.lock()
        if let file = urlToCameraFile.removeValue(forKey: url) {
            fileIDToURL.removeValue(forKey: ObjectIdentifier(file))
        }
        mapLock.unlock()
    }

    private func removeFileMappings(for items: [ICCameraItem]) -> Set<URL> {
        mapLock.withLock {
            var removedURLs = Set<URL>()
            for item in items {
                let objID = ObjectIdentifier(item)
                if let url = fileIDToURL.removeValue(forKey: objID) {
                    urlToCameraFile.removeValue(forKey: url)
                    removedURLs.insert(url)
                }
            }
            return removedURLs
        }
    }

    private func clearFileMappings() {
        mapLock.lock()
        urlToCameraFile.removeAll()
        fileIDToURL.removeAll()
        mapLock.unlock()
    }

    /// Recursively extracts all `ICCameraFile`s from both `camera.mediaFiles` and nested `camera.contents` folders.
    private static func collectCameraFiles(from camera: ICCameraDevice) -> [ICCameraItem] {
        if let media = camera.mediaFiles, !media.isEmpty {
            return media
        }
        var collected: [ICCameraItem] = []
        func walk(_ items: [ICCameraItem]) {
            for item in items {
                if let folder = item as? ICCameraFolder, let children = folder.contents {
                    walk(children)
                } else if item is ICCameraFile {
                    collected.append(item)
                }
            }
        }
        if let rootContents = camera.contents {
            walk(rootContents)
        }
        return collected
    }

    private func flattenCameraFiles(from items: [ICCameraItem]) -> [ICCameraFile] {
        var files: [ICCameraFile] = []
        func walk(_ list: [ICCameraItem]) {
            for item in list {
                if let file = item as? ICCameraFile {
                    files.append(file)
                } else if let folder = item as? ICCameraFolder, let children = folder.contents {
                    walk(children)
                }
            }
        }
        walk(items)
        return files
    }

    private func appendCameraItems(_ items: [ICCameraItem]) {
        let cameraFiles = flattenCameraFiles(from: items)
        var newlyAdded: [RAWPhotoItem] = []
        for file in cameraFiles {
            guard let photo = registerAndMakeItem(for: file),
                  !registeredURLs.contains(photo.url) else {
                continue
            }
            registeredURLs.insert(photo.url)
            newlyAdded.append(photo)
        }
        guard !newlyAdded.isEmpty else { return }

        // Insert newest photos toward the top progressively so the user can start browsing immediately.
        var combined = photos
        combined.append(contentsOf: newlyAdded)
        combined.sort { lhs, rhs in
            if let lDate = lhs.creationDate, let rDate = rhs.creationDate, lDate != rDate {
                return lDate > rDate
            }
            return lhs.fileName.localizedStandardCompare(rhs.fileName) == .orderedDescending
        }
        photos = combined
        isScanning = false
    }

    private func rebuildPhotos(from camera: ICCameraDevice) {
        let mediaFiles = flattenCameraFiles(from: Self.collectCameraFiles(from: camera))
        registeredURLs.removeAll()
        var items: [RAWPhotoItem] = []
        items.reserveCapacity(mediaFiles.count)
        for file in mediaFiles {
            if let item = registerAndMakeItem(for: file) {
                registeredURLs.insert(item.url)
                items.append(item)
            }
        }
        items.sort { lhs, rhs in
            if let lDate = lhs.creationDate, let rDate = rhs.creationDate, lDate != rDate {
                return lDate > rDate
            }
            return lhs.fileName.localizedStandardCompare(rhs.fileName) == .orderedDescending
        }
        photos = items
        if isViewingCamera && items.isEmpty {
            errorMessage = L("相機內未找到支援的照片檔案（RAW 或 JPEG）。")
        }
    }

    private func handleDeviceRemoved(_ device: ICDevice) {
        guard connectedCamera === device else { return }
        prewarmTask?.cancel()
        prewarmTask = nil
        sessionWatchdogTask?.cancel()
        sessionWatchdogTask = nil
        connectedCamera = nil
        isCameraConnected = false
        connectedCameraName = nil
        isViewingCamera = false
        isScanning = false
        isOpeningSession = false
        hasOpenedSession = false
        isCatalogLoading = false
        isCatalogComplete = false
        catalogProgress = 0
        loadingElapsedSeconds = 0
        registeredURLs.removeAll()
        photos = []
        clearFileMappings()
        ThumbnailLoader.shared.clearCache()
    }
}

// MARK: - ICDeviceBrowserDelegate

extension CameraConnectionManager: ICDeviceBrowserDelegate {
    nonisolated func deviceBrowser(_ browser: ICDeviceBrowser, didAdd device: ICDevice, moreComing: Bool) {
        guard let camera = device as? ICCameraDevice else { return }
        Task { @MainActor [weak self] in
            self?.attachCameraIfNeeded(camera)
        }
    }

    nonisolated func deviceBrowser(_ browser: ICDeviceBrowser, didRemove device: ICDevice, moreGoing: Bool) {
        Task { @MainActor [weak self] in
            self?.handleDeviceRemoved(device)
        }
    }

    nonisolated func deviceBrowser(_ browser: ICDeviceBrowser, deviceDidChangeName device: ICDevice) {
        Task { @MainActor [weak self] in
            guard let self, self.connectedCamera === device else { return }
            let cleanName = device.name?.trimmingCharacters(in: .whitespacesAndNewlines)
            if let cleanName, !cleanName.isEmpty {
                self.connectedCameraName = cleanName
            }
        }
    }

    nonisolated func deviceBrowserDidResumeOperations(_ browser: ICDeviceBrowser) {
        Task { @MainActor [weak self] in
            self?.syncDevicesFromBrowser()
        }
    }
}

// MARK: - ICCameraDeviceDelegate

extension CameraConnectionManager: ICCameraDeviceDelegate {
    nonisolated func didRemove(_ device: ICDevice) {
        Task { @MainActor [weak self] in
            self?.handleDeviceRemoved(device)
        }
    }

    nonisolated func device(_ device: ICDevice, didOpenSessionWithError error: Error?) {
        Task { @MainActor [weak self] in
            guard let self, self.connectedCamera === device else { return }
            self.isOpeningSession = false
            NSLog("[RawDirect][Camera] didOpenSession error=%@", error?.localizedDescription ?? "none")
            if let error {
                // If an early background pre-warm fails before the user even opened the camera grid,
                // keep the watchdog alive so it automatically retries once Fuji's USB stack settles.
                if self.isViewingCamera {
                    self.sessionWatchdogTask?.cancel()
                    self.isScanning = false
                    self.isCatalogLoading = false
                    self.errorMessage = LF("無法連接相機，請確認相機已開機且 USB 模式設為「USB 讀卡機」：%@", error.localizedDescription)
                }
            } else if let camera = device as? ICCameraDevice {
                self.hasOpenedSession = true
                let files = Self.collectCameraFiles(from: camera)
                if !files.isEmpty {
                    self.appendCameraItems(files)
                }
            }
        }
    }

    nonisolated func device(_ device: ICDevice, didCloseSessionWithError error: Error?) {
        Task { @MainActor [weak self] in
            guard let self, self.connectedCamera === device else { return }
            self.isOpeningSession = false
            self.hasOpenedSession = false
            if !self.isResettingSession {
                self.isScanning = false
                self.isCatalogLoading = false
            }
        }
    }

    nonisolated func deviceDidBecomeReady(_ device: ICDevice) {
        Task { @MainActor [weak self] in
            guard let self, let camera = device as? ICCameraDevice, self.connectedCamera === camera else { return }
            NSLog("[RawDirect][Camera] deviceDidBecomeReady percent=%lu", UInt(camera.contentCatalogPercentCompleted))
            let files = Self.collectCameraFiles(from: camera)
            if !files.isEmpty {
                self.appendCameraItems(files)
            }
        }
    }

    nonisolated func device(_ device: ICDevice, didEncounterError error: Error?) {
        guard let error else { return }
        Task { @MainActor [weak self] in
            guard let self, self.connectedCamera === device else { return }
            if self.isViewingCamera {
                self.isScanning = false
                self.errorMessage = LF("相機通訊異常：%@", error.localizedDescription)
            }
        }
    }

    nonisolated func cameraDevice(_ camera: ICCameraDevice, didAdd items: [ICCameraItem]) {
        Task { @MainActor [weak self] in
            guard let self, self.connectedCamera === camera else { return }
            self.catalogProgress = Int(camera.contentCatalogPercentCompleted)
            self.appendCameraItems(items)
        }
    }

    nonisolated func cameraDevice(_ camera: ICCameraDevice, didRemove items: [ICCameraItem]) {
        Task { @MainActor [weak self] in
            guard let self, self.connectedCamera === camera else { return }
            let removedURLs = self.removeFileMappings(for: items)
            if !removedURLs.isEmpty {
                for url in removedURLs {
                    ThumbnailLoader.shared.removeCachedThumbnail(for: url)
                }
                self.registeredURLs.subtract(removedURLs)
                self.photos.removeAll { removedURLs.contains($0.url) }
            }
        }
    }

    nonisolated func cameraDevice(
        _ camera: ICCameraDevice,
        didReceiveThumbnail thumbnail: CGImage?,
        for item: ICCameraItem,
        error: Error?
    ) {}

    nonisolated func cameraDevice(
        _ camera: ICCameraDevice,
        didReceiveMetadata metadata: [AnyHashable: Any]?,
        for item: ICCameraItem,
        error: Error?
    ) {}

    nonisolated func cameraDevice(_ camera: ICCameraDevice, didRenameItems items: [ICCameraItem]) {}

    nonisolated func cameraDeviceDidChangeCapability(_ camera: ICCameraDevice) {}

    nonisolated func cameraDevice(_ camera: ICCameraDevice, didReceivePTPEvent eventData: Data) {}

    nonisolated func deviceDidBecomeReady(withCompleteContentCatalog device: ICCameraDevice) {
        Task { @MainActor [weak self] in
            guard let self, self.connectedCamera === device else { return }
            self.sessionWatchdogTask?.cancel()
            NSLog("[RawDirect][Camera] completeCatalog mediaFiles=%d", device.mediaFiles?.count ?? 0)
            self.catalogProgress = 100
            self.isCatalogComplete = true
            self.isCatalogLoading = false
            self.rebuildPhotos(from: device)
            self.isScanning = false
        }
    }

    nonisolated func cameraDeviceDidRemoveAccessRestriction(_ device: ICDevice) {}

    nonisolated func cameraDeviceDidEnableAccessRestriction(_ device: ICDevice) {}
}
