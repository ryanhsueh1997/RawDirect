#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation

// RawDirect — App Store 6.7"/6.9" (1290 x 2796) Studio Screenshot Composer
// Renders pixel-accurate RawDirect UI inside a sleek Titanium iPhone 15 Pro bezel
// with authentic Apple SF Symbols, PingFang TC / SF Pro typography, and optional custom photos.

let W: CGFloat = 1290
let H: CGFloat = 2796

let outputDir = "/Users/xueminhao/gemini/AppStoreAssets/screenshots_zh"
let logoPath = "/Users/xueminhao/gemini/Resources/Assets.xcassets/BrandLogo.imageset/BrandLogo.png"
let samplesDir = "/Users/xueminhao/gemini/AppStoreAssets/samples"

// Auto-discover any real user photos placed in AppStoreAssets/samples/
let samplePhotos: [String] = {
    let fm = FileManager.default
    try? fm.createDirectory(atPath: samplesDir, withIntermediateDirectories: true)
    let exts = Set(["jpg", "jpeg", "png", "heic", "webp"])
    let files = (try? fm.contentsOfDirectory(atPath: samplesDir)) ?? []
    return files
        .filter { exts.contains(URL(fileURLWithPath: $0).pathExtension.lowercased()) }
        .sorted()
        .map { "\(samplesDir)/\($0)" }
}()

func samplePhoto(at index: Int) -> String? {
    guard !samplePhotos.isEmpty else { return nil }
    return samplePhotos[index % samplePhotos.count]
}

// Brand Palette (Exact match to RawDirect SwiftUI code)
let bgDark = NSColor(srgbRed: 0.035, green: 0.035, blue: 0.043, alpha: 1)
let dockBg = NSColor(srgbRed: 0.06, green: 0.06, blue: 0.07, alpha: 1)
let accentAmber = NSColor(srgbRed: 0.95, green: 0.72, blue: 0.30, alpha: 1)
let ivoryWhite = NSColor(srgbRed: 0.96, green: 0.95, blue: 0.93, alpha: 1)
let rubyMask = NSColor(srgbRed: 1.0, green: 0.24, blue: 0.28, alpha: 0.42)
let greenLED = NSColor(srgbRed: 0.20, green: 0.85, blue: 0.42, alpha: 1)

func makeContext() -> (NSBitmapImageRep, CGContext) {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: Int(W),
        pixelsHigh: Int(H),
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    let rawCtx = NSGraphicsContext(bitmapImageRep: rep)!
    let cg = rawCtx.cgContext
    // Flip to top-left origin and wrap in a flipped NSGraphicsContext so NSString & NSImage render upright!
    cg.translateBy(x: 0, y: H)
    cg.scaleBy(x: 1, y: -1)
    let flippedCtx = NSGraphicsContext(cgContext: cg, flipped: true)
    NSGraphicsContext.current = flippedCtx
    return (rep, cg)
}

func savePNG(_ rep: NSBitmapImageRep, to path: String) {
    if let data = rep.representation(using: .png, properties: [:]) {
        try? data.write(to: URL(fileURLWithPath: path))
        print("Saved:", path)
    }
}

func drawRoundedRect(_ cg: CGContext, rect: CGRect, radius: CGFloat, fill: NSColor? = nil, stroke: NSColor? = nil, lineWidth: CGFloat = 1) {
    let path = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
    if let fill {
        cg.saveGState()
        cg.setFillColor(fill.cgColor)
        cg.addPath(path)
        cg.fillPath()
        cg.restoreGState()
    }
    if let stroke {
        cg.saveGState()
        cg.setStrokeColor(stroke.cgColor)
        cg.setLineWidth(lineWidth)
        cg.addPath(path)
        cg.strokePath()
        cg.restoreGState()
    }
}

func drawText(_ str: String, in rect: CGRect, font: NSFont, color: NSColor, align: NSTextAlignment = .left, lineSpacing: CGFloat = 4) {
    let style = NSMutableParagraphStyle()
    style.alignment = align
    style.lineSpacing = lineSpacing
    let attrs: [NSAttributedString.Key: Any] = [
        .font: font,
        .foregroundColor: color,
        .paragraphStyle: style
    ]
    NSString(string: str).draw(with: rect, options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: attrs)
}

func drawSymbol(_ name: String, in rect: CGRect, color: NSColor, weight: NSFont.Weight = .semibold) {
    let config = NSImage.SymbolConfiguration(pointSize: min(rect.width, rect.height) * 0.85, weight: weight)
    guard let img = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(config) else { return }
    let tinted = NSImage(size: img.size)
    tinted.lockFocus()
    color.set()
    let imageRect = NSRect(origin: .zero, size: img.size)
    img.draw(in: imageRect)
    imageRect.fill(using: .sourceAtop)
    tinted.unlockFocus()

    let aspect = img.size.width / max(1, img.size.height)
    var target = rect
    if aspect > 1 {
        let h = rect.width / aspect
        target = CGRect(x: rect.minX, y: rect.midY - h / 2, width: rect.width, height: h)
    } else {
        let w = rect.height * aspect
        target = CGRect(x: rect.midX - w / 2, y: rect.minY, width: w, height: rect.height)
    }
    tinted.draw(in: target, from: .zero, operation: .sourceOver, fraction: 1.0, respectFlipped: true, hints: nil)
}

func drawBackdrop(_ cg: CGContext, accentGlow: NSColor) {
    // Rich dark studio background
    let bgGrad = CGGradient(
        colorsSpace: CGColorSpaceCreateDeviceRGB(),
        colors: [
            NSColor(srgbRed: 0.055, green: 0.055, blue: 0.072, alpha: 1).cgColor,
            NSColor(srgbRed: 0.020, green: 0.020, blue: 0.026, alpha: 1).cgColor
        ] as CFArray,
        locations: [0, 1]
    )!
    cg.drawLinearGradient(bgGrad, start: CGPoint(x: W / 2, y: 0), end: CGPoint(x: W / 2, y: H), options: [])

    // Subtle studio rim glow behind headline & device
    let glowGrad = CGGradient(
        colorsSpace: CGColorSpaceCreateDeviceRGB(),
        colors: [
            accentGlow.withAlphaComponent(0.22).cgColor,
            accentGlow.withAlphaComponent(0.0).cgColor
        ] as CFArray,
        locations: [0, 1]
    )!
    cg.drawRadialGradient(
        glowGrad,
        startCenter: CGPoint(x: W * 0.5, y: H * 0.22),
        startRadius: 40,
        endCenter: CGPoint(x: W * 0.5, y: H * 0.22),
        endRadius: 820,
        options: []
    )
}

func drawHeader(_ cg: CGContext, tag: String, title: String, subtitle: String) {
    // Pill Tag
    let tagW: CGFloat = 420
    let tagRect = CGRect(x: (W - tagW) / 2, y: 120, width: tagW, height: 56)
    drawRoundedRect(cg, rect: tagRect, radius: 28, fill: accentAmber.withAlphaComponent(0.14), stroke: accentAmber.withAlphaComponent(0.45), lineWidth: 2)
    drawText(tag, in: CGRect(x: tagRect.minX, y: tagRect.minY + 12, width: tagW, height: 38),
             font: NSFont(name: "PingFangTC-Semibold", size: 28) ?? .boldSystemFont(ofSize: 28),
             color: accentAmber, align: .center)

    // Bold Editorial Headline
    drawText(title, in: CGRect(x: 70, y: 205, width: W - 140, height: 220),
             font: NSFont(name: "PingFangTC-Semibold", size: 78) ?? .boldSystemFont(ofSize: 78),
             color: ivoryWhite, align: .center, lineSpacing: 12)

    // Subtitle
    drawText(subtitle, in: CGRect(x: 90, y: 425, width: W - 180, height: 110),
             font: NSFont(name: "PingFangTC-Regular", size: 36) ?? .systemFont(ofSize: 36),
             color: NSColor.white.withAlphaComponent(0.65), align: .center, lineSpacing: 8)
}

// Draws sleek Titanium iPhone 15 Pro bezel and returns inner screen rect
func drawIPhoneFrame(_ cg: CGContext, yTop: CGFloat = 575) -> CGRect {
    let phoneW: CGFloat = 1040
    let phoneH: CGFloat = 2130
    let phoneX = (W - phoneW) / 2
    let outerRect = CGRect(x: phoneX, y: yTop, width: phoneW, height: phoneH)

    // Soft ambient shadow
    cg.saveGState()
    cg.setShadow(offset: CGSize(width: 0, height: 30), blur: 70, color: NSColor.black.withAlphaComponent(0.85).cgColor)
    drawRoundedRect(cg, rect: outerRect, radius: 132, fill: NSColor(srgbRed: 0.16, green: 0.16, blue: 0.18, alpha: 1))
    cg.restoreGState()

    // Titanium Metallic Rim
    drawRoundedRect(cg, rect: outerRect, radius: 132,
                    fill: NSColor(srgbRed: 0.14, green: 0.14, blue: 0.155, alpha: 1),
                    stroke: NSColor.white.withAlphaComponent(0.28), lineWidth: 4)

    // Inner Black Bezel
    let bezelRect = outerRect.insetBy(dx: 14, dy: 14)
    drawRoundedRect(cg, rect: bezelRect, radius: 118, fill: .black)

    // Screen Rect
    let screenRect = outerRect.insetBy(dx: 30, dy: 30)
    return screenRect
}

