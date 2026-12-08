import Foundation
import simd

// MARK: - Tone Curve (LR-style 5-point Monotone Cubic Spline)

struct CurvePoint: Equatable, Codable, Sendable {
    var x: Double // 0.0 ... 1.0
    var y: Double // 0.0 ... 1.0
}

struct ToneCurveChannel: Equatable, Codable, Sendable {
    var points: [CurvePoint]

    static let identity = ToneCurveChannel(points: [
        CurvePoint(x: 0.00, y: 0.00),
        CurvePoint(x: 0.25, y: 0.25),
        CurvePoint(x: 0.50, y: 0.50),
        CurvePoint(x: 0.75, y: 0.75),
        CurvePoint(x: 1.00, y: 1.00)
    ])

    var isModified: Bool {
        guard points.count == Self.identity.points.count else { return true }
        for (a, b) in zip(points, Self.identity.points) {
            if abs(a.x - b.x) > 0.003 || abs(a.y - b.y) > 0.003 {
                return true
            }
        }
        return false
    }

    mutating func reset() {
        self = .identity
    }

    /// Fritsch-Carlson Monotone Cubic Hermite Spline -> LUT in [0, 1].
    func buildLUT(count: Int = 128) -> [Float] {
        let sorted = points.sorted { $0.x < $1.x }
        let n = sorted.count
        guard n >= 2 else {
            return (0..<count).map { Float($0) / Float(max(1, count - 1)) }
        }

        let xs = sorted.map(\.x)
        let ys = sorted.map(\.y)

        var dx = [Double](repeating: 0, count: n - 1)
        var dy = [Double](repeating: 0, count: n - 1)
        var m = [Double](repeating: 0, count: n - 1)

        for i in 0..<(n - 1) {
            dx[i] = max(1e-5, xs[i + 1] - xs[i])
            dy[i] = ys[i + 1] - ys[i]
            m[i] = dy[i] / dx[i]
        }

        var tangents = [Double](repeating: 0, count: n)
        tangents[0] = m[0]
        tangents[n - 1] = m[n - 2]
        for i in 1..<(n - 1) {
            if m[i - 1] * m[i] <= 0 {
                tangents[i] = 0
            } else {
                tangents[i] = 0.5 * (m[i - 1] + m[i])
            }
        }

        for i in 0..<(n - 1) {
            if abs(m[i]) < 1e-6 {
                tangents[i] = 0
                tangents[i + 1] = 0
            } else {
                let a = tangents[i] / m[i]
                let b = tangents[i + 1] / m[i]
                let h = hypot(a, b)
                if h > 3.0 {
                    let t = 3.0 / h
                    tangents[i] = t * a * m[i]
                    tangents[i + 1] = t * b * m[i]
                }
            }
        }

        var lut = [Float](repeating: 0, count: count)
        for idx in 0..<count {
            let x = Double(idx) / Double(count - 1)
            if x <= xs[0] {
                lut[idx] = Float(max(0.0, min(1.0, ys[0])))
                continue
            }
            if x >= xs[n - 1] {
                lut[idx] = Float(max(0.0, min(1.0, ys[n - 1])))
                continue
            }

            var seg = 0
            for i in 0..<(n - 1) {
                if x >= xs[i] && x <= xs[i + 1] {
                    seg = i
                    break
                }
            }

            let h = dx[seg]
            let t = (x - xs[seg]) / h
            let t2 = t * t
            let t3 = t2 * t

            let h00 = 2 * t3 - 3 * t2 + 1
            let h10 = t3 - 2 * t2 + t
            let h01 = -2 * t3 + 3 * t2
            let h11 = t3 - t2

            let y = h00 * ys[seg] + h10 * h * tangents[seg] + h01 * ys[seg + 1] + h11 * h * tangents[seg + 1]
            lut[idx] = Float(max(0.0, min(1.0, y)))
        }

        return lut
    }
}

struct ToneCurveParameters: Equatable, Codable, Sendable {
    var master: ToneCurveChannel = .identity
    var red: ToneCurveChannel = .identity
    var green: ToneCurveChannel = .identity
    var blue: ToneCurveChannel = .identity

