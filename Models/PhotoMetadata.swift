import Foundation
import ImageIO

struct PhotoMetadata: Equatable, Sendable {
    var cameraMake: String?
    var cameraModel: String?
    var lensModel: String?
    var focalLength: Double?
    var focalLength35mm: Int?
    var aperture: Double?
    var shutterSpeed: Double?
    var iso: Int?
    var exposureBias: Double?
    var pixelWidth: Int?
    var pixelHeight: Int?
    var captureDate: String?
    var colorProfile: String?

    var formattedCamera: String {
        let make = cameraMake?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let model = cameraModel?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if make.isEmpty && model.isEmpty { return L("未知相機") }
        if !make.isEmpty && model.lowercased().hasPrefix(make.lowercased()) {
            return model
        }
        return [make, model].filter { !$0.isEmpty }.joined(separator: " ")
    }

    var formattedFocalLength: String {
        guard let fl = focalLength, fl > 0 else { return "—" }
        let rounded = fl.rounded()
        if abs(fl - rounded) < 0.05 {
            return "\(Int(rounded))mm"
        }
        return String(format: "%.1fmm", fl)
    }

    var formattedAperture: String {
        guard let f = aperture, f > 0 else { return "—" }
        if abs(f - f.rounded()) < 0.05 {
            return String(format: "f/%.0f", f)
        }
        return String(format: "f/%.1f", f)
    }

    var formattedShutter: String {
        guard let t = shutterSpeed, t > 0 else { return "—" }
        if t >= 0.4 {
            return abs(t - t.rounded()) < 0.05 ? String(format: "%.0fs", t) : String(format: "%.1fs", t)
        }
        let denom = max(1, Int((1.0 / t).rounded()))
        return "1/\(denom)s"
    }

    var formattedISO: String {
        guard let iso, iso > 0 else { return "—" }
        return "\(iso)"
    }

    var formattedExposureBias: String? {
        guard let ev = exposureBias else { return nil }
        if abs(ev) < 0.05 { return "0.0 EV" }
        return String(format: "%+.1f EV", ev)
    }

    var formattedResolution: String {
        guard let w = pixelWidth, let h = pixelHeight, w > 0, h > 0 else { return "—" }
        let mp = Double(w * h) / 1_000_000.0
        return String(format: "%d × %d (%.1f MP)", w, h, mp)
    }

    /// Reads EXIF / TIFF / ExifAux headers directly from in-memory Data (including Sony .ARW).
    static func extract(from data: Data, utiHint: String? = nil) -> PhotoMetadata {
        var options: [String: Any] = [
            kCGImageSourceShouldCache as String: false
        ]
        if let utiHint {
            options[kCGImageSourceTypeIdentifierHint as String] = utiHint
        }

        guard let source = CGImageSourceCreateWithData(data as CFData, options as CFDictionary) else {
            return PhotoMetadata()
        }
        return extract(from: source)
    }

    static func extract(from url: URL, utiHint: String? = nil) -> PhotoMetadata {
        var options: [String: Any] = [
            kCGImageSourceShouldCache as String: false
        ]
        if let utiHint {
            options[kCGImageSourceTypeIdentifierHint as String] = utiHint
        }

        guard let source = CGImageSourceCreateWithURL(url as CFURL, options as CFDictionary) else {
            return PhotoMetadata()
        }
        return extract(from: source)
    }

    /// Merges properties from CIImage.properties (e.g. CIRAWFilter.outputImage?.properties) into existing metadata.
    mutating func merge(properties rawProps: [String: Any]) {
        let parsed = Self.parse(properties: rawProps)
        if cameraMake == nil { cameraMake = parsed.cameraMake }
        if cameraModel == nil { cameraModel = parsed.cameraModel }
        if lensModel == nil { lensModel = parsed.lensModel }
        if focalLength == nil { focalLength = parsed.focalLength }
        if focalLength35mm == nil { focalLength35mm = parsed.focalLength35mm }
        if aperture == nil { aperture = parsed.aperture }
        if shutterSpeed == nil { shutterSpeed = parsed.shutterSpeed }
        if iso == nil { iso = parsed.iso }
        if exposureBias == nil { exposureBias = parsed.exposureBias }
        if let pw = parsed.pixelWidth, let ph = parsed.pixelHeight,
           (pw * ph) > ((pixelWidth ?? 0) * (pixelHeight ?? 0)) {
            pixelWidth = pw
            pixelHeight = ph
        }
        if captureDate == nil { captureDate = parsed.captureDate }
        if colorProfile == nil { colorProfile = parsed.colorProfile }
    }

