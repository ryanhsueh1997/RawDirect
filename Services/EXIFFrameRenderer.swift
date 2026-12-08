import CoreImage
import CoreImage.CIFilterBuiltins
import UIKit

enum ExportFrameStyle: String, CaseIterable, Identifiable, Codable, Sendable {
    case none = "無邊框"
    case minimalWhite = "極簡白框"
    case darkFilm = "暗黑膠片"
    case frostedGlass = "毛玻璃"

    var id: String { rawValue }

    var localizedTitle: String { L(rawValue) }

    var symbol: String {
        switch self {
        case .none: return "photo"
        case .minimalWhite: return "square"
        case .darkFilm: return "film"
        case .frostedGlass: return "sparkles.rectangle.stack"
        }
    }
}

struct ExportFrameOptions: Equatable, Sendable {
    var style: ExportFrameStyle = .none
    var showLens: Bool = true
    var showDate: Bool = false
    var includeWatermark: Bool = false

    static let `default` = ExportFrameOptions()
}

/// Pure-native CoreGraphics + CoreImage studio EXIF photography frame compositor.
/// Scales proportionally to any resolution (preview or 60MP full-res export) in Display P3.
enum EXIFFrameRenderer {
    private static let sharedCIContext = CIContext(options: [.useSoftwareRenderer: false])

    static func render(
        image: UIImage,
        metadata: PhotoMetadata,
        options: ExportFrameOptions
    ) -> UIImage {
        // Never cover or watermark the photo itself when exporting without a frame!
        guard options.style != .none, let cgImage = image.cgImage else {
            return image
        }

        let imgW = CGFloat(cgImage.width)
        let imgH = CGFloat(cgImage.height)
        guard imgW > 10, imgH > 10 else { return image }

        let shortEdge = min(imgW, imgH)
        let isFrosted = options.style == .frostedGlass

        let sidePad = (shortEdge * (isFrosted ? 0.072 : 0.044)).rounded()
        let topPad = sidePad
        let bottomPad = (shortEdge * (isFrosted ? 0.165 : 0.145)).rounded()

        let canvasW = imgW + sidePad * 2
        let canvasH = imgH + topPad + bottomPad
        let canvasSize = CGSize(width: canvasW, height: canvasH)
        let photoRect = CGRect(x: sidePad, y: topPad, width: imgW, height: imgH)

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true
        format.preferredRange = .standard

        let renderer = UIGraphicsImageRenderer(size: canvasSize, format: format)
        return renderer.image { ctx in
            let cg = ctx.cgContext

            // 1. Background
            switch options.style {
            case .none:
                break
            case .minimalWhite:
                UIColor(red: 0.985, green: 0.985, blue: 0.988, alpha: 1.0).setFill()
                cg.fill(CGRect(origin: .zero, size: canvasSize))

            case .darkFilm:
                UIColor(red: 0.043, green: 0.043, blue: 0.051, alpha: 1.0).setFill()
                cg.fill(CGRect(origin: .zero, size: canvasSize))

            case .frostedGlass:
                if let blurredBG = makeBlurredBackground(from: cgImage, targetSize: canvasSize) {
                    UIImage(cgImage: blurredBG).draw(in: CGRect(origin: .zero, size: canvasSize))
                } else {
                    UIColor(red: 0.08, green: 0.08, blue: 0.10, alpha: 1.0).setFill()
                    cg.fill(CGRect(origin: .zero, size: canvasSize))
                }
                // Subtle dark vignette scrim so white EXIF typography always pops cleanly
                UIColor.black.withAlphaComponent(0.32).setFill()
                cg.fill(CGRect(origin: .zero, size: canvasSize))
            }

            // 2. Main Photograph
            if isFrosted {
                let cornerRadius = max(8, shortEdge * 0.024)
                let roundedPath = UIBezierPath(roundedRect: photoRect, cornerRadius: cornerRadius)

                cg.saveGState()
                cg.setShadow(
                    offset: CGSize(width: 0, height: shortEdge * 0.016),
                    blur: shortEdge * 0.042,
                    color: UIColor.black.withAlphaComponent(0.55).cgColor
                )
                UIColor.black.setFill()
                roundedPath.fill()
                cg.restoreGState()

                cg.saveGState()
                roundedPath.addClip()
                image.draw(in: photoRect)
                cg.restoreGState()

                // Delicate specular rim highlight
                cg.saveGState()
                UIColor.white.withAlphaComponent(0.18).setStroke()
                roundedPath.lineWidth = max(1, shortEdge * 0.0018)
                roundedPath.stroke()
                cg.restoreGState()
            } else {
                image.draw(in: photoRect)
                // Ultra-thin gallery inner hairline around photograph
                let borderCol: UIColor = options.style == .minimalWhite
                    ? UIColor.black.withAlphaComponent(0.06)
                    : UIColor.white.withAlphaComponent(0.08)
                cg.saveGState()
                borderCol.setStroke()
                cg.setLineWidth(max(1, shortEdge * 0.0014))
                cg.stroke(photoRect)
                cg.restoreGState()
            }

            // 3. Editorial EXIF Footer Typography (free-tier RawDirect colophon sits cleanly on the frame border, never on the photo!)
            drawEXIFFooter(
                in: cg,
                footerRect: CGRect(x: sidePad, y: photoRect.maxY, width: imgW, height: bottomPad),
                shortEdge: shortEdge,
                metadata: metadata,
                options: options
            )
            drawEXIFFooter(
                in: cg,
                footerRect: CGRect(x: sidePad, y: photoRect.maxY, width: imgW, height: bottomPad),
                shortEdge: shortEdge,
                metadata: metadata,
                options: options
            )
        }
    }