    static let identity = ToneCurveParameters()

    var isModified: Bool {
        master.isModified || red.isModified || green.isModified || blue.isModified
    }

    mutating func reset() {
        self = .identity
    }
}

// MARK: - 8-Channel HSL Color Mixer (LR-style)

enum HSLColorChannel: Int, CaseIterable, Identifiable, Sendable {
    case red = 0
    case orange = 1
    case yellow = 2
    case green = 3
    case aqua = 4
    case blue = 5
    case purple = 6
    case magenta = 7

    var id: Int { rawValue }

    var label: String {
        switch self {
        case .red: return L("紅")
        case .orange: return L("橘")
        case .yellow: return L("黃")
        case .green: return L("綠")
        case .aqua: return L("青")
        case .blue: return L("藍")
        case .purple: return L("紫")
        case .magenta: return L("洋紅")
        }
    }

    /// Representative hue in degrees (matching Metal shader hue anchors).
    var centerHue: Double {
        switch self {
        case .red: return 0
        case .orange: return 30
        case .yellow: return 60
        case .green: return 120
        case .aqua: return 180
        case .blue: return 230
        case .purple: return 275
        case .magenta: return 325
        }
    }
}

struct HSLChannelAdjustment: Equatable, Codable, Sendable {
    /// Hue shift (-100 ... +100 -> approx ±30°)
    var hue: Double = 0.0
    /// Saturation shift (-100 ... +100)
    var saturation: Double = 0.0
    /// Luminance shift (-100 ... +100)
    var luminance: Double = 0.0

    static let neutral = HSLChannelAdjustment()

    var isModified: Bool {
        abs(hue) > 0.4 || abs(saturation) > 0.4 || abs(luminance) > 0.4
    }

    mutating func reset() {
        self = .neutral
    }
}

struct HSLParameters: Equatable, Codable, Sendable {
    var channels: [HSLChannelAdjustment] = Array(repeating: .neutral, count: 8)

    static let neutral = HSLParameters()

    subscript(channel: HSLColorChannel) -> HSLChannelAdjustment {
        get { channels[channel.rawValue] }
        set { channels[channel.rawValue] = newValue }
    }

    var isModified: Bool {
        channels.contains { $0.isModified }
    }

    mutating func reset() {
        self = .neutral
    }

    func metalBufferArray() -> [SIMD4<Float>] {
        channels.map { adj in
            SIMD4<Float>(
                Float(adj.hue / 100.0),
                Float(adj.saturation / 100.0),
                Float(adj.luminance / 100.0),
                0
            )
        }
    }
}

// MARK: - Color Grading (LR-style 3-Way Color Wheels)

struct ColorWheelValue: Equatable, Codable, Sendable {
    var hue: Double = 0.0        // 0 ... 360
    var saturation: Double = 0.0 // 0.0 ... 1.0
    var luminance: Double = 0.0  // -100 ... +100

    static let neutral = ColorWheelValue()

    var isModified: Bool {
        saturation > 0.005 || abs(luminance) > 0.4
    }

    func rgbOffset() -> SIMD3<Float> {
        guard saturation > 0.001 else { return SIMD3<Float>(0, 0, 0) }
        let h = ((hue.truncatingRemainder(dividingBy: 360)) + 360).truncatingRemainder(dividingBy: 360) / 60.0
        let c = 1.0
        let x = 1.0 - abs(h.truncatingRemainder(dividingBy: 2.0) - 1.0)
        let (r, g, b): (Double, Double, Double)
        switch Int(h) {
        case 0: (r, g, b) = (c, x, 0)
        case 1: (r, g, b) = (x, c, 0)
        case 2: (r, g, b) = (0, c, x)
        case 3: (r, g, b) = (0, x, c)
        case 4: (r, g, b) = (x, 0, c)
        default: (r, g, b) = (c, 0, x)
        }
        let avg = (r + g + b) / 3.0
        let strength = Float(saturation)
        return SIMD3<Float>(
            Float(r - avg) * strength,
            Float(g - avg) * strength,
            Float(b - avg) * strength
        )
    }