func drawStatusBarAndIsland(_ cg: CGContext, in screen: CGRect) {
    // Dynamic Island
    let islandW: CGFloat = 246
    let islandH: CGFloat = 68
    let island = CGRect(x: screen.midX - islandW / 2, y: screen.minY + 24, width: islandW, height: islandH)
    drawRoundedRect(cg, rect: island, radius: 34, fill: .black)
    // Camera lens reflection
    let lens = CGRect(x: island.maxX - 52, y: island.midY - 12, width: 24, height: 24)
    drawRoundedRect(cg, rect: lens, radius: 12, fill: NSColor(srgbRed: 0.08, green: 0.12, blue: 0.22, alpha: 1), stroke: NSColor.white.withAlphaComponent(0.12), lineWidth: 1.5)

    // Time
    drawText("9:41", in: CGRect(x: screen.minX + 54, y: screen.minY + 34, width: 140, height: 42),
             font: .systemFont(ofSize: 33, weight: .semibold), color: .white, align: .left)

    // Signal / Wi-Fi / Battery
    drawSymbol("cellularbars", in: CGRect(x: screen.maxX - 196, y: screen.minY + 40, width: 38, height: 30), color: .white)
    drawSymbol("wifi", in: CGRect(x: screen.maxX - 148, y: screen.minY + 40, width: 38, height: 30), color: .white)
    drawSymbol("battery.100", in: CGRect(x: screen.maxX - 98, y: screen.minY + 38, width: 52, height: 34), color: .white)
}

func drawHomeIndicator(_ cg: CGContext, in screen: CGRect) {
    let barW: CGFloat = 310
    let bar = CGRect(x: screen.midX - barW / 2, y: screen.maxY - 26, width: barW, height: 10)
    drawRoundedRect(cg, rect: bar, radius: 5, fill: NSColor.white.withAlphaComponent(0.8))
}

// Procedural high-aesthetic photographic scenes (used if custom sample photo not present)
func drawCinematicPhoto(_ cg: CGContext, in rect: CGRect, style: Int, customImagePath: String? = nil) {
    cg.saveGState()
    cg.clip(to: rect)

    if let path = customImagePath, FileManager.default.fileExists(atPath: path), let img = NSImage(contentsOfFile: path) {
        let imgAspect = img.size.width / max(1, img.size.height)
        let rectAspect = rect.width / max(1, rect.height)
        var drawRect = rect
        if imgAspect > rectAspect {
            let newW = rect.height * imgAspect
            drawRect = CGRect(x: rect.midX - newW / 2, y: rect.minY, width: newW, height: rect.height)
        } else {
            let newH = rect.width / imgAspect
            drawRect = CGRect(x: rect.minX, y: rect.midY - newH / 2, width: rect.width, height: newH)
        }
        img.draw(in: drawRect, from: .zero, operation: .sourceOver, fraction: 1.0, respectFlipped: true, hints: nil)
        cg.restoreGState()
        return
    }

    if style == 0 {
        // Golden Hour Alpine Sunset + Lake Reflection
        let sky = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [
            NSColor(srgbRed: 0.08, green: 0.14, blue: 0.28, alpha: 1).cgColor,
            NSColor(srgbRed: 0.34, green: 0.22, blue: 0.32, alpha: 1).cgColor,
            NSColor(srgbRed: 0.88, green: 0.48, blue: 0.22, alpha: 1).cgColor,
            NSColor(srgbRed: 0.98, green: 0.78, blue: 0.42, alpha: 1).cgColor
        ] as CFArray, locations: [0.0, 0.38, 0.72, 1.0])!
        cg.drawLinearGradient(sky, start: CGPoint(x: rect.midX, y: rect.minY), end: CGPoint(x: rect.midX, y: rect.minY + rect.height * 0.62), options: [])

        // Glowing Sun
        let sunCenter = CGPoint(x: rect.minX + rect.width * 0.62, y: rect.minY + rect.height * 0.50)
        let sun = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [
            NSColor(srgbRed: 1.0, green: 0.96, blue: 0.82, alpha: 0.95).cgColor,
            NSColor(srgbRed: 1.0, green: 0.68, blue: 0.28, alpha: 0.45).cgColor,
            NSColor(srgbRed: 1.0, green: 0.45, blue: 0.15, alpha: 0.0).cgColor
        ] as CFArray, locations: [0.0, 0.35, 1.0])!
        cg.drawRadialGradient(sun, startCenter: sunCenter, startRadius: 10, endCenter: sunCenter, endRadius: rect.width * 0.48, options: [])

        // Distant mountain range
        let farMtn = CGMutablePath()
        let horizonY = rect.minY + rect.height * 0.60
        farMtn.move(to: CGPoint(x: rect.minX, y: horizonY))
        farMtn.addLine(to: CGPoint(x: rect.minX + rect.width * 0.18, y: rect.minY + rect.height * 0.40))
        farMtn.addLine(to: CGPoint(x: rect.minX + rect.width * 0.35, y: rect.minY + rect.height * 0.49))
        farMtn.addLine(to: CGPoint(x: rect.minX + rect.width * 0.54, y: rect.minY + rect.height * 0.36))
        farMtn.addLine(to: CGPoint(x: rect.minX + rect.width * 0.78, y: rect.minY + rect.height * 0.46))
        farMtn.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + rect.height * 0.38))
        farMtn.addLine(to: CGPoint(x: rect.maxX, y: horizonY))
        farMtn.closeSubpath()
        cg.setFillColor(NSColor(srgbRed: 0.14, green: 0.12, blue: 0.19, alpha: 0.92).cgColor)
        cg.addPath(farMtn)
        cg.fillPath()

        // Foreground silhouette ridge
        let nearMtn = CGMutablePath()
        nearMtn.move(to: CGPoint(x: rect.minX, y: horizonY))
        nearMtn.addLine(to: CGPoint(x: rect.minX + rect.width * 0.28, y: rect.minY + rect.height * 0.48))
        nearMtn.addLine(to: CGPoint(x: rect.minX + rect.width * 0.48, y: rect.minY + rect.height * 0.57))
        nearMtn.addLine(to: CGPoint(x: rect.minX + rect.width * 0.85, y: rect.minY + rect.height * 0.50))
        nearMtn.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + rect.height * 0.54))
        nearMtn.addLine(to: CGPoint(x: rect.maxX, y: horizonY))
        nearMtn.closeSubpath()
        cg.setFillColor(NSColor(srgbRed: 0.06, green: 0.06, blue: 0.09, alpha: 1.0).cgColor)
        cg.addPath(nearMtn)
        cg.fillPath()

        // Calm Lake Reflection
        let lake = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [
            NSColor(srgbRed: 0.24, green: 0.16, blue: 0.20, alpha: 1).cgColor,
            NSColor(srgbRed: 0.10, green: 0.12, blue: 0.19, alpha: 1).cgColor,
            NSColor(srgbRed: 0.04, green: 0.05, blue: 0.08, alpha: 1).cgColor
        ] as CFArray, locations: [0, 0.5, 1])!
        cg.drawLinearGradient(lake, start: CGPoint(x: rect.midX, y: horizonY), end: CGPoint(x: rect.midX, y: rect.maxY), options: [])

        // Shimmering water reflection streaks
        for i in 0..<24 {
            let y = horizonY + CGFloat(i) * (rect.height * 0.38 / 24.0) + 6
            let w = rect.width * (0.28 - CGFloat(i) * 0.008)
            let alpha = max(0.06, 0.42 - CGFloat(i) * 0.015)
            drawRoundedRect(cg, rect: CGRect(x: sunCenter.x - w / 2, y: y, width: w, height: 4), radius: 2,
                            fill: NSColor(srgbRed: 1.0, green: 0.78, blue: 0.42, alpha: alpha))
        }
    } else if style == 1 {
        // Editorial Neon Dusk Portrait Bokeh Scene
        let bg = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [
            NSColor(srgbRed: 0.06, green: 0.10, blue: 0.22, alpha: 1).cgColor,
            NSColor(srgbRed: 0.14, green: 0.09, blue: 0.20, alpha: 1).cgColor,
            NSColor(srgbRed: 0.05, green: 0.05, blue: 0.09, alpha: 1).cgColor
        ] as CFArray, locations: [0, 0.5, 1])!
        cg.drawLinearGradient(bg, start: CGPoint(x: rect.minX, y: rect.minY), end: CGPoint(x: rect.maxX, y: rect.maxY), options: [])

        // Warm & Cyan Street Bokeh Lights
        let bokehs: [(CGFloat, CGFloat, CGFloat, NSColor)] = [
            (0.18, 0.22, 95, NSColor(srgbRed: 1.0, green: 0.65, blue: 0.25, alpha: 0.42)),
            (0.82, 0.18, 120, NSColor(srgbRed: 0.22, green: 0.78, blue: 0.96, alpha: 0.35)),
            (0.75, 0.42, 80, NSColor(srgbRed: 1.0, green: 0.42, blue: 0.36, alpha: 0.38)),
            (0.24, 0.48, 110, NSColor(srgbRed: 0.98, green: 0.80, blue: 0.35, alpha: 0.34)),
            (0.88, 0.62, 90, NSColor(srgbRed: 0.30, green: 0.65, blue: 1.0, alpha: 0.30)),
            (0.12, 0.72, 70, NSColor(srgbRed: 1.0, green: 0.55, blue: 0.28, alpha: 0.32))
        ]
        for (px, py, r, col) in bokehs {
            let c = CGPoint(x: rect.minX + rect.width * px, y: rect.minY + rect.height * py)
            let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [col.cgColor, col.withAlphaComponent(0).cgColor] as CFArray, locations: [0, 1])!
            cg.drawRadialGradient(g, startCenter: c, startRadius: 0, endCenter: c, endRadius: r, options: [])
        }

        // Stylized editorial silhouette subject (head + shoulders in rim light)
        let cx = rect.midX
        let headY = rect.minY + rect.height * 0.37
        let headR = rect.width * 0.135
        let bodyPath = CGMutablePath()
        bodyPath.addEllipse(in: CGRect(x: cx - headR, y: headY - headR, width: headR * 2, height: headR * 2.15))
        bodyPath.addRoundedRect(in: CGRect(x: cx - headR * 2.2, y: headY + headR * 1.15, width: headR * 4.4, height: rect.height * 0.55), cornerWidth: headR * 1.6, cornerHeight: headR * 1.6)
        cg.setFillColor(NSColor(srgbRed: 0.14, green: 0.12, blue: 0.15, alpha: 1).cgColor)
        cg.addPath(bodyPath)
        cg.fillPath()
        cg.setStrokeColor(NSColor(srgbRed: 1.0, green: 0.76, blue: 0.42, alpha: 0.65).cgColor)
        cg.setLineWidth(5)
        cg.addPath(bodyPath)
        cg.strokePath()
    } else {
        // Blue Hour Architecture / Kyoto Street Mood
        let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [
            NSColor(srgbRed: 0.07, green: 0.16, blue: 0.30, alpha: 1).cgColor,
            NSColor(srgbRed: 0.14, green: 0.25, blue: 0.38, alpha: 1).cgColor,
            NSColor(srgbRed: 0.08, green: 0.10, blue: 0.14, alpha: 1).cgColor
        ] as CFArray, locations: [0, 0.55, 1])!
        cg.drawLinearGradient(grad, start: CGPoint(x: rect.minX, y: rect.minY), end: CGPoint(x: rect.maxX, y: rect.maxY), options: [])
        let glowC = CGPoint(x: rect.midX, y: rect.minY + rect.height * 0.62)
        let lantern = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [
            NSColor(srgbRed: 1.0, green: 0.64, blue: 0.22, alpha: 0.72).cgColor,
            NSColor(srgbRed: 1.0, green: 0.45, blue: 0.15, alpha: 0.0).cgColor
        ] as CFArray, locations: [0, 1])!
        cg.drawRadialGradient(lantern, startCenter: glowC, startRadius: 0, endCenter: glowC, endRadius: rect.width * 0.55, options: [])
    }

    cg.restoreGState()
}