    private static func drawEXIFFooter(
        in cg: CGContext,
        footerRect: CGRect,
        shortEdge: CGFloat,
        metadata: PhotoMetadata,
        options: ExportFrameOptions
    ) {
        let isLight = options.style == .minimalWhite
        let primaryColor: UIColor = isLight
            ? UIColor(red: 0.08, green: 0.08, blue: 0.09, alpha: 1.0)
            : UIColor(red: 0.96, green: 0.95, blue: 0.93, alpha: 1.0)
        let secondaryColor: UIColor = isLight
            ? UIColor(red: 0.42, green: 0.42, blue: 0.45, alpha: 1.0)
            : UIColor.white.withAlphaComponent(0.62)
        let accentColor: UIColor = options.style == .darkFilm
            ? UIColor(red: 0.95, green: 0.72, blue: 0.30, alpha: 1.0)
            : (isLight ? UIColor(red: 0.78, green: 0.78, blue: 0.80, alpha: 1.0) : UIColor.white.withAlphaComponent(0.35))

        // Camera title (fallback cleanly to "RawDirect" if image has no EXIF camera tag)
        let cameraTitle: String = {
            let make = metadata.cameraMake?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let model = metadata.cameraModel?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if make.isEmpty && model.isEmpty { return "SHOT ON RAWDIRECT" }
            if !make.isEmpty && model.lowercased().hasPrefix(make.lowercased()) {
                return model
            }
            return [make, model].filter { !$0.isEmpty }.joined(separator: " ")
        }()

        // Build clean EXIF specs line (omitting missing fields cleanly)
        var specParts: [String] = []
        if let fl = metadata.focalLength, fl > 0 { specParts.append(metadata.formattedFocalLength) }
        if let f = metadata.aperture, f > 0 { specParts.append(metadata.formattedAperture) }
        if let s = metadata.shutterSpeed, s > 0 { specParts.append(metadata.formattedShutter) }
        if let iso = metadata.iso, iso > 0 { specParts.append("ISO \(iso)") }
        let specsText = specParts.joined(separator: "   ")

        let lensText: String? = options.showLens
            ? metadata.lensModel?.trimmingCharacters(in: .whitespacesAndNewlines)
            : nil
        let dateText: String? = options.showDate
            ? formatCleanDate(metadata.captureDate)
            : nil

        let titleSize = max(14, shortEdge * 0.030)
        let subSize = max(11, shortEdge * 0.019)
        let specSize = max(12, shortEdge * 0.0235)

        let titleFont = UIFont.systemFont(ofSize: titleSize, weight: .bold)
        let subFont = UIFont.systemFont(ofSize: subSize, weight: .regular)
        let specFont = UIFont.monospacedSystemFont(ofSize: specSize, weight: .semibold)
        let dateFont = UIFont.monospacedSystemFont(ofSize: subSize, weight: .regular)

        let shadow: NSShadow? = options.style == .frostedGlass ? {
            let s = NSShadow()
            s.shadowColor = UIColor.black.withAlphaComponent(0.45)
            s.shadowBlurRadius = max(3, shortEdge * 0.008)
            s.shadowOffset = CGSize(width: 0, height: 1)
            return s
        }() : nil

        func makeAttrs(font: UIFont, color: UIColor, align: NSTextAlignment = .left, kern: CGFloat = 0) -> [NSAttributedString.Key: Any] {
            let style = NSMutableParagraphStyle()
            style.alignment = align
            style.lineBreakMode = .byTruncatingTail
            var dict: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: color,
                .paragraphStyle: style,
                .kern: kern
            ]
            if let shadow { dict[.shadow] = shadow }
            return dict
        }

