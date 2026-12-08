import Foundation
import ImageIO
import UIKit
import UniformTypeIdentifiers

final class ThumbnailLoader: @unchecked Sendable {
    static let shared = ThumbnailLoader()

    private let cache: NSCache<NSURL, UIImage> = {
        let cache = NSCache<NSURL, UIImage>()
        cache.countLimit = 400
        cache.totalCostLimit = 80 * 1024 * 1024 // 80 MB
        return cache
    }()

    private init() {}

    func cachedThumbnail(for url: URL) -> UIImage? {
        cache.object(forKey: url as NSURL)
    }

    func thumbnail(for url: URL, maxPixelSize: CGFloat = 400) async -> UIImage? {
        if let cached = cache.object(forKey: url as NSURL) {
            return cached
        }

        let image: UIImage?
        if PhotoLibraryManager.isPhotoLibraryURL(url) {
            image = await PhotoLibraryManager.shared.requestThumbnailImage(for: url, maxPixelSize: maxPixelSize)
        } else if CameraConnectionManager.isCameraURL(url) {
            image = await CameraConnectionManager.shared.requestThumbnailImage(for: url, maxPixelSize: maxPixelSize)
        } else {
            image = await Task.detached(priority: .userInitiated) {
                autoreleasepool {
                    let utiHint = UTType(filenameExtension: url.pathExtension)?.identifier
                    var sourceOptions: [CFString: Any] = [
                        kCGImageSourceShouldCache: false
                    ]
                    if let utiHint {
                        sourceOptions[kCGImageSourceTypeIdentifierHint] = utiHint
                    }
                    let thumbnailOptions: [CFString: Any] = [
                        kCGImageSourceCreateThumbnailFromImageIfAbsent: true,
                        kCGImageSourceCreateThumbnailWithTransform: true,
                        kCGImageSourceThumbnailMaxPixelSize: Int(maxPixelSize),
                        kCGImageSourceShouldCacheImmediately: true
                    ]
                    let fallbackThumbOptions: [CFString: Any] = [
                        kCGImageSourceCreateThumbnailFromImageAlways: true,
                        kCGImageSourceCreateThumbnailWithTransform: true,
                        kCGImageSourceThumbnailMaxPixelSize: Int(maxPixelSize),
                        kCGImageSourceShouldCacheImmediately: true
                    ]

                    func extract(from source: CGImageSource) -> UIImage? {
                        if let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnailOptions as CFDictionary) {
                            return UIImage(cgImage: cg)
                        }
                        if let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, fallbackThumbOptions as CFDictionary) {
                            return UIImage(cgImage: cg)
                        }
                        return nil
                    }

                    // 1. Direct URL read (fastest, zero file copy)
                    if let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions as CFDictionary),
                       let img = extract(from: source) {
                        return img
                    }

                    // 2. Memory-mapped Data read fallback (handles external USB-C userfsd quirks)
                    if let data = try? Data(contentsOf: url, options: [.mappedIfSafe]),
                       let source = CGImageSourceCreateWithData(data as CFData, sourceOptions as CFDictionary),
                       let img = extract(from: source) {
                        return img
                    }

                    // 3. Coordinated read fallback
                    var extracted: UIImage?
                    var coordError: NSError?
                    let coordinator = NSFileCoordinator()
                    coordinator.coordinate(readingItemAt: url, options: [], error: &coordError) { accessibleURL in
                        if let source = CGImageSourceCreateWithURL(accessibleURL as CFURL, sourceOptions as CFDictionary),
                           let img = extract(from: source) {
                            extracted = img
                        }
                    }
                    return extracted
                }
            }.value
        }

        if let image {
            let cost = Int(image.size.width * image.size.height * image.scale * image.scale * 4)
            cache.setObject(image, forKey: url as NSURL, cost: cost)
        }

        return image
    }

    func removeCachedThumbnail(for url: URL) {
        cache.removeObject(forKey: url as NSURL)
    }

    func clearCache() {
        cache.removeAllObjects()
    }
}