// MARK: - Slide 1 (HERO COVER): Pro RAW Color Grading + Before/After Split + 3 Sources (SD / Camera / Photo Library)
func renderSlide1() {
    let (rep, cg) = makeContext()
    drawBackdrop(cg, accentGlow: accentAmber)

    // Bold Editorial Hero Headline
    drawText("專業 RAW 調色修圖", in: CGRect(x: 60, y: 120, width: W - 120, height: 110),
             font: NSFont(name: "PingFangTC-Semibold", size: 84) ?? .boldSystemFont(ofSize: 84),
             color: ivoryWhite, align: .center)

    // 3-Source Superpower Pills: SD 記憶卡 • USB-C 相機 • 手機相簿
    let sources: [(String, String)] = [
        ("sdcard.fill", "SD 記憶卡"),
        ("camera.fill", "USB-C 相機"),
        ("photo.on.rectangle.angled", "手機相簿")
    ]
    let pillW: CGFloat = 292
    let pillGap: CGFloat = 22
    let totalW = pillW * 3 + pillGap * 2
    var px = (W - totalW) / 2
    let py: CGFloat = 252
    for s in sources {
        let r = CGRect(x: px, y: py, width: pillW, height: 60)
        drawRoundedRect(cg, rect: r, radius: 30, fill: accentAmber.withAlphaComponent(0.14), stroke: accentAmber.withAlphaComponent(0.5), lineWidth: 2)
        drawSymbol(s.0, in: CGRect(x: r.minX + 26, y: r.midY - 15, width: 30, height: 30), color: accentAmber)
        drawText(s.1, in: CGRect(x: r.minX + 66, y: r.minY + 13, width: pillW - 76, height: 36),
                 font: NSFont(name: "PingFangTC-Semibold", size: 27) ?? .boldSystemFont(ofSize: 27), color: ivoryWhite)
        px += pillW + pillGap
    }

    drawText("插卡即修、不佔手機空間・高光暗部細節完整保留", in: CGRect(x: 80, y: 348, width: W - 160, height: 56),
             font: NSFont(name: "PingFangTC-Regular", size: 35) ?? .systemFont(ofSize: 35),
             color: NSColor.white.withAlphaComponent(0.68), align: .center)

    let screen = drawIPhoneFrame(cg, yTop: 460)
    cg.saveGState()
    cg.addPath(CGPath(roundedRect: screen, cornerWidth: 104, cornerHeight: 104, transform: nil))
    cg.clip()

    cg.setFillColor(NSColor.black.cgColor)
    cg.fill(screen)
    drawStatusBarAndIsland(cg, in: screen)

    let (canvas, panel) = drawEditorChrome(cg, in: screen, fileName: "DSC04821.ARW", exif: "f/2.0 1/250s ISO 100", activeTab: 2)

    // Full Photo with Lightroom-style Before / After Split Line
    drawCinematicPhoto(cg, in: canvas, style: 0, customImagePath: samplePhoto(at: 0))

    // Left half desaturated/flat RAW "原圖" preview overlay
    let splitX = canvas.midX
    let leftHalf = CGRect(x: canvas.minX, y: canvas.minY, width: splitX - canvas.minX, height: canvas.height)
    cg.setFillColor(NSColor(srgbRed: 0.16, green: 0.17, blue: 0.19, alpha: 0.42).cgColor)
    cg.fill(leftHalf)

    // Vertical Before/After Divider Line + Handle
    cg.setStrokeColor(NSColor.white.withAlphaComponent(0.92).cgColor)
    cg.setLineWidth(3.5)
    cg.move(to: CGPoint(x: splitX, y: canvas.minY))
    cg.addLine(to: CGPoint(x: splitX, y: canvas.maxY))
    cg.strokePath()
    drawRoundedRect(cg, rect: CGRect(x: splitX - 28, y: canvas.midY - 28, width: 56, height: 56),
                    radius: 28, fill: NSColor.black.withAlphaComponent(0.75), stroke: .white, lineWidth: 3)
    drawSymbol("arrow.left.and.right", in: CGRect(x: splitX - 15, y: canvas.midY - 12, width: 30, height: 24), color: .white)

    // Before / After Labels
    let beforePill = CGRect(x: canvas.minX + 26, y: canvas.minY + 24, width: 122, height: 44)
    drawRoundedRect(cg, rect: beforePill, radius: 22, fill: NSColor.black.withAlphaComponent(0.6), stroke: NSColor.white.withAlphaComponent(0.22), lineWidth: 1.5)
    drawText("RAW 原圖", in: CGRect(x: beforePill.minX, y: beforePill.minY + 8, width: beforePill.width, height: 28),
             font: NSFont(name: "PingFangTC-Semibold", size: 20) ?? .boldSystemFont(ofSize: 20), color: NSColor.white.withAlphaComponent(0.85), align: .center)

    let afterPill = CGRect(x: canvas.maxX - 148, y: canvas.minY + 24, width: 122, height: 44)
    drawRoundedRect(cg, rect: afterPill, radius: 22, fill: accentAmber.withAlphaComponent(0.92))
    drawText("調色成品", in: CGRect(x: afterPill.minX, y: afterPill.minY + 8, width: afterPill.width, height: 28),
             font: NSFont(name: "PingFangTC-Semibold", size: 20) ?? .boldSystemFont(ofSize: 20), color: .black, align: .center)

    // Pro Light Sliders in Dock
    let r1Y = panel.minY + 24
    drawRoundedRect(cg, rect: CGRect(x: panel.minX + 38, y: r1Y, width: 120, height: 46), radius: 23, fill: ivoryWhite)
    drawText("基本", in: CGRect(x: panel.minX + 38, y: r1Y + 8, width: 120, height: 30),
             font: NSFont(name: "PingFangTC-Semibold", size: 23) ?? .boldSystemFont(ofSize: 23), color: .black, align: .center)
    drawRoundedRect(cg, rect: CGRect(x: panel.minX + 172, y: r1Y, width: 146, height: 46), radius: 23, fill: NSColor.white.withAlphaComponent(0.08))
    drawText("色調曲線", in: CGRect(x: panel.minX + 172, y: r1Y + 8, width: 146, height: 30),
             font: NSFont(name: "PingFangTC-Medium", size: 23) ?? .systemFont(ofSize: 23), color: NSColor.white.withAlphaComponent(0.75), align: .center)

    let sX = panel.minX + 38
    let sW = panel.width - 76
    drawSliderRow(cg, rect: CGRect(x: sX, y: r1Y + 74, width: sW, height: 68), title: "曝光", valueText: "+0.45", progress: 0.61)
    drawSliderRow(cg, rect: CGRect(x: sX, y: r1Y + 156, width: sW, height: 68), title: "高光", valueText: "-74", progress: 0.13)
    drawSliderRow(cg, rect: CGRect(x: sX, y: r1Y + 238, width: sW, height: 68), title: "陰影", valueText: "+52", progress: 0.76)
    drawSliderRow(cg, rect: CGRect(x: sX, y: r1Y + 320, width: sW, height: 68), title: "色溫", valueText: "+18", progress: 0.59)

    drawHomeIndicator(cg, in: screen)
    cg.restoreGState()

    savePNG(rep, to: "\(outputDir)/01_hero_raw_editor.png")
}