    private static func extract(from source: CGImageSource) -> PhotoMetadata {
        var result = PhotoMetadata()

        if let containerProps = CGImageSourceCopyProperties(source, nil) as? [String: Any] {
            result.merge(properties: containerProps)
        }

        let count = max(1, CGImageSourceGetCount(source))
        for index in 0..<min(count, 4) {
            if let indexProps = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [String: Any] {
                result.merge(properties: indexProps)
            }
        }

        return result
    }

    static func parse(properties props: [String: Any]) -> PhotoMetadata {
        var metadata = PhotoMetadata()

        let pixelW = (props[kCGImagePropertyPixelWidth as String] as? NSNumber)?.intValue
        let pixelH = (props[kCGImagePropertyPixelHeight as String] as? NSNumber)?.intValue
        let orientation = (props[kCGImagePropertyOrientation as String] as? NSNumber)?.intValue ?? 1
        if [5, 6, 7, 8].contains(orientation), let w = pixelW, let h = pixelH {
            metadata.pixelWidth = h
            metadata.pixelHeight = w
        } else {
            metadata.pixelWidth = pixelW
            metadata.pixelHeight = pixelH
        }

        metadata.colorProfile = props[kCGImagePropertyProfileName as String] as? String

        if let tiff = props[kCGImagePropertyTIFFDictionary as String] as? [String: Any] {
            metadata.cameraMake = tiff[kCGImagePropertyTIFFMake as String] as? String
            metadata.cameraModel = tiff[kCGImagePropertyTIFFModel as String] as? String
        }

        if let exif = props[kCGImagePropertyExifDictionary as String] as? [String: Any] {
            metadata.lensModel = exif[kCGImagePropertyExifLensModel as String] as? String
            metadata.focalLength = (exif[kCGImagePropertyExifFocalLength as String] as? NSNumber)?.doubleValue
            metadata.focalLength35mm = (exif[kCGImagePropertyExifFocalLenIn35mmFilm as String] as? NSNumber)?.intValue
            metadata.aperture = (exif[kCGImagePropertyExifFNumber as String] as? NSNumber)?.doubleValue
            metadata.shutterSpeed = (exif[kCGImagePropertyExifExposureTime as String] as? NSNumber)?.doubleValue
            metadata.exposureBias = (exif[kCGImagePropertyExifExposureBiasValue as String] as? NSNumber)?.doubleValue

            if let isoArray = exif[kCGImagePropertyExifISOSpeedRatings as String] as? [NSNumber],
               let firstISO = isoArray.first {
                metadata.iso = firstISO.intValue
            } else if let isoSingle = exif[kCGImagePropertyExifISOSpeedRatings as String] as? NSNumber {
                metadata.iso = isoSingle.intValue
            }

            if let rawDate = (exif[kCGImagePropertyExifDateTimeOriginal as String] as? String)
                ?? (exif[kCGImagePropertyExifDateTimeDigitized as String] as? String) {
                metadata.captureDate = formatEXIFDate(rawDate)
            }
        }

        if metadata.lensModel == nil,
           let aux = props[kCGImagePropertyExifAuxDictionary as String] as? [String: Any] {
            metadata.lensModel = aux[kCGImagePropertyExifAuxLensModel as String] as? String
        }

        return metadata
    }

    private static func formatEXIFDate(_ raw: String) -> String {
        let parts = raw.split(separator: " ")
        guard parts.count >= 2 else { return raw }
        let datePart = parts[0].replacingOccurrences(of: ":", with: "/")
        return "\(datePart) \(parts[1])"
    }
}
