import Foundation

/// Serializable snapshot of all color, light, HSL, tone curve, color grading, and detail adjustments
/// (intentionally excludes crop/rotation so pasting onto another photo preserves its framing).
struct ColorRecipe: Equatable, Codable, Sendable {
    var exposure: Double = 0.0
    var contrast: Double = 0.0
    var highlights: Double = 0.0
    var shadows: Double = 0.0
    var whites: Double = 0.0
    var blacks: Double = 0.0
    var temperature: Double = 0.0
    var tint: Double = 0.0
    var vibrance: Double = 0.0
    var saturation: Double = 0.0
    var hsl: HSLParameters = .neutral
    var toneCurve: ToneCurveParameters = .identity
    var colorGrading: ColorGradingParameters = .neutral
    var texture: Double = 0.0
    var clarity: Double = 0.0
    var dehaze: Double = 0.0
    var vignette: Double = 0.0
    var grain: Double = 0.0
    var sharpening: Double = 0.0
}

struct SavedPreset: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    var name: String
    var subtitle: String? = nil
    let createdAt: Date
    let recipe: ColorRecipe
    var aiMasks: [MaskParameters]? = nil
    var isBuiltIn: Bool = false

    var isSmartAI: Bool {
        !(aiMasks ?? []).isEmpty
    }
}

@MainActor
final class PresetStore: ObservableObject {
    static let shared = PresetStore()

    @Published private(set) var copiedRecipe: ColorRecipe?
    @Published private(set) var userPresets: [SavedPreset] = []

    private static let storageKey = "RawDirect.SavedPresets.v1"

    private init() {
        loadUserPresets()
    }

    var smartAIPresets: [SavedPreset] {
        [
            Self.makeMoodyCafeAIPreset(),
            Self.makeUrbanPopAIPreset(),
            Self.makeAiryPortraitAIPreset()
        ]
    }

    var builtInPresets: [SavedPreset] {
        [
            Self.makeAiryJapanesePreset(),
            Self.makeWarmFilmPreset(),
            Self.makeHighContrastBWPreset()
        ]
    }

    // MARK: - Copy / Paste Clipboard

    func copy(from parameters: EditParameters) {
        copiedRecipe = parameters.colorRecipe
    }

    // MARK: - Custom User Presets