// MARK: - Slide 2: Zero-Copy SD Card + USB-C Camera + Photo Library All-in-One
func renderSlide2Home() {
    let (rep, cg) = makeContext()
    drawBackdrop(cg, accentGlow: greenLED)
    drawHeader(
        cg,
        tag: "記憶卡・相機・相簿三合一",
        title: "插卡即看 RAW",
        subtitle: "0 MB 佔用手機容量，直接淘汰記憶卡廢片"
    )

    let screen = drawIPhoneFrame(cg)
    cg.saveGState()
    cg.addPath(CGPath(roundedRect: screen, cornerWidth: 104, cornerHeight: 104, transform: nil))
    cg.clip()

    // Pure Black App Background
    cg.setFillColor(NSColor.black.cgColor)
    cg.fill(screen)
    drawStatusBarAndIsland(cg, in: screen)

    // Brand Header (BrandLogo + RawDirect + PRO)
    let headerY = screen.minY + 126
    if let logo = NSImage(contentsOfFile: logoPath) {
        let logoRect = CGRect(x: screen.minX + 42, y: headerY, width: 72, height: 72)
        cg.saveGState()
        cg.addPath(CGPath(roundedRect: logoRect, cornerWidth: 18, cornerHeight: 18, transform: nil))
        cg.clip()
        logo.draw(in: logoRect, from: .zero, operation: .sourceOver, fraction: 1.0, respectFlipped: true, hints: nil)
        cg.restoreGState()
    }
    drawText("RawDirect", in: CGRect(x: screen.minX + 132, y: headerY + 10, width: 320, height: 56),
             font: .systemFont(ofSize: 44, weight: .bold), color: ivoryWhite)

    // Hero SD Card / Camera Connected Card
    let heroRect = CGRect(x: screen.minX + 40, y: headerY + 112, width: screen.width - 80, height: 420)
    drawRoundedRect(cg, rect: heroRect, radius: 42,
                    fill: NSColor(srgbRed: 0.09, green: 0.09, blue: 0.11, alpha: 1),
                    stroke: greenLED.withAlphaComponent(0.45), lineWidth: 2.5)

    // Live Green LED Pill
    let ledPill = CGRect(x: heroRect.minX + 36, y: heroRect.minY + 34, width: 280, height: 48)
    drawRoundedRect(cg, rect: ledPill, radius: 24, fill: greenLED.withAlphaComponent(0.16))
    drawRoundedRect(cg, rect: CGRect(x: ledPill.minX + 20, y: ledPill.midY - 8, width: 16, height: 16), radius: 8, fill: greenLED)
    drawText("已連線・USB-C", in: CGRect(x: ledPill.minX + 48, y: ledPill.minY + 9, width: 220, height: 32),
             font: NSFont(name: "PingFangTC-Semibold", size: 24) ?? .boldSystemFont(ofSize: 24), color: greenLED)

    // SD Card Icon + Title
    drawSymbol("sdcard.fill", in: CGRect(x: heroRect.maxX - 130, y: heroRect.minY + 34, width: 76, height: 76), color: accentAmber)
    drawText("SONY_A7RV_SD", in: CGRect(x: heroRect.minX + 36, y: heroRect.minY + 108, width: 650, height: 54),
             font: .systemFont(ofSize: 42, weight: .bold), color: .white)
    drawText("412 張 RAW・不佔用手機空間直接讀取與刪除", in: CGRect(x: heroRect.minX + 36, y: heroRect.minY + 168, width: 760, height: 40),
             font: NSFont(name: "PingFangTC-Regular", size: 26) ?? .systemFont(ofSize: 26), color: NSColor.white.withAlphaComponent(0.58))

    // Primary Ivory CTA Button
    let ctaRect = CGRect(x: heroRect.minX + 36, y: heroRect.maxY - 122, width: heroRect.width - 72, height: 84)
    drawRoundedRect(cg, rect: ctaRect, radius: 42, fill: ivoryWhite)
    drawText("直接瀏覽記憶卡相片  →", in: CGRect(x: ctaRect.minX, y: ctaRect.minY + 21, width: ctaRect.width, height: 44),
             font: NSFont(name: "PingFangTC-Semibold", size: 30) ?? .boldSystemFont(ofSize: 30), color: .black, align: .center)

    // Section: 最近匯出成品
    let recentY = heroRect.maxY + 46
    drawText("最近匯出成品", in: CGRect(x: screen.minX + 44, y: recentY, width: 320, height: 40),
             font: NSFont(name: "PingFangTC-Semibold", size: 29) ?? .boldSystemFont(ofSize: 29), color: .white)
    for i in 0..<4 {
        let thumb = CGRect(x: screen.minX + 44 + CGFloat(i) * 234, y: recentY + 54, width: 214, height: 214)
        cg.saveGState()
        cg.addPath(CGPath(roundedRect: thumb, cornerWidth: 26, cornerHeight: 26, transform: nil))
        cg.clip()
        drawCinematicPhoto(cg, in: thumb, style: i % 3, customImagePath: samplePhoto(at: i))
        cg.restoreGState()
        drawRoundedRect(cg, rect: thumb, radius: 26, stroke: NSColor.white.withAlphaComponent(0.14), lineWidth: 1.5)
    }

    // Section: 手機相簿 (Live 3-column grid)
    let libY = recentY + 306
    drawText("手機相簿", in: CGRect(x: screen.minX + 44, y: libY, width: 220, height: 40),
             font: NSFont(name: "PingFangTC-Semibold", size: 29) ?? .boldSystemFont(ofSize: 29), color: .white)
    drawText("2,846 張", in: CGRect(x: screen.minX + 188, y: libY + 6, width: 180, height: 34),
             font: .monospacedSystemFont(ofSize: 24, weight: .medium), color: NSColor.white.withAlphaComponent(0.45))

    // Filter Pills: 全部 | RAW | JPEG
    let pills = ["全部", "RAW", "JPEG"]
    for (idx, p) in pills.enumerated() {
        let pr = CGRect(x: screen.maxX - 360 + CGFloat(idx) * 110, y: libY - 2, width: 98, height: 44)
        drawRoundedRect(cg, rect: pr, radius: 22, fill: idx == 0 ? ivoryWhite : NSColor.white.withAlphaComponent(0.1))
        drawText(p, in: CGRect(x: pr.minX, y: pr.minY + 8, width: pr.width, height: 30),
                 font: NSFont(name: "PingFangTC-Semibold", size: 22) ?? .boldSystemFont(ofSize: 22),
                 color: idx == 0 ? .black : NSColor.white.withAlphaComponent(0.75), align: .center)
    }

    // 3x2 Photo Grid
    let cellGap: CGFloat = 6
    let cellW = (screen.width - cellGap * 2) / 3
    for row in 0..<2 {
        for col in 0..<3 {
            let cell = CGRect(
                x: screen.minX + CGFloat(col) * (cellW + cellGap),
                y: libY + 62 + CGFloat(row) * (cellW + cellGap),
                width: cellW,
                height: cellW
            )
            drawCinematicPhoto(cg, in: cell, style: (row * 3 + col) % 3, customImagePath: samplePhoto(at: row * 3 + col))
            if (row + col) % 2 == 0 {
                let badge = CGRect(x: cell.minX + 14, y: cell.minY + 14, width: 78, height: 30)
                drawRoundedRect(cg, rect: badge, radius: 8, fill: NSColor.black.withAlphaComponent(0.62))
                drawText("ARW", in: CGRect(x: badge.minX, y: badge.minY + 4, width: badge.width, height: 24),
                         font: .monospacedSystemFont(ofSize: 18, weight: .bold), color: accentAmber, align: .center)
            }
        }
    }

    drawHomeIndicator(cg, in: screen)
    cg.restoreGState()

    savePNG(rep, to: "\(outputDir)/02_sdcard_camera_library.png")
}

// Helper for Editor Top Bar + Bottom 5-Tab Bar
func drawEditorChrome(_ cg: CGContext, in screen: CGRect, fileName: String, exif: String, activeTab: Int) -> (CGRect, CGRect) {
    let topY = screen.minY + 114
    // Back circle
    drawRoundedRect(cg, rect: CGRect(x: screen.minX + 32, y: topY, width: 68, height: 68), radius: 34, fill: NSColor.white.withAlphaComponent(0.1))
    drawSymbol("chevron.left", in: CGRect(x: screen.minX + 46, y: topY + 16, width: 38, height: 36), color: .white)

    drawText(fileName, in: CGRect(x: screen.minX + 118, y: topY + 4, width: 340, height: 34),
             font: .systemFont(ofSize: 28, weight: .semibold), color: .white)
    drawText("RAW • \(exif)", in: CGRect(x: screen.minX + 118, y: topY + 40, width: 460, height: 26),
             font: .monospacedSystemFont(ofSize: 20, weight: .semibold), color: accentAmber)

    // Export Ivory Pill
    let expRect = CGRect(x: screen.maxX - 166, y: topY + 4, width: 134, height: 60)
    drawRoundedRect(cg, rect: expRect, radius: 30, fill: ivoryWhite)
    drawText("匯出", in: CGRect(x: expRect.minX, y: expRect.minY + 13, width: expRect.width, height: 36),
             font: NSFont(name: "PingFangTC-Semibold", size: 26) ?? .boldSystemFont(ofSize: 26), color: .black, align: .center)

    // Preview Canvas Rect & Control Dock Rect
    let dockH: CGFloat = 650
    let canvasRect = CGRect(x: screen.minX, y: topY + 86, width: screen.width, height: screen.maxY - dockH - (topY + 86))
    let dockRect = CGRect(x: screen.minX, y: screen.maxY - dockH, width: screen.width, height: dockH)

    // Dock Background
    cg.setFillColor(dockBg.cgColor)
    cg.fill(dockRect)
    cg.setFillColor(NSColor.white.withAlphaComponent(0.12).cgColor)
    cg.fill(CGRect(x: dockRect.minX, y: dockRect.minY, width: dockRect.width, height: 1.5))

    // Bottom Tab Bar (自動 | 裁切 | 光線 | 色彩 | 遮色片 | 效果)
    let tabY = screen.maxY - 148
    cg.setFillColor(NSColor.white.withAlphaComponent(0.1).cgColor)
    cg.fill(CGRect(x: dockRect.minX, y: tabY - 10, width: dockRect.width, height: 1.5))

    let tabs: [(String, String)] = [
        ("wand.and.stars", "自動"),
        ("crop.rotate", "裁切"),
        ("sun.max", "光線"),
        ("paintpalette", "色彩"),
        ("circle.lefthalf.filled", "遮色片"),
        ("sparkles", "效果")
    ]
    let tabW = screen.width / CGFloat(tabs.count)
    for (idx, t) in tabs.enumerated() {
        let isSel = idx == activeTab
        let cx = screen.minX + CGFloat(idx) * tabW + tabW / 2
        drawSymbol(t.0, in: CGRect(x: cx - 22, y: tabY + 8, width: 44, height: 40),
                   color: isSel ? .white : NSColor.white.withAlphaComponent(0.45), weight: isSel ? .semibold : .regular)
        if isSel || idx == 2 || idx == 4 {
            drawRoundedRect(cg, rect: CGRect(x: cx + 22, y: tabY + 6, width: 10, height: 10), radius: 5, fill: accentAmber)
        }
        drawText(t.1, in: CGRect(x: screen.minX + CGFloat(idx) * tabW, y: tabY + 56, width: tabW, height: 30),
                 font: NSFont(name: isSel ? "PingFangTC-Semibold" : "PingFangTC-Regular", size: 22) ?? .systemFont(ofSize: 22),
                 color: isSel ? .white : NSColor.white.withAlphaComponent(0.45), align: .center)
    }

    return (canvasRect, CGRect(x: dockRect.minX, y: dockRect.minY, width: dockRect.width, height: dockH - 160))
}