        let titleAttrs = makeAttrs(font: titleFont, color: primaryColor, align: .left, kern: titleSize * 0.02)
        let subAttrs = makeAttrs(font: subFont, color: secondaryColor, align: .left)
        let specAttrs = makeAttrs(font: specFont, color: primaryColor, align: .right)
        let dateAttrs = makeAttrs(font: dateFont, color: secondaryColor, align: .right)

        let centerY = options.includeWatermark
            ? (footerRect.minY + footerRect.height * 0.43)
            : footerRect.midY
        let hasLens = (lensText?.isEmpty == false)
        let hasDate = (dateText?.isEmpty == false)
        let rowGap = shortEdge * 0.006

        // Left Block: Camera Model + Optional Lens
        let leftWidth = specsText.isEmpty ? footerRect.width : footerRect.width * 0.48
        let titleH = titleFont.lineHeight
        let subH = subFont.lineHeight
        let leftTotalH = hasLens ? (titleH + rowGap + subH) : titleH
        let leftTopY = centerY - leftTotalH * 0.5

        NSString(string: cameraTitle).draw(
            in: CGRect(x: footerRect.minX, y: leftTopY, width: leftWidth, height: titleH + 4),
            withAttributes: titleAttrs
        )
        if let lensText, !lensText.isEmpty {
            NSString(string: lensText).draw(
                in: CGRect(x: footerRect.minX, y: leftTopY + titleH + rowGap, width: leftWidth, height: subH + 4),
                withAttributes: subAttrs
            )
        }