    func savePreset(name: String, from parameters: EditParameters) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let preset = SavedPreset(
            id: UUID(),
            name: trimmed,
            createdAt: Date(),
            recipe: parameters.colorRecipe,
            isBuiltIn: false
        )
        userPresets.insert(preset, at: 0)
        persistUserPresets()
    }

    func deletePreset(_ preset: SavedPreset) {
        guard !preset.isBuiltIn else { return }
        userPresets.removeAll { $0.id == preset.id }
        persistUserPresets()
    }

    private func loadUserPresets() {
        guard let data = UserDefaults.standard.data(forKey: Self.storageKey),
              let decoded = try? JSONDecoder().decode([SavedPreset].self, from: data) else {
            userPresets = []
            return
        }
        userPresets = decoded
    }

    private func persistUserPresets() {
        if let encoded = try? JSONEncoder().encode(userPresets) {
            UserDefaults.standard.set(encoded, forKey: Self.storageKey)
        }
    }

    // MARK: - AI Smart Layered Presets (Subject + Inverted Background Auto-Masking)

    private static func makeMoodyCafeAIPreset() -> SavedPreset {
        var bgMask = MaskParameters()
        bgMask.type = .subject
        bgMask.invert = true
        bgMask.feather = 15
        bgMask.exposure = -0.32
        bgMask.highlights = -22
        bgMask.shadows = -20
        bgMask.saturation = -18
        bgMask.temperature = -2

        var subjectHSL = HSLParameters.neutral
        subjectHSL[.red] = HSLChannelAdjustment(hue: 0, saturation: 14, luminance: -2)
        subjectHSL[.orange] = HSLChannelAdjustment(hue: -2, saturation: 12, luminance: -4)
        subjectHSL[.yellow] = HSLChannelAdjustment(hue: -3, saturation: 6, luminance: -2)
        subjectHSL[.green] = HSLChannelAdjustment(hue: -3, saturation: 8, luminance: -4)

        var subjectMask = MaskParameters()
        subjectMask.type = .subject
        subjectMask.invert = false
        subjectMask.feather = 15
        subjectMask.exposure = 0.04
        subjectMask.contrast = 14
        subjectMask.highlights = -6
        subjectMask.temperature = 0
        subjectMask.saturation = 4
        subjectMask.hsl = subjectHSL

        let recipe = ColorRecipe(
            exposure: -0.30,
            contrast: 24,
            highlights: -30,
            shadows: -28,
            whites: 6,
            blacks: -24,
            clarity: 10,
            vignette: -20
        )

        return SavedPreset(
            id: UUID(uuidString: "22222222-2222-2222-2222-222222222201")!,
            name: L("暗黑美食"),
            subtitle: L("AI 自動壓暗背景去雜色，提亮食物與咖啡暖光"),
            createdAt: .distantPast,
            recipe: recipe,
            aiMasks: [bgMask, subjectMask],
            isBuiltIn: true
        )
    }

    private static func makeUrbanPopAIPreset() -> SavedPreset {
        var bgMask = MaskParameters()
        bgMask.type = .subject
        bgMask.invert = true
        bgMask.feather = 55
        bgMask.exposure = -0.35
        bgMask.contrast = 8
        bgMask.saturation = -55
        bgMask.temperature = -6

        var subjectMask = MaskParameters()
        subjectMask.type = .subject
        subjectMask.invert = false
        subjectMask.feather = 36
        subjectMask.exposure = 0.08
        subjectMask.contrast = 12
        subjectMask.saturation = 14

        let recipe = ColorRecipe(
            contrast: 14,
            highlights: -18,
            blacks: -6,
            clarity: 8,
            vignette: -14
        )

        return SavedPreset(
            id: UUID(uuidString: "22222222-2222-2222-2222-222222222202")!,
            name: L("街拍留色"),
            subtitle: L("AI 背景轉冷灰低飽和，主角色彩立體跳出"),
            createdAt: .distantPast,
            recipe: recipe,
            aiMasks: [bgMask, subjectMask],
            isBuiltIn: true
        )
    }

    private static func makeAiryPortraitAIPreset() -> SavedPreset {
        var bgMask = MaskParameters()
        bgMask.type = .subject
        bgMask.invert = true
        bgMask.feather = 40
        bgMask.exposure = -0.22
        bgMask.contrast = -12
        bgMask.saturation = -18

        var subjectMask = MaskParameters()
        subjectMask.type = .subject
        subjectMask.invert = false
        subjectMask.feather = 32
        subjectMask.exposure = 0.20
        subjectMask.shadows = 18
        subjectMask.temperature = 6
        subjectMask.saturation = 4

        let recipe = ColorRecipe(
            highlights: -20,
            shadows: 22,
            vibrance: 6,
            clarity: -6
        )

        return SavedPreset(
            id: UUID(uuidString: "22222222-2222-2222-2222-222222222203")!,
            name: L("柔光人像"),
            subtitle: L("AI 柔化背景反差，人物膚色通透自然"),
            createdAt: .distantPast,
            recipe: recipe,
            aiMasks: [bgMask, subjectMask],
            isBuiltIn: true
        )
    }

    // MARK: - Tasteful Built-In Starter Looks

    private static func makeAiryJapanesePreset() -> SavedPreset {
        var hsl = HSLParameters.neutral
        hsl[.blue] = HSLChannelAdjustment(hue: -14, saturation: -8, luminance: 14)
        hsl[.green] = HSLChannelAdjustment(hue: 12, saturation: -18, luminance: 10)
        hsl[.orange] = HSLChannelAdjustment(hue: 0, saturation: -6, luminance: 8)

        var grading = ColorGradingParameters.neutral
        grading.highlights = ColorWheelValue(hue: 205, saturation: 0.14, luminance: 0.04)

        let recipe = ColorRecipe(
            exposure: 0.25,
            contrast: -12,
            highlights: -26,
            shadows: 28,
            whites: 10,
            blacks: 8,
            temperature: -6,
            tint: 2,
            vibrance: 10,
            saturation: -8,
            hsl: hsl,
            colorGrading: grading,
            clarity: -6
        )
        return SavedPreset(
            id: UUID(uuidString: "11111111-1111-1111-1111-111111111101")!,
            name: L("日系清透"),
            createdAt: .distantPast,
            recipe: recipe,
            isBuiltIn: true
        )
    }

    private static func makeWarmFilmPreset() -> SavedPreset {
        var hsl = HSLParameters.neutral
        hsl[.green] = HSLChannelAdjustment(hue: -18, saturation: -22, luminance: -6)
        hsl[.yellow] = HSLChannelAdjustment(hue: -10, saturation: -8, luminance: 4)

        var grading = ColorGradingParameters.neutral
        grading.shadows = ColorWheelValue(hue: 195, saturation: 0.16, luminance: 0.0)
        grading.highlights = ColorWheelValue(hue: 42, saturation: 0.20, luminance: 0.0)

        let recipe = ColorRecipe(
            exposure: 0.05,
            contrast: 12,
            highlights: -22,
            shadows: 14,
            whites: -6,
            blacks: 10,
            temperature: 14,
            tint: 4,
            vibrance: 8,
            saturation: -4,
            hsl: hsl,
            colorGrading: grading,
            vignette: -14,
            grain: 18
        )
        return SavedPreset(
            id: UUID(uuidString: "11111111-1111-1111-1111-111111111102")!,
            name: L("暖調底片"),
            createdAt: .distantPast,
            recipe: recipe,
            isBuiltIn: true
        )
    }

    private static func makeHighContrastBWPreset() -> SavedPreset {
        let recipe = ColorRecipe(
            exposure: 0.0,
            contrast: 32,
            highlights: -18,
            shadows: 12,
            whites: 18,
            blacks: -18,
            saturation: -100,
            clarity: 22,
            vignette: -18,
            grain: 22,
            sharpening: 15
        )
        return SavedPreset(
            id: UUID(uuidString: "11111111-1111-1111-1111-111111111103")!,
            name: L("高對比黑白"),
            createdAt: .distantPast,
            recipe: recipe,
            isBuiltIn: true
        )
    }
}