func drawSliderRow(_ cg: CGContext, rect: CGRect, title: String, valueText: String, progress: CGFloat, accent: NSColor = accentAmber, gradientColors: [NSColor]? = nil) {
    drawText(title, in: CGRect(x: rect.minX, y: rect.minY, width: 220, height: 32),
             font: NSFont(name: "PingFangTC-Medium", size: 25) ?? .systemFont(ofSize: 25),
             color: NSColor.white.withAlphaComponent(0.85))
    drawText(valueText, in: CGRect(x: rect.maxX - 120, y: rect.minY, width: 120, height: 32),
             font: .monospacedSystemFont(ofSize: 24, weight: .semibold), color: accent, align: .right)

    let trackRect = CGRect(x: rect.minX, y: rect.minY + 42, width: rect.width, height: 12)
    if let gColors = gradientColors {
        cg.saveGState()
        cg.addPath(CGPath(roundedRect: trackRect, cornerWidth: 6, cornerHeight: 6, transform: nil))
        cg.clip()
        let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: gColors.map { $0.cgColor } as CFArray, locations: nil)!
        cg.drawLinearGradient(grad, start: CGPoint(x: trackRect.minX, y: trackRect.midY), end: CGPoint(x: trackRect.maxX, y: trackRect.midY), options: [])
        cg.restoreGState()
    } else {
        drawRoundedRect(cg, rect: trackRect, radius: 6, fill: NSColor.white.withAlphaComponent(0.14))
        let midX = trackRect.midX
        let thumbX = trackRect.minX + trackRect.width * progress
        let fillRect = CGRect(x: min(midX, thumbX), y: trackRect.minY, width: abs(thumbX - midX), height: 12)
        drawRoundedRect(cg, rect: fillRect, radius: 6, fill: accent)
    }

    let thumbX = trackRect.minX + trackRect.width * progress
    drawRoundedRect(cg, rect: CGRect(x: thumbX - 18, y: trackRect.midY - 18, width: 36, height: 36),
                    radius: 18, fill: .white, stroke: NSColor.black.withAlphaComponent(0.35), lineWidth: 2)
}

// MARK: - Slide 2: Multi-Layer Masks (Linear Sky Gradient + AI Subject)
func renderSlide2() {
    let (rep, cg) = makeContext()
    drawBackdrop(cg, accentGlow: NSColor(srgbRed: 1.0, green: 0.34, blue: 0.34, alpha: 1))
    drawHeader(
        cg,
        tag: "最多 8 層圖層疊加",
        title: "專業多重遮色片\n直覺拖曳即時看",
        subtitle: "AI 主體・三線式漸層・橢圓徑向・軟筆刷與一鍵反轉"
    )

    let screen = drawIPhoneFrame(cg)
    cg.saveGState()
    cg.addPath(CGPath(roundedRect: screen, cornerWidth: 104, cornerHeight: 104, transform: nil))
    cg.clip()

    cg.setFillColor(NSColor.black.cgColor)
    cg.fill(screen)
    drawStatusBarAndIsland(cg, in: screen)

    let (canvas, panel) = drawEditorChrome(cg, in: screen, fileName: "DSC04821.ARW", exif: "f/2.8 1/500s ISO 100", activeTab: 4)

    // Draw Landscape Photo + Ruby Linear Mask Overlay + LR 3-Line Interactive Handles
    drawCinematicPhoto(cg, in: canvas, style: 0, customImagePath: samplePhoto(at: 1))

    // Ruby gradient overlay on sky
    let rubyGrad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [
        rubyMask.cgColor,
        rubyMask.withAlphaComponent(0.28).cgColor,
        rubyMask.withAlphaComponent(0.0).cgColor
    ] as CFArray, locations: [0.0, 0.55, 1.0])!
    cg.saveGState()
    cg.clip(to: canvas)
    cg.drawLinearGradient(rubyGrad, start: CGPoint(x: canvas.midX, y: canvas.minY + 120), end: CGPoint(x: canvas.midX, y: canvas.minY + canvas.height * 0.58), options: [.drawsBeforeStartLocation])

    // 3-Line LR Gradient Handles
    let yTop = canvas.minY + canvas.height * 0.22
    let yMid = canvas.minY + canvas.height * 0.40
    let yBot = canvas.minY + canvas.height * 0.58
    cg.setStrokeColor(NSColor.white.withAlphaComponent(0.88).cgColor)
    cg.setLineWidth(3)
    for y in [yTop, yBot] {
        cg.move(to: CGPoint(x: canvas.minX + 40, y: y))
        cg.addLine(to: CGPoint(x: canvas.maxX - 40, y: y))
    }
    cg.strokePath()
    cg.setLineDash(phase: 0, lengths: [12, 10])
    cg.move(to: CGPoint(x: canvas.minX + 40, y: yMid))
    cg.addLine(to: CGPoint(x: canvas.maxX - 40, y: yMid))
    cg.strokePath()
    cg.setLineDash(phase: 0, lengths: [])

    // Center & Edge Drag Pins
    drawRoundedRect(cg, rect: CGRect(x: canvas.midX - 24, y: yMid - 24, width: 48, height: 48), radius: 24, fill: accentAmber, stroke: .white, lineWidth: 4)
    drawRoundedRect(cg, rect: CGRect(x: canvas.midX - 14, y: yTop - 14, width: 28, height: 28), radius: 14, fill: .white)
    drawRoundedRect(cg, rect: CGRect(x: canvas.midX - 14, y: yBot - 14, width: 28, height: 28), radius: 14, fill: .white)
    cg.restoreGState()

    // Multi-Layer Strip Row 1
    let r1Y = panel.minY + 26
    let layers: [(String, String, Bool)] = [
        ("person.fill", "#1", false),
        ("sun.haze", "#2", true),
        ("paintbrush.pointed.fill", "#3", false)
    ]
    var xCursor = panel.minX + 36
    for l in layers {
        let w: CGFloat = 136
        drawRoundedRect(cg, rect: CGRect(x: xCursor, y: r1Y, width: w, height: 54), radius: 27,
                        fill: l.2 ? .white : NSColor.white.withAlphaComponent(0.11))
        drawSymbol(l.0, in: CGRect(x: xCursor + 20, y: r1Y + 13, width: 28, height: 28), color: l.2 ? .black : .white)
        drawText(l.1, in: CGRect(x: xCursor + 56, y: r1Y + 12, width: 64, height: 32),
                 font: .monospacedSystemFont(ofSize: 25, weight: .bold), color: l.2 ? .black : .white)
        xCursor += w + 14
    }
    // + Add Layer pill
    drawRoundedRect(cg, rect: CGRect(x: xCursor, y: r1Y, width: 60, height: 54), radius: 27, fill: accentAmber.withAlphaComponent(0.18))
    drawSymbol("plus", in: CGRect(x: xCursor + 17, y: r1Y + 14, width: 26, height: 26), color: accentAmber, weight: .bold)

    // Right actions: Eye (active red), Checkmark, Trash
    drawRoundedRect(cg, rect: CGRect(x: panel.maxX - 216, y: r1Y, width: 54, height: 54), radius: 27, fill: NSColor.red.withAlphaComponent(0.24))
    drawSymbol("eye.fill", in: CGRect(x: panel.maxX - 203, y: r1Y + 13, width: 28, height: 28), color: NSColor(srgbRed: 1.0, green: 0.36, blue: 0.36, alpha: 1))
    drawRoundedRect(cg, rect: CGRect(x: panel.maxX - 150, y: r1Y, width: 54, height: 54), radius: 27, fill: NSColor.white.withAlphaComponent(0.1))
    drawSymbol("checkmark.circle.fill", in: CGRect(x: panel.maxX - 137, y: r1Y + 13, width: 28, height: 28), color: accentAmber)
    drawRoundedRect(cg, rect: CGRect(x: panel.maxX - 84, y: r1Y, width: 54, height: 54), radius: 27, fill: NSColor.white.withAlphaComponent(0.1))
    drawSymbol("trash", in: CGRect(x: panel.maxX - 71, y: r1Y + 13, width: 26, height: 26), color: NSColor(srgbRed: 1.0, green: 0.42, blue: 0.42, alpha: 1))

    // Row 2: 基本 | 單色微調 + 反轉
    let r2Y = r1Y + 74
    drawRoundedRect(cg, rect: CGRect(x: panel.minX + 36, y: r2Y, width: 108, height: 48), radius: 24, fill: ivoryWhite)
    drawText("基本", in: CGRect(x: panel.minX + 36, y: r2Y + 9, width: 108, height: 32),
             font: NSFont(name: "PingFangTC-Semibold", size: 24) ?? .boldSystemFont(ofSize: 24), color: .black, align: .center)
    drawRoundedRect(cg, rect: CGRect(x: panel.minX + 158, y: r2Y, width: 158, height: 48), radius: 24, fill: NSColor.white.withAlphaComponent(0.08))
    drawText("單色微調", in: CGRect(x: panel.minX + 158, y: r2Y + 9, width: 158, height: 32),
             font: NSFont(name: "PingFangTC-Medium", size: 24) ?? .systemFont(ofSize: 24), color: NSColor.white.withAlphaComponent(0.75), align: .center)

    drawRoundedRect(cg, rect: CGRect(x: panel.maxX - 156, y: r2Y, width: 120, height: 48), radius: 24, fill: NSColor.white.withAlphaComponent(0.09))
    drawText("⇄ 反轉", in: CGRect(x: panel.maxX - 156, y: r2Y + 9, width: 120, height: 32),
             font: NSFont(name: "PingFangTC-Medium", size: 23) ?? .systemFont(ofSize: 23), color: NSColor.white.withAlphaComponent(0.85), align: .center)

    // Mask Sliders
    let sX = panel.minX + 38
    let sW = panel.width - 76
    drawSliderRow(cg, rect: CGRect(x: sX, y: r2Y + 76, width: sW, height: 70), title: "曝光", valueText: "-0.85", progress: 0.28)
    drawSliderRow(cg, rect: CGRect(x: sX, y: r2Y + 162, width: sW, height: 70), title: "高光", valueText: "-62", progress: 0.19)
    drawSliderRow(cg, rect: CGRect(x: sX, y: r2Y + 248, width: sW, height: 70), title: "色溫", valueText: "+24", progress: 0.62)

    drawHomeIndicator(cg, in: screen)
    cg.restoreGState()

    savePNG(rep, to: "\(outputDir)/03_multilayer_masks.png")
}

