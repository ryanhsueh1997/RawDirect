import Foundation
import ImageIO
import Photos
import UIKit

struct RecentExportItem: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    let originalFileName: String
    let thumbnailFileName: String
    let exportedAt: Date
    let assetLocalIdentifier: String?

    init(
        id: UUID,
        originalFileName: String,
        thumbnailFileName: String,
        exportedAt: Date,
        assetLocalIdentifier: String? = nil
    ) {
        self.id = id
        self.originalFileName = originalFileName
        self.thumbnailFileName = thumbnailFileName
        self.exportedAt = exportedAt
        self.assetLocalIdentifier = assetLocalIdentifier
    }
}

@MainActor
final class RecentExportsStore: ObservableObject {
    static let shared = RecentExportsStore()

    @Published private(set) var items: [RecentExportItem] = []

    private let maxCount = 12
    private let defaultsKey = "RawDirect.RecentExports.v1"

    private var directoryURL: URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
        let dir = caches.appendingPathComponent("RecentExports", isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    private init() {
        load()
    }

    func thumbnailImage(for item: RecentExportItem) -> UIImage? {
        let url = directoryURL.appendingPathComponent(item.thumbnailFileName)
        return UIImage(contentsOfFile: url.path)
    }

    /// Loads the full-resolution exported JPEG directly from the iPhone Photo Library when available,
    /// falling back to the high-res local preview cache.
    func loadFullResolutionImage(for item: RecentExportItem) async -> UIImage? {
        if let localID = item.assetLocalIdentifier {
            let assets = PHAsset.fetchAssets(withLocalIdentifiers: [localID], options: nil)
            if let asset = assets.firstObject {
                let loaded: UIImage? = await withCheckedContinuation { continuation in
                    let options = PHImageRequestOptions()
                    options.deliveryMode = .highQualityFormat
                    options.isNetworkAccessAllowed = true
                    options.resizeMode = .exact
                    PHImageManager.default().requestImage(
                        for: asset,
                        targetSize: CGSize(width: 2400, height: 2400),
                        contentMode: .aspectFit,
                        options: options
                    ) { img, info in
                        let isDegraded = (info?[PHImageResultIsDegradedKey] as? Bool) ?? false
                        if !isDegraded {
                            continuation.resume(returning: img)
                        }
                    }
                }
                if let loaded { return loaded }
            }
        }
        return thumbnailImage(for: item)
    }

    /// Saves a crisp 1600px preview of the exported JPEG + stores its Photo Library localIdentifier for full-res viewing.
    func recordExport(fromJPEGData jpegData: Data, originalFileName: String, assetLocalIdentifier: String? = nil) {
        guard let source = CGImageSourceCreateWithData(jpegData as CFData, nil) else { return }
        let thumbOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 1600
        ]
        guard
            let cgThumb = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions as CFDictionary),
            let thumbData = UIImage(cgImage: cgThumb).jpegData(compressionQuality: 0.88)
        else {
            return
        }

        let id = UUID()
        let thumbName = "\(id.uuidString).jpg"
        let thumbURL = directoryURL.appendingPathComponent(thumbName)
        do {
            try thumbData.write(to: thumbURL, options: .atomic)
        } catch {
            return
        }

        let entry = RecentExportItem(
            id: id,
            originalFileName: originalFileName,
            thumbnailFileName: thumbName,
            exportedAt: Date(),
            assetLocalIdentifier: assetLocalIdentifier
        )
        items.insert(entry, at: 0)

        if items.count > maxCount {
            let overflow = items.suffix(from: maxCount)
            for old in overflow {
                try? FileManager.default.removeItem(at: directoryURL.appendingPathComponent(old.thumbnailFileName))
            }
            items = Array(items.prefix(maxCount))
        }

        persist()
    }

    private func load() {
        guard
            let data = UserDefaults.standard.data(forKey: defaultsKey),
            let decoded = try? JSONDecoder().decode([RecentExportItem].self, from: data)
        else {
            items = []
            return
        }
        let fm = FileManager.default
        items = decoded.filter { fm.fileExists(atPath: directoryURL.appendingPathComponent($0.thumbnailFileName).path) }
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(items) {
            UserDefaults.standard.set(data, forKey: defaultsKey)
        }
    }
}