    mutating func reset() {
        self = .neutral
    }
}

struct ColorGradingParameters: Equatable, Codable, Sendable {
    var shadows: ColorWheelValue = .neutral
    var midtones: ColorWheelValue = .neutral
    var highlights: ColorWheelValue = .neutral
    var balance: Double = 0.0 // -100 ... +100

    static let neutral = ColorGradingParameters()

    var isModified: Bool {
        shadows.isModified || midtones.isModified || highlights.isModified || abs(balance) > 0.5
    }

    mutating func reset() {
        self = .neutral
    }
}

// MARK: - Crop, Straighten, Rotate & Flip (LR-style Geometry)

enum CropAspectRatio: String, CaseIterable, Identifiable, Sendable {
    case original = "原比例"
    case ratio1x1 = "1:1"
    case ratio4x5 = "4:5"
    case ratio4x3 = "4:3"
    case ratio3x2 = "3:2"
    case ratio16x9 = "16:9"
    case ratio9x16 = "9:16"

    var id: String { rawValue }

    var localizedTitle: String {
        L(rawValue)
    }

    /// Numeric width/height ratio (nil means preserve source aspect ratio).
    var numericRatio: Double? {
        switch self {
        case .original: return nil
        case .ratio1x1: return 1.0
        case .ratio4x5: return 4.0 / 5.0
        case .ratio4x3: return 4.0 / 3.0
        case .ratio3x2: return 3.0 / 2.0
        case .ratio16x9: return 16.0 / 9.0
        case .ratio9x16: return 9.0 / 16.0
        }
    }
}

struct NormalizedPoint: Codable, Equatable, Sendable {
    var x: Double
    var y: Double
}

struct GeometryGuideLine: Identifiable, Codable, Equatable, Sendable {
    var id: UUID = UUID()
    /// Normalized endpoints in top-left SwiftUI image coordinates [0...1]
    var start: NormalizedPoint
    var end: NormalizedPoint

    /// True if line is closer to vertical than horizontal
    var isVertical: Bool {
        abs(end.y - start.y) >= abs(end.x - start.x)
    }
}

struct CropParameters: Equatable, Sendable {
    var aspectRatio: CropAspectRatio = .original
    /// Horizon straighten / rotate angle in degrees (-45 ... +45)
    var straightenAngle: Double = 0.0
    /// Vertical perspective keystone correction (-100 ... +100, Lightroom Geometry Vertical)
    var verticalPerspective: Double = 0.0
    /// Horizontal perspective keystone correction (-100 ... +100, Lightroom Geometry Horizontal)
    var horizontalPerspective: Double = 0.0
    /// Aspect ratio stretch/compress (-100 ... +100, Lightroom Geometry Aspect)
    var aspectAdjust: Double = 0.0
    /// Scale zoom-in (0 ... +100, maps to 100% ... 200%, Lightroom Geometry Scale)
    var scaleAdjust: Double = 0.0
    /// Horizontal framing offset (-100 ... +100, Lightroom Geometry X Offset)
    var offsetX: Double = 0.0
    /// Vertical framing offset (-100 ... +100, Lightroom Geometry Y Offset)
    var offsetY: Double = 0.0
    /// Guided Upright reference lines (2 to 4 lines drawn on crooked verticals/horizontals)
    var guideLines: [GeometryGuideLine] = []
    /// Number of 90-degree clockwise rotations (0, 1, 2, 3)
    var quarterTurns: Int = 0
    /// Horizontal mirror flip
    var flipHorizontal: Bool = false

    static let identity = CropParameters()

    var isGeometryModified: Bool {
        abs(verticalPerspective) > 0.1
            || abs(horizontalPerspective) > 0.1
            || abs(aspectAdjust) > 0.1
            || abs(scaleAdjust) > 0.1
            || abs(offsetX) > 0.1
            || abs(offsetY) > 0.1
            || guideLines.count >= 2
    }

    var isModified: Bool {
        aspectRatio != .original
            || abs(straightenAngle) > 0.05
            || isGeometryModified
            || (quarterTurns % 4) != 0
            || flipHorizontal
    }