// MARK: - Slide 4: Masked Independent 8-Color HSL (Visually shows Radial Mask + Local 8-Color Tuning!)
func renderSlide3() {
    let (rep, cg) = makeContext()
    drawBackdrop(cg, accentGlow: NSColor(srgbRed: 0.22, green: 0.68, blue: 1.0, alpha: 1))
    drawHeader(
        cg,
        tag: "突破行動端限制",
        title: "局部 8 色單色微調",
        subtitle: "只改遮色片選區內的指定顏色，不影響畫面其他區域"
    )

    let screen = drawIPhoneFrame(cg)
    cg.saveGState()
    cg.addPath(CGPath(roundedRect: screen, cornerWidth: 104, cornerHeight: 104, transform: nil))
    cg.clip()

    cg.setFillColor(NSColor.black.cgColor)
    cg.fill(screen)
    drawStatusBarAndIsland(cg, in: screen)

    let (canvas, panel) = drawEditorChrome(cg, in: screen, fileName: "DSCF8812.RAF", exif: "f/1.4 1/250s ISO 800", activeTab: 4)

    drawCinematicPhoto(cg, in: canvas, style: 1, customImagePath: samplePhoto(at: 3))

    // Visual Radial Mask Ellipse over the warm lantern/street subject so local color tuning is 100% obvious at a glance!
    let ellipseRect = CGRect(
        x: canvas.minX + canvas.width * 0.28,
        y: canvas.minY + canvas.height * 0.44,
        width: canvas.width * 0.56,
        height: canvas.height * 0.40
    )
    cg.saveGState()
    cg.clip(to: canvas)
    // Soft ruby/amber tint inside ellipse
    let maskCenter = CGPoint(x: ellipseRect.midX, y: ellipseRect.midY)
    let maskGrad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [
        NSColor(srgbRed: 1.0, green: 0.36, blue: 0.24, alpha: 0.34).cgColor,
        NSColor(srgbRed: 1.0, green: 0.36, blue: 0.24, alpha: 0.0).cgColor
    ] as CFArray, locations: [0.0, 1.0])!
    cg.drawRadialGradient(maskGrad, startCenter: maskCenter, startRadius: 10, endCenter: maskCenter, endRadius: ellipseRect.width * 0.55, options: [])

    // Dashed Elliptical Radial Mask Ring + 4 Edge Handles + Center Pin
    cg.setStrokeColor(NSColor.white.withAlphaComponent(0.92).cgColor)
    cg.setLineWidth(3)
    cg.setLineDash(phase: 0, lengths: [12, 9])
    cg.strokeEllipse(in: ellipseRect)
    cg.setLineDash(phase: 0, lengths: [])

    let handles = [
        CGPoint(x: ellipseRect.midX, y: ellipseRect.minY),
        CGPoint(x: ellipseRect.midX, y: ellipseRect.maxY),
        CGPoint(x: ellipseRect.minX, y: ellipseRect.midY),
        CGPoint(x: ellipseRect.maxX, y: ellipseRect.midY)
    ]
    for h in handles {
        drawRoundedRect(cg, rect: CGRect(x: h.x - 12, y: h.y - 12, width: 24, height: 24), radius: 12, fill: .white)
    }
    drawRoundedRect(cg, rect: CGRect(x: maskCenter.x - 20, y: maskCenter.y - 20, width: 40, height: 40),
                    radius: 20, fill: accentAmber, stroke: .white, lineWidth: 3.5)
    cg.restoreGState()

    // Zoom Pill top-left
    drawRoundedRect(cg, rect: CGRect(x: canvas.minX + 28, y: canvas.minY + 24, width: 112, height: 48),
                    radius: 24, fill: NSColor.black.withAlphaComponent(0.55), stroke: NSColor.white.withAlphaComponent(0.25), lineWidth: 1.5)
    drawText("1.8×", in: CGRect(x: canvas.minX + 28, y: canvas.minY + 33, width: 112, height: 32),
             font: .monospacedSystemFont(ofSize: 24, weight: .bold), color: .white, align: .center)

    // Layer Strip (AI Subject #1 Selected)
    let r1Y = panel.minY + 26
    drawRoundedRect(cg, rect: CGRect(x: panel.minX + 36, y: r1Y, width: 146, height: 54), radius: 27, fill: .white)
    drawSymbol("person.fill", in: CGRect(x: panel.minX + 56, y: r1Y + 13, width: 28, height: 28), color: .black)
    drawText("#1", in: CGRect(x: panel.minX + 94, y: r1Y + 12, width: 64, height: 32),
             font: .monospacedSystemFont(ofSize: 25, weight: .bold), color: .black)

    drawRoundedRect(cg, rect: CGRect(x: panel.minX + 196, y: r1Y, width: 146, height: 54), radius: 27, fill: NSColor.white.withAlphaComponent(0.11))
    drawSymbol("sun.haze", in: CGRect(x: panel.minX + 216, y: r1Y + 13, width: 28, height: 28), color: .white)
    drawText("#2", in: CGRect(x: panel.minX + 254, y: r1Y + 12, width: 64, height: 32),
             font: .monospacedSystemFont(ofSize: 25, weight: .bold), color: .white)

    // Row 2: 單色微調 Selected + 反轉
    let r2Y = r1Y + 72
    drawRoundedRect(cg, rect: CGRect(x: panel.minX + 36, y: r2Y, width: 108, height: 46), radius: 23, fill: NSColor.white.withAlphaComponent(0.08))
    drawText("基本", in: CGRect(x: panel.minX + 36, y: r2Y + 8, width: 108, height: 32),
             font: NSFont(name: "PingFangTC-Medium", size: 23) ?? .systemFont(ofSize: 23), color: NSColor.white.withAlphaComponent(0.7), align: .center)
    drawRoundedRect(cg, rect: CGRect(x: panel.minX + 158, y: r2Y, width: 158, height: 46), radius: 23, fill: ivoryWhite)
    drawText("單色微調", in: CGRect(x: panel.minX + 158, y: r2Y + 8, width: 158, height: 32),
             font: NSFont(name: "PingFangTC-Semibold", size: 23) ?? .boldSystemFont(ofSize: 23), color: .black, align: .center)

    // 8-Color HSL Dots
    let hslColors: [NSColor] = [
        NSColor(calibratedHue: 0.0, saturation: 0.85, brightness: 0.95, alpha: 1),
        NSColor(calibratedHue: 30/360, saturation: 0.85, brightness: 0.95, alpha: 1),
        NSColor(calibratedHue: 60/360, saturation: 0.85, brightness: 0.95, alpha: 1),
        NSColor(calibratedHue: 120/360, saturation: 0.85, brightness: 0.95, alpha: 1),
        NSColor(calibratedHue: 180/360, saturation: 0.85, brightness: 0.95, alpha: 1),
        NSColor(calibratedHue: 220/360, saturation: 0.85, brightness: 0.95, alpha: 1),
        NSColor(calibratedHue: 275/360, saturation: 0.85, brightness: 0.95, alpha: 1),
        NSColor(calibratedHue: 320/360, saturation: 0.85, brightness: 0.95, alpha: 1)
    ]
    let dotY = r2Y + 72
    let spacing = (panel.width - 100) / 8
    for (idx, col) in hslColors.enumerated() {
        let isSel = idx == 1 // Orange (skin tone!)
        let d: CGFloat = isSel ? 48 : 36
        let cx = panel.minX + 50 + CGFloat(idx) * spacing + spacing / 2
        drawRoundedRect(cg, rect: CGRect(x: cx - d / 2, y: dotY + (48 - d) / 2, width: d, height: d),
                        radius: d / 2, fill: col, stroke: isSel ? .white : nil, lineWidth: 4)
        if isSel || idx == 5 {
            drawRoundedRect(cg, rect: CGRect(x: cx - 4, y: dotY + 56, width: 8, height: 8), radius: 4, fill: .white)
        }
    }

    // Orange HSL Sliders
    let orangeCol = hslColors[1]
    let sX = panel.minX + 38
    let sW = panel.width - 76
    drawSliderRow(cg, rect: CGRect(x: sX, y: dotY + 86, width: sW, height: 68), title: "橘色・色相", valueText: "+8", progress: 0.54, accent: orangeCol,
                  gradientColors: [hslColors[0], orangeCol, hslColors[2]])
    drawSliderRow(cg, rect: CGRect(x: sX, y: dotY + 168, width: sW, height: 68), title: "橘色・飽和度", valueText: "-14", progress: 0.43, accent: orangeCol,
                  gradientColors: [NSColor(white: 0.28, alpha: 1), orangeCol])
    drawSliderRow(cg, rect: CGRect(x: sX, y: dotY + 250, width: sW, height: 68), title: "橘色・明度", valueText: "+26", progress: 0.63, accent: orangeCol)

    drawHomeIndicator(cg, in: screen)
    cg.restoreGState()

    savePNG(rep, to: "\(outputDir)/04_mask_8color_hsl.png")
}

