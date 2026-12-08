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
    let createdAt: Date
    let recipe: ColorRecipe
    var isBuiltIn: Bool = false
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