    mutating func resetGeometry() {
        verticalPerspective = 0.0
        horizontalPerspective = 0.0
        aspectAdjust = 0.0
        scaleAdjust = 0.0
        offsetX = 0.0
        offsetY = 0.0
        guideLines = []
    }

    mutating func rotateRight90() {
        quarterTurns = (quarterTurns + 1) % 4
    }

    mutating func rotateLeft90() {
        quarterTurns = (quarterTurns + 3) % 4
    }

    mutating func reset() {
        self = .identity
    }
}

// MARK: - Local AI, Gradient & Brush Masking (LR-Grade Interactive Controls)

enum MaskType: String, CaseIterable, Identifiable, Codable, Sendable {
    case none = "無"
    case subject = "AI 主體"
    case linearSky = "線性漸層"
    case radial = "徑向漸層"
    case brush = "筆刷"

    var id: String { rawValue }

    var localizedTitle: String { L(rawValue) }

    var symbol: String {
        switch self {
        case .none: return "circle.slash"
        case .subject: return "person.crop.rectangle"
        case .linearSky: return "rectangle.topthird.inset.filled"
        case .radial: return "circle.dashed.inset.filled"
        case .brush: return "paintbrush.pointed"
        }
    }

    var isAI: Bool {
        self == .subject
    }
}

struct MaskPoint: Equatable, Codable, Sendable {
    var x: Double // 0.0 ... 1.0 (left -> right)
    var y: Double // 0.0 ... 1.0 (top -> bottom)
}

struct BrushStroke: Equatable, Codable, Sendable, Identifiable {
    var id: UUID = UUID()
    var points: [MaskPoint]
    /// Normalized brush diameter relative to min(imageWidth, imageHeight) (0.02 ... 0.35)
    var size: Double
    var isEraser: Bool = false
}

struct MaskParameters: Identifiable, Equatable, Codable, Sendable {
    var id: UUID = UUID()
    var isEnabled: Bool = true
    var type: MaskType = .none
    /// Universal mask inversion (works on AI Subject, Linear, Radial, and Brush just like Lightroom!)
    var invert: Bool = false
    /// Edge softness / feathering (0 ... 100)
    var feather: Double = 40.0

    // 2-Point Linear Gradient (normalized 0...1 top-left origin: start = 100% mask, end = 0% mask)
    var linearStartX: Double = 0.50
    var linearStartY: Double = 0.15
    var linearEndX: Double = 0.50
    var linearEndY: Double = 0.55

    // Elliptical Radial Gradient (normalized 0...1 top-left origin)
    var centerX: Double = 0.50
    var centerY: Double = 0.50
    var radiusX: Double = 0.30
    var radiusY: Double = 0.28
    var radialAngle: Double = 0.0 // degrees (-180 ... +180)

    // Freehand Brush Mask
    var brushStrokes: [BrushStroke] = []
    var brushSize: Double = 0.12 // 0.03 ... 0.32

    // Local tone & color adjustments applied strictly within the mask
    var exposure: Double = 0.0      // -2.0 ... +2.0 EV
    var highlights: Double = 0.0    // -100 ... +100
    var shadows: Double = 0.0       // -100 ... +100
    var contrast: Double = 0.0      // -100 ... +100
    var temperature: Double = 0.0   // -100 ... +100
    var saturation: Double = 0.0    // -100 ... +100

    // Independent 8-Channel HSL Color Mixer inside the mask
    var hsl: HSLParameters = .neutral

    static let neutral = MaskParameters()

    var hasLocalAdjustments: Bool {
        abs(exposure) > 0.005 || abs(highlights) > 0.4 || abs(shadows) > 0.4
            || abs(contrast) > 0.4 || abs(temperature) > 0.4 || abs(saturation) > 0.4
            || hsl.isModified
    }

    var isModified: Bool {
        guard type != .none && hasLocalAdjustments else { return false }
        if type == .brush {
            return !brushStrokes.isEmpty
        }
        return true
    }

    mutating func reset() {
        self = .neutral
    }
}

// MARK: - Complete Lightroom-Grade Edit Parameters