// MARK: - Slide 4: RAW Latitude & Color Grading (Plain Photographer Copy, Zero Jargon)
func renderSlide4() {
    let (rep, cg) = makeContext()
    drawBackdrop(cg, accentGlow: NSColor(srgbRed: 0.95, green: 0.65, blue: 0.25, alpha: 1))
    drawHeader(
        cg,
        tag: "完整保留原檔細節",
        title: "專業曲線與色輪\n暗部天空輕鬆救回",
        subtitle: "曝光・高光陰影・RGB 曲線・色輪與一鍵自動水平"
    )

    let screen = drawIPhoneFrame(cg)
    cg.saveGState()
    cg.addPath(CGPath(roundedRect: screen, cornerWidth: 104, cornerHeight: 104, transform: nil))
    cg.clip()

    cg.setFillColor(NSColor.black.cgColor)
    cg.fill(screen)
    drawStatusBarAndIsland(cg, in: screen)

    let (canvas, panel) = drawEditorChrome(cg, in: screen, fileName: "IMG_9042.DNG", exif: "f/2.0 1/125s ISO 400", activeTab: 2)
    drawCinematicPhoto(cg, in: canvas, style: 2, customImagePath: samplePhoto(at: 2))

    // Floating Mini RGB Histogram top-right
    let histRect = CGRect(x: canvas.maxX - 246, y: canvas.minY + 24, width: 218, height: 96)
    drawRoundedRect(cg, rect: histRect, radius: 18, fill: NSColor.black.withAlphaComponent(0.62), stroke: NSColor.white.withAlphaComponent(0.2), lineWidth: 1.5)
    let histColors: [NSColor] = [
        NSColor(srgbRed: 1.0, green: 0.34, blue: 0.34, alpha: 0.55),
        NSColor(srgbRed: 0.32, green: 0.90, blue: 0.45, alpha: 0.55),
        NSColor(srgbRed: 0.32, green: 0.62, blue: 1.0, alpha: 0.55)
    ]
    for (ci, hc) in histColors.enumerated() {
        let p = CGMutablePath()
        p.move(to: CGPoint(x: histRect.minX + 12, y: histRect.maxY - 10))
        for step in 0...20 {
            let t = CGFloat(step) / 20.0
            let wave = sin(t * .pi) * (0.45 + 0.35 * sin(t * 5.0 + CGFloat(ci) * 1.4))
            let x = histRect.minX + 12 + t * (histRect.width - 24)
            let y = histRect.maxY - 10 - max(0.08, wave) * (histRect.height - 22)
            p.addLine(to: CGPoint(x: x, y: y))
        }
        p.addLine(to: CGPoint(x: histRect.maxX - 12, y: histRect.maxY - 10))
        p.closeSubpath()
        cg.setFillColor(hc.cgColor)
        cg.addPath(p)
        cg.fillPath()
    }

    // Panel: Light Sliders + Tone Curve pill
    let r1Y = panel.minY + 24
    drawRoundedRect(cg, rect: CGRect(x: panel.minX + 38, y: r1Y, width: 120, height: 48), radius: 24, fill: ivoryWhite)
    drawText("基本", in: CGRect(x: panel.minX + 38, y: r1Y + 9, width: 120, height: 32),
             font: NSFont(name: "PingFangTC-Semibold", size: 24) ?? .boldSystemFont(ofSize: 24), color: .black, align: .center)
    drawRoundedRect(cg, rect: CGRect(x: panel.minX + 172, y: r1Y, width: 146, height: 48), radius: 24, fill: NSColor.white.withAlphaComponent(0.08))
    drawText("色調曲線", in: CGRect(x: panel.minX + 172, y: r1Y + 9, width: 146, height: 32),
             font: NSFont(name: "PingFangTC-Medium", size: 24) ?? .systemFont(ofSize: 24), color: NSColor.white.withAlphaComponent(0.75), align: .center)

    let sX = panel.minX + 38
    let sW = panel.width - 76
    drawSliderRow(cg, rect: CGRect(x: sX, y: r1Y + 76, width: sW, height: 68), title: "曝光", valueText: "+0.45", progress: 0.61)
    drawSliderRow(cg, rect: CGRect(x: sX, y: r1Y + 158, width: sW, height: 68), title: "對比", valueText: "+18", progress: 0.59)
    drawSliderRow(cg, rect: CGRect(x: sX, y: r1Y + 240, width: sW, height: 68), title: "高光", valueText: "-74", progress: 0.13)
    drawSliderRow(cg, rect: CGRect(x: sX, y: r1Y + 322, width: sW, height: 68), title: "陰影", valueText: "+52", progress: 0.76)

    drawHomeIndicator(cg, in: screen)
    cg.restoreGState()

    savePNG(rep, to: "\(outputDir)/04_pro_color_engine.png")
}

// MARK: - Slide 5: Custom Presets & One-Tap Copy/Paste Edit Recipe (No Paywall!)
func renderSlide5() {
    let (rep, cg) = makeContext()
    drawBackdrop(cg, accentGlow: accentAmber)
    drawHeader(
        cg,
        tag: "極速統一整組色調",
        title: "個人風格預設\n參數一秒複製貼上",
        subtitle: "免註冊帳號・100% 本地離線修圖，修完原畫質直出相簿"
    )

    let screen = drawIPhoneFrame(cg)
    cg.saveGState()
    cg.addPath(CGPath(roundedRect: screen, cornerWidth: 104, cornerHeight: 104, transform: nil))
    cg.clip()

    cg.setFillColor(NSColor.black.cgColor)
    cg.fill(screen)
    drawStatusBarAndIsland(cg, in: screen)

    // Top photo preview peeking behind Preset Sheet
    let bgPhotoRect = CGRect(x: screen.minX, y: screen.minY + 114, width: screen.width, height: 640)
    drawCinematicPhoto(cg, in: bgPhotoRect, style: 0, customImagePath: samplePhoto(at: 2))
    cg.setFillColor(NSColor.black.withAlphaComponent(0.35).cgColor)
    cg.fill(bgPhotoRect)

    // Copy/Paste Toast Pill at top
    let toastRect = CGRect(x: screen.midX - 180, y: screen.minY + 148, width: 360, height: 62)
    drawRoundedRect(cg, rect: toastRect, radius: 31, fill: NSColor(srgbRed: 0.12, green: 0.12, blue: 0.14, alpha: 0.92), stroke: NSColor.white.withAlphaComponent(0.18), lineWidth: 1.5)
    drawSymbol("checkmark.circle.fill", in: CGRect(x: toastRect.minX + 26, y: toastRect.midY - 15, width: 30, height: 30), color: accentAmber)
    drawText("已套用「日系清透」", in: CGRect(x: toastRect.minX + 68, y: toastRect.minY + 14, width: 270, height: 36),
             font: NSFont(name: "PingFangTC-Semibold", size: 26) ?? .boldSystemFont(ofSize: 26), color: .white)

    // Preset Sheet Drawer
    let sheetRect = CGRect(x: screen.minX, y: screen.minY + 640, width: screen.width, height: screen.height - 640)
    drawRoundedRect(cg, rect: sheetRect, radius: 52, fill: NSColor(srgbRed: 0.08, green: 0.08, blue: 0.095, alpha: 1), stroke: NSColor.white.withAlphaComponent(0.12), lineWidth: 1.5)
    drawRoundedRect(cg, rect: CGRect(x: sheetRect.midX - 48, y: sheetRect.minY + 18, width: 96, height: 9), radius: 4.5, fill: NSColor.white.withAlphaComponent(0.28))

    drawText("預設與風格", in: CGRect(x: sheetRect.minX + 46, y: sheetRect.minY + 54, width: 340, height: 48),
             font: NSFont(name: "PingFangTC-Semibold", size: 38) ?? .boldSystemFont(ofSize: 38), color: .white)

    // Save current as preset button
    let saveBtn = CGRect(x: sheetRect.minX + 46, y: sheetRect.minY + 126, width: sheetRect.width - 92, height: 86)
    drawRoundedRect(cg, rect: saveBtn, radius: 26, fill: accentAmber.withAlphaComponent(0.16), stroke: accentAmber.withAlphaComponent(0.45), lineWidth: 2)
    drawSymbol("plus.circle.fill", in: CGRect(x: saveBtn.minX + 28, y: saveBtn.midY - 18, width: 36, height: 36), color: accentAmber)
    drawText("將目前調色存成個人預設", in: CGRect(x: saveBtn.minX + 80, y: saveBtn.minY + 23, width: 520, height: 42),
             font: NSFont(name: "PingFangTC-Semibold", size: 28) ?? .boldSystemFont(ofSize: 28), color: accentAmber)

    // Copy / Paste Quick Actions Row
    let cpY = saveBtn.maxY + 26
    let halfW = (sheetRect.width - 112) / 2
    let copyRect = CGRect(x: sheetRect.minX + 46, y: cpY, width: halfW, height: 80)
    drawRoundedRect(cg, rect: copyRect, radius: 24, fill: NSColor.white.withAlphaComponent(0.08))
    drawSymbol("doc.on.doc", in: CGRect(x: copyRect.minX + 28, y: copyRect.midY - 16, width: 32, height: 32), color: .white)
    drawText("複製調色參數", in: CGRect(x: copyRect.minX + 74, y: copyRect.minY + 22, width: halfW - 84, height: 38),
             font: NSFont(name: "PingFangTC-Medium", size: 26) ?? .systemFont(ofSize: 26), color: .white)

    let pasteRect = CGRect(x: copyRect.maxX + 20, y: cpY, width: halfW, height: 80)
    drawRoundedRect(cg, rect: pasteRect, radius: 24, fill: ivoryWhite)
    drawSymbol("doc.on.clipboard.fill", in: CGRect(x: pasteRect.minX + 28, y: pasteRect.midY - 16, width: 32, height: 32), color: .black)
    drawText("貼上調色參數", in: CGRect(x: pasteRect.minX + 74, y: pasteRect.minY + 22, width: halfW - 84, height: 38),
             font: NSFont(name: "PingFangTC-Semibold", size: 26) ?? .boldSystemFont(ofSize: 26), color: .black)

    // Built-in & Custom Presets List
    let presets: [(String, String, Bool)] = [
        ("日系清透", "空氣感淡青高光・柔和低對比", true),
        ("暖調底片", "復古暖橘陰影・細緻底片顆粒", false),
        ("高對比黑白", "經典街拍硬調・深邃暗部層次", false),
        ("我的京都藍調（自訂）", "遮色片天空壓暗 + 8 色 HSL 精調", false)
    ]
    var py = cpY + 114
    for p in presets {
        let row = CGRect(x: sheetRect.minX + 46, y: py, width: sheetRect.width - 92, height: 138)
        drawRoundedRect(cg, rect: row, radius: 28,
                        fill: p.2 ? accentAmber.withAlphaComponent(0.14) : NSColor.white.withAlphaComponent(0.055),
                        stroke: p.2 ? accentAmber : NSColor.white.withAlphaComponent(0.08), lineWidth: p.2 ? 2.5 : 1.5)
        drawText(p.0, in: CGRect(x: row.minX + 30, y: row.minY + 26, width: row.width - 120, height: 42),
                 font: NSFont(name: "PingFangTC-Semibold", size: 30) ?? .boldSystemFont(ofSize: 30), color: .white)
        drawText(p.1, in: CGRect(x: row.minX + 30, y: row.minY + 74, width: row.width - 120, height: 36),
                 font: NSFont(name: "PingFangTC-Regular", size: 24) ?? .systemFont(ofSize: 24), color: NSColor.white.withAlphaComponent(0.55))
        if p.2 {
            drawSymbol("checkmark.circle.fill", in: CGRect(x: row.maxX - 70, y: row.midY - 20, width: 40, height: 40), color: accentAmber)
        } else {
            drawSymbol("chevron.right", in: CGRect(x: row.maxX - 58, y: row.midY - 14, width: 24, height: 28), color: NSColor.white.withAlphaComponent(0.35))
        }
        py += 158
    }

    drawHomeIndicator(cg, in: screen)
    cg.restoreGState()

    savePNG(rep, to: "\(outputDir)/05_presets_workflow.png")
}