        // Right Block: EXIF Specs + Optional Date + Subtle Vertical Hairline Divider
        if !specsText.isEmpty || hasDate {
            let rightWidth = footerRect.width * 0.48
            let rightX = footerRect.maxX - rightWidth
            let specH = specFont.lineHeight
            let dateH = dateFont.lineHeight
            let rightTotalH = (!specsText.isEmpty && hasDate) ? (specH + rowGap + dateH) : (specsText.isEmpty ? dateH : specH)
            let rightTopY = centerY - rightTotalH * 0.5

            // Measure right text width so the hairline divider sits neatly right next to it
            let measuredSpecW = specsText.isEmpty ? 0 : NSString(string: specsText).size(withAttributes: specAttrs).width
            let measuredDateW = (dateText ?? "").isEmpty ? 0 : NSString(string: dateText!).size(withAttributes: dateAttrs).width
            let contentRightW = min(rightWidth, max(measuredSpecW, measuredDateW))

            let dividerX = footerRect.maxX - contentRightW - shortEdge * 0.022
            if dividerX > footerRect.minX + leftWidth * 0.5 {
                let divH = max(titleH, rightTotalH) * 0.85
                let divRect = CGRect(
                    x: dividerX,
                    y: centerY - divH * 0.5,
                    width: max(1.5, shortEdge * 0.0022),
                    height: divH
                )
                cg.saveGState()
                accentColor.setFill()
                cg.fill(divRect)
                cg.restoreGState()
            }

            if !specsText.isEmpty {
                NSString(string: specsText).draw(
                    in: CGRect(x: rightX, y: rightTopY, width: rightWidth, height: specH + 4),
                    withAttributes: specAttrs
                )
            }
            if let dateText, !dateText.isEmpty {
                let y = specsText.isEmpty ? rightTopY : (rightTopY + specH + rowGap)
                NSString(string: dateText).draw(
                    in: CGRect(x: rightX, y: y, width: rightWidth, height: dateH + 4),
                    withAttributes: dateAttrs
                )
            }
        }
        // Subtle RawDirect brand mark placed cleanly along the bottom frame margin (never covering the photo!)
        if options.includeWatermark {
            drawFrameFooterBrandMark(
                in: cg,
                footerRect: footerRect,
                shortEdge: shortEdge,
                isLight: isLight,
                shadow: shadow
            )
        }
    }

    /// Draws a delicate editorial "RawDirect" mark centered along the bottom edge of the frame border.
    private static func drawFrameFooterBrandMark(
        in cg: CGContext,
        footerRect: CGRect,
        shortEdge: CGFloat,
        isLight: Bool,
        shadow: NSShadow?
    ) {
        let fontSize = max(9.5, shortEdge * 0.0145)
        let iconSize = fontSize * 1.1
        let gap = fontSize * 0.35

        let font = UIFont.systemFont(ofSize: fontSize, weight: .semibold)
        let color: UIColor = isLight
            ? UIColor(red: 0.50, green: 0.50, blue: 0.54, alpha: 0.82)
            : UIColor.white.withAlphaComponent(0.46)

        var attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: color,
            .kern: fontSize * 0.14
        ]
        if let shadow { attrs[.shadow] = shadow }

        let label = "RAWDIRECT" as NSString
        let textSize = label.size(withAttributes: attrs)
        let totalW = iconSize + gap + textSize.width
        let startX = footerRect.midX - totalW * 0.5
        let markCenterY = footerRect.maxY - footerRect.height * 0.18

        let iconRect = CGRect(
            x: startX,
            y: markCenterY - iconSize * 0.5,
            width: iconSize,
            height: iconSize
        )
        if let logo = UIImage(named: "BrandLogo") {
            let clip = UIBezierPath(roundedRect: iconRect, cornerRadius: iconSize * 0.22)
            cg.saveGState()
            clip.addClip()
            logo.draw(in: iconRect, blendMode: .normal, alpha: isLight ? 0.78 : 0.65)
            cg.restoreGState()
        }

        label.draw(
            at: CGPoint(x: iconRect.maxX + gap, y: markCenterY - textSize.height * 0.5),
            withAttributes: attrs
        )
    }

    private static func makeBlurredBackground(from cgImage: CGImage, targetSize: CGSize) -> CGImage? {
        // Downsample before heavy Gaussian blur so even 60MP exports render in <0.1s with silky bokeh!
        let maxBlurDim: CGFloat = 600
        let scale = min(1.0, maxBlurDim / max(targetSize.width, targetSize.height))
        let smallW = max(64, (targetSize.width * scale).rounded())
        let smallH = max(64, (targetSize.height * scale).rounded())

        let ci = CIImage(cgImage: cgImage)
        let sx = smallW / max(1, ci.extent.width)
        let sy = smallH / max(1, ci.extent.height)
        let fillScale = max(sx, sy)

        let scaled = ci.transformed(by: CGAffineTransform(scaleX: fillScale, y: fillScale))
        let cropRect = CGRect(
            x: scaled.extent.midX - smallW * 0.5,
            y: scaled.extent.midY - smallH * 0.5,
            width: smallW,
            height: smallH
        )
        let clamped = scaled.clampedToExtent()
        let blur = CIFilter.gaussianBlur()
        blur.inputImage = clamped
        blur.radius = Float(min(smallW, smallH) * 0.065)

        guard let output = blur.outputImage?.cropped(to: cropRect) else { return nil }
        return sharedCIContext.createCGImage(output, from: cropRect)
    }

    private static func formatCleanDate(_ raw: String?) -> String? {
        guard let raw, !raw.isEmpty else { return nil }
        // EXIF format is usually "2026:12:08 01:15:22" -> "2026.12.08"
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = trimmed.split(separator: " ")
        if let datePart = parts.first {
            return datePart.replacingOccurrences(of: ":", with: ".")
        }
        return trimmed
    }
}