struct EditParameters: Equatable, Sendable {
    // 0. Crop & Geometry
    var crop: CropParameters = .identity

    // 1. Light (6 sliders)
    var exposure: Double = 0.0       // -2.0 ... +2.0 EV
    var contrast: Double = 0.0       // -100 ... +100
    var highlights: Double = 0.0     // -100 ... +100
    var shadows: Double = 0.0        // -100 ... +100
    var whites: Double = 0.0         // -100 ... +100
    var blacks: Double = 0.0         // -100 ... +100

    // 2. Color (4 sliders)
    var temperature: Double = 0.0    // -100 ... +100
    var tint: Double = 0.0           // -100 ... +100
    var vibrance: Double = 0.0       // -100 ... +100
    var saturation: Double = 0.0     // -100 ... +100

    // 3. HSL Color Mixer (8 colors × Hue/Sat/Lum = 24 controls)
    var hsl: HSLParameters = .neutral

    // 4. Tone Curve (Master + R/G/B)
    var toneCurve: ToneCurveParameters = .identity

    // 5. Color Grading (3-Way Wheels + Balance)
    var colorGrading: ColorGradingParameters = .neutral

    // 6. Effects & Detail (6 sliders)
    var texture: Double = 0.0        // -100 ... +100
    var clarity: Double = 0.0        // -100 ... +100
    var dehaze: Double = 0.0         // -100 ... +100
    var vignette: Double = 0.0       // -100 ... +100
    var grain: Double = 0.0          // 0 ... +100
    var sharpening: Double = 0.0     // 0 ... +100

    // 7. Local Multi-Layer AI Subject, Gradient & Brush Masking
    var masks: [MaskParameters] = []

    static let `default` = EditParameters()

    var isLightModified: Bool {
        abs(exposure) > 0.005 || abs(contrast) > 0.4 || abs(highlights) > 0.4
            || abs(shadows) > 0.4 || abs(whites) > 0.4 || abs(blacks) > 0.4
    }

    var isColorModified: Bool {
        abs(temperature) > 0.4 || abs(tint) > 0.4 || abs(vibrance) > 0.4 || abs(saturation) > 0.4
    }

    var isEffectsModified: Bool {
        abs(texture) > 0.4 || abs(clarity) > 0.4 || abs(dehaze) > 0.4
            || abs(vignette) > 0.4 || grain > 0.4 || sharpening > 0.4
    }

    var hasActiveMasks: Bool {
        masks.contains { $0.isEnabled && $0.isModified }
    }

    var isColorOrToneModified: Bool {
        isLightModified || isColorModified || hsl.isModified
            || toneCurve.isModified || colorGrading.isModified
            || isEffectsModified || hasActiveMasks
    }

    var isModified: Bool {
        self != .default
    }

    var colorRecipe: ColorRecipe {
        ColorRecipe(
            exposure: exposure,
            contrast: contrast,
            highlights: highlights,
            shadows: shadows,
            whites: whites,
            blacks: blacks,
            temperature: temperature,
            tint: tint,
            vibrance: vibrance,
            saturation: saturation,
            hsl: hsl,
            toneCurve: toneCurve,
            colorGrading: colorGrading,
            texture: texture,
            clarity: clarity,
            dehaze: dehaze,
            vignette: vignette,
            grain: grain,
            sharpening: sharpening
        )
    }

    mutating func apply(recipe: ColorRecipe) {
        exposure = recipe.exposure
        contrast = recipe.contrast
        highlights = recipe.highlights
        shadows = recipe.shadows
        whites = recipe.whites
        blacks = recipe.blacks
        temperature = recipe.temperature
        tint = recipe.tint
        vibrance = recipe.vibrance
        saturation = recipe.saturation
        hsl = recipe.hsl
        toneCurve = recipe.toneCurve
        colorGrading = recipe.colorGrading
        texture = recipe.texture
        clarity = recipe.clarity
        dehaze = recipe.dehaze
        vignette = recipe.vignette
        grain = recipe.grain
        sharpening = recipe.sharpening
    }

    mutating func reset() {
        self = .default
    }
}