// MARK: - Slide 6: Built-In EXIF Photo Frames (White / Dark Film / Frosted Glass)
func renderSlide6EXIFFrame() {
    let (rep, cg) = makeContext()
    drawBackdrop(cg, accentGlow: accentAmber)
    drawHeader(
        cg,
        tag: "修完免開第二個 App",
        title: "質感 EXIF 攝影相框",
        subtitle: "自動帶入機身・鏡頭・焦段光圈快門 ISO，一鍵直出"
    )

    let screen = drawIPhoneFrame(cg)
    cg.saveGState()
    cg.addPath(CGPath(roundedRect: screen, cornerWidth: 104, cornerHeight: 104, transform: nil))
    cg.clip()

    cg.setFillColor(NSColor(srgbRed: 0.045, green: 0.045, blue: 0.055, alpha: 1).cgColor)
    cg.fill(screen)
    drawStatusBarAndIsland(cg, in: screen)

    // Sheet Header: 取消 | 匯出成品 | JPEG
    let navY = screen.minY + 122
    drawText("取消", in: CGRect(x: screen.minX + 44, y: navY + 8, width: 120, height: 38),
             font: NSFont(name: "PingFangTC-Regular", size: 30) ?? .systemFont(ofSize: 30), color: NSColor.white.withAlphaComponent(0.75))
    drawText("匯出成品", in: CGRect(x: screen.midX - 160, y: navY + 6, width: 320, height: 44),
             font: NSFont(name: "PingFangTC-Semibold", size: 33) ?? .boldSystemFont(ofSize: 33), color: .white, align: .center)
    let jpgBadge = CGRect(x: screen.maxX - 150, y: navY + 6, width: 106, height: 42)
    drawRoundedRect(cg, rect: jpgBadge, radius: 21, fill: accentAmber.withAlphaComponent(0.16))
    drawText("JPEG", in: CGRect(x: jpgBadge.minX, y: jpgBadge.minY + 8, width: jpgBadge.width, height: 28),
             font: .monospacedSystemFont(ofSize: 22, weight: .bold), color: accentAmber, align: .center)

    // Preview Stage with Crisp Classic White Gallery EXIF Frame!
    let stageRect = CGRect(x: screen.minX + 44, y: navY + 76, width: screen.width - 88, height: 1080)
    drawRoundedRect(cg, rect: stageRect, radius: 38, fill: NSColor(srgbRed: 0.08, green: 0.08, blue: 0.095, alpha: 1))

    // White Gallery Card inside stage
    let frameRect = CGRect(x: stageRect.minX + 54, y: stageRect.minY + 46, width: stageRect.width - 108, height: stageRect.height - 92)
    cg.saveGState()
    cg.setShadow(offset: CGSize(width: 0, height: 18), blur: 36, color: NSColor.black.withAlphaComponent(0.6).cgColor)
    drawRoundedRect(cg, rect: frameRect, radius: 14, fill: NSColor(srgbRed: 0.985, green: 0.985, blue: 0.988, alpha: 1))
    cg.restoreGState()

    let pad: CGFloat = 34
    let photoBox = CGRect(x: frameRect.minX + pad, y: frameRect.minY + pad, width: frameRect.width - pad * 2, height: frameRect.height - pad - 144)
    drawCinematicPhoto(cg, in: photoBox, style: 2, customImagePath: samplePhoto(at: 3))

    // Editorial EXIF Footer on White Frame
    let footerY = photoBox.maxY + 26
    drawText("SONY ILCE-7RM5", in: CGRect(x: photoBox.minX, y: footerY, width: 380, height: 34),
             font: .systemFont(ofSize: 25, weight: .bold), color: NSColor(srgbRed: 0.08, green: 0.08, blue: 0.09, alpha: 1))
    drawText("FE 35mm F1.4 GM", in: CGRect(x: photoBox.minX, y: footerY + 34, width: 380, height: 26),
             font: .systemFont(ofSize: 18, weight: .regular), color: NSColor(srgbRed: 0.42, green: 0.42, blue: 0.45, alpha: 1))

    // Hairline Vertical Divider + Right EXIF Specs
    let divX = photoBox.maxX - 332
    cg.setFillColor(NSColor(srgbRed: 0.78, green: 0.78, blue: 0.80, alpha: 1).cgColor)
    cg.fill(CGRect(x: divX, y: footerY + 4, width: 2, height: 50))

    drawText("35mm  f/1.4  1/250s  ISO 800", in: CGRect(x: divX + 16, y: footerY + 4, width: 316, height: 30),
             font: .monospacedSystemFont(ofSize: 18, weight: .semibold), color: NSColor(srgbRed: 0.08, green: 0.08, blue: 0.09, alpha: 1), align: .right)
    drawText("2026.12.08", in: CGRect(x: divX + 16, y: footerY + 36, width: 316, height: 24),
             font: .monospacedSystemFont(ofSize: 16, weight: .regular), color: NSColor(srgbRed: 0.45, green: 0.45, blue: 0.48, alpha: 1), align: .right)

    // 4 Style Selector Pills
    let labelY = stageRect.maxY + 40
    drawText("EXIF 攝影相框", in: CGRect(x: screen.minX + 48, y: labelY, width: 280, height: 34),
             font: NSFont(name: "PingFangTC-Semibold", size: 25) ?? .boldSystemFont(ofSize: 25), color: NSColor.white.withAlphaComponent(0.65))

    let styles: [(String, String, Bool)] = [
        ("photo", "無邊框", false),
        ("square", "極簡白框", true),
        ("film", "暗黑膠片", false),
        ("sparkles.rectangle.stack", "毛玻璃", false)
    ]
    let btnGap: CGFloat = 18
    let btnW = (screen.width - 88 - btnGap * 3) / 4
    let btnY = labelY + 52
    for (idx, s) in styles.enumerated() {
        let r = CGRect(x: screen.minX + 44 + CGFloat(idx) * (btnW + btnGap), y: btnY, width: btnW, height: 140)
        drawRoundedRect(cg, rect: r, radius: 28, fill: s.2 ? ivoryWhite : NSColor.white.withAlphaComponent(0.08))
        drawSymbol(s.0, in: CGRect(x: r.midX - 20, y: r.minY + 28, width: 40, height: 38), color: s.2 ? .black : .white)
        drawText(s.1, in: CGRect(x: r.minX + 6, y: r.minY + 84, width: r.width - 12, height: 34),
                 font: NSFont(name: s.2 ? "PingFangTC-Semibold" : "PingFangTC-Medium", size: 23) ?? .systemFont(ofSize: 23),
                 color: s.2 ? .black : NSColor.white.withAlphaComponent(0.82), align: .center)
    }

    // Detail Toggles Row
    let togY = btnY + 174
    let t1 = CGRect(x: screen.minX + 44, y: togY, width: 186, height: 62)
    drawRoundedRect(cg, rect: t1, radius: 31, fill: accentAmber)
    drawText("顯示鏡頭", in: CGRect(x: t1.minX, y: t1.minY + 15, width: t1.width, height: 34),
             font: NSFont(name: "PingFangTC-Semibold", size: 24) ?? .boldSystemFont(ofSize: 24), color: .black, align: .center)

    let t2 = CGRect(x: t1.maxX + 18, y: togY, width: 186, height: 62)
    drawRoundedRect(cg, rect: t2, radius: 31, fill: accentAmber)
    drawText("顯示日期", in: CGRect(x: t2.minX, y: t2.minY + 15, width: t2.width, height: 34),
             font: NSFont(name: "PingFangTC-Semibold", size: 24) ?? .boldSystemFont(ofSize: 24), color: .black, align: .center)

    // Primary Export CTA
    let saveCTA = CGRect(x: screen.minX + 44, y: screen.maxY - 178, width: screen.width - 88, height: 108)
    drawRoundedRect(cg, rect: saveCTA, radius: 54, fill: ivoryWhite)
    drawText("儲存至相簿", in: CGRect(x: saveCTA.minX, y: saveCTA.minY + 30, width: saveCTA.width, height: 48),
             font: NSFont(name: "PingFangTC-Semibold", size: 34) ?? .boldSystemFont(ofSize: 34), color: .black, align: .center)

    drawHomeIndicator(cg, in: screen)
    cg.restoreGState()

    savePNG(rep, to: "\(outputDir)/06_exif_photo_frame.png")
}

renderSlide1()
renderSlide2Home()
renderSlide2()
renderSlide3()
renderSlide6EXIFFrame()
renderSlide5()
print("All 6 App Store screenshots generated successfully!")
