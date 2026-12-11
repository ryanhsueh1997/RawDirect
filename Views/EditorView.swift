import CoreImage
import SwiftUI
import UIKit

private enum EditorPanel: String, CaseIterable, Identifiable {
    case presets = "濾鏡"
    case crop = "裁切"
    case light = "光線"
    case color = "色彩"
    case mask = "遮色片"
    case effects = "效果"

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .presets: return "camera.filters"
        case .crop: return "crop.rotate"
        case .light: return "sun.max"
        case .color: return "paintpalette"
        case .mask: return "circle.lefthalf.filled"
        case .effects: return "sparkles"
        }
    }

    func hasEdits(in params: EditParameters) -> Bool {
        switch self {
        case .presets: return false
        case .crop: return params.crop.isModified
        case .light: return params.isLightModified || params.toneCurve.isModified
        case .color: return params.isColorModified || params.hsl.isModified || params.colorGrading.isModified
        case .mask: return params.hasActiveMasks
        case .effects: return params.isEffectsModified
        }
    }
}

private enum GeometryDialMode: String, CaseIterable, Identifiable {
    case angle = "水平角度"
    case vertical = "垂直透視"
    case horizontal = "水平透視"
    case aspect = "長寬比"
    case scale = "縮放"

    var id: String { rawValue }

    var shortLabel: String {
        switch self {
        case .angle: return L("角度")
        case .vertical: return L("垂直")
        case .horizontal: return L("水平")
        case .aspect: return L("長寬比")
        case .scale: return L("縮放")
        }
    }

    var localizedTitle: String { L(rawValue) }

    var symbol: String {
        switch self {
        case .angle: return "level"
        case .vertical: return "trapezoid.and.line.horizontal"
        case .horizontal: return "trapezoid.and.line.vertical"
        case .aspect: return "aspectratio"
        case .scale: return "arrow.up.left.and.arrow.down.right"
        }
    }

    var range: ClosedRange<Double> {
        switch self {
        case .angle, .vertical, .horizontal: return -45.0...45.0
        case .aspect: return -50.0...50.0
        case .scale: return 0.0...50.0
        }
    }

    func value(in crop: CropParameters) -> Double {
        switch self {
        case .angle: return crop.straightenAngle
        case .vertical: return crop.verticalPerspective
        case .horizontal: return crop.horizontalPerspective
        case .aspect: return crop.aspectAdjust
        case .scale: return crop.scaleAdjust
        }
    }

    func setValue(_ v: Double, in crop: inout CropParameters) {
        switch self {
        case .angle: crop.straightenAngle = v
        case .vertical: crop.verticalPerspective = v
        case .horizontal: crop.horizontalPerspective = v
        case .aspect: crop.aspectAdjust = v
        case .scale: crop.scaleAdjust = v
        }
    }

    func formatted(_ v: Double) -> String {
        switch self {
        case .angle:
            return abs(v) < 0.05 ? "0.0°" : String(format: "%+.1f°", v)
        case .vertical, .horizontal, .aspect:
            let r = Int(v.rounded())
            return r == 0 ? "0" : String(format: "%+d", r)
        case .scale:
            let pct = Int((100.0 + v * 1.2).rounded())
            return "\(pct)%"
        }
    }
}

private struct ExportSheetPayload: Identifiable {
    let id = UUID()
    let previewImage: UIImage
}

private enum CropSubMode: String, CaseIterable, Identifiable {
    case crop = "裁切"
    case geometry = "幾何"

    var id: String { rawValue }
}

private enum ColorSubMode: String, CaseIterable, Identifiable {
    case basic = "基本"
    case singleColor = "單色微調"
    case wheels = "色輪"

    var id: String { rawValue }
}

private enum MaskSubMode: String, CaseIterable, Identifiable {
    case basic = "基本"
    case hsl = "單色微調"

    var id: String { rawValue }
}

private enum CurveChannelType: String, CaseIterable, Identifiable {
    case master = "RGB"
    case red = "R"
    case green = "G"
    case blue = "B"

    var id: String { rawValue }

    var color: Color {
        switch self {
        case .master: return .white
        case .red: return Color(red: 1.0, green: 0.34, blue: 0.34)
        case .green: return Color(red: 0.32, green: 0.90, blue: 0.45)
        case .blue: return Color(red: 0.32, green: 0.62, blue: 1.0)
        }
    }
}

private enum GradingZone: String, CaseIterable, Identifiable {
    case shadows = "陰影"
    case midtones = "中間調"
    case highlights = "高光"

    var id: String { rawValue }
}

private extension HSLColorChannel {
    var swiftUIColor: Color {
        Color(hue: centerHue / 360.0, saturation: 0.85, brightness: 0.95)
    }

    var hueGradient: LinearGradient {
        let lowHue = (centerHue - 35 + 360).truncatingRemainder(dividingBy: 360) / 360.0
        let midHue = centerHue / 360.0
        let highHue = (centerHue + 35).truncatingRemainder(dividingBy: 360) / 360.0
        return LinearGradient(
            colors: [
                Color(hue: lowHue, saturation: 0.85, brightness: 0.92),
                Color(hue: midHue, saturation: 0.85, brightness: 0.92),
                Color(hue: highHue, saturation: 0.85, brightness: 0.92)
            ],
            startPoint: .leading,
            endPoint: .trailing
        )
    }

    var saturationGradient: LinearGradient {
        LinearGradient(
            colors: [Color(white: 0.28), swiftUIColor],
            startPoint: .leading,
            endPoint: .trailing
        )
    }

    var luminanceGradient: LinearGradient {
        LinearGradient(
            colors: [Color(white: 0.12), swiftUIColor, Color(white: 0.92)],
            startPoint: .leading,
            endPoint: .trailing
        )
    }
}

struct EditorView: View {
    let item: RAWPhotoItem
    var onDelete: ((RAWPhotoItem) async -> Bool)? = nil

    @Environment(\.dismiss) private var dismiss
    @StateObject private var storeManager = StoreManager.shared
    @StateObject private var presetStore = PresetStore.shared
    @State private var activePreset: SavedPreset?
    @State private var presetIntensity: Double = 0.65
    @State private var proxy: LoadedRAWProxy?
    @State private var metadata = PhotoMetadata()
    @State private var liveHistogram = RGBHistogramData.empty
    @State private var isShowingMiniHistogram = false
    @State private var isShowingInfoSheet = false
    @State private var isShowingPaywall = false
    @State private var isShowingPresetSheet = false
    @State private var exportSheetPayload: ExportSheetPayload?
    @State private var exportFrameOptions = ExportFrameOptions.default
    @State private var isGeneratingAIMask = false
    @State private var isShowingMaskOverlay = false
    @State private var isDraggingGradientHandle = false
    @State private var isBrushEraser = false
    @State private var selectedMaskID: UUID?
    @State private var maskSubMode: MaskSubMode = .basic
    @State private var selectedMaskHSLChannel: HSLColorChannel = .red

    // Pinch-to-Zoom & Pan state (1.0x ... 6.0x)
    @State private var zoomScale: CGFloat = 1.0
    @State private var lastZoomScale: CGFloat = 1.0
    @State private var panOffset: CGSize = .zero
    @State private var lastPanOffset: CGSize = .zero
    @State private var isShowingDeleteConfirm = false
    @State private var isDeleting = false
    @State private var isAutoApplied = false
    @State private var isAutoHorizonApplied = false
    @State private var isAutoGeometryApplied = false
    @State private var isDraggingGeometry = false
    @State private var parameters = EditParameters.default

    // LR-style panel state
    @State private var selectedPanel: EditorPanel = .light
    @State private var cropSubMode: CropSubMode = .crop
    @State private var isGuidedUprightActive = false
    @State private var isDraggingGuideLine = false
    @State private var isShowingToneCurve = false
    @State private var colorSubMode: ColorSubMode = .basic
    @State private var selectedHSLChannel: HSLColorChannel = .red
    @State private var selectedCurveChannel: CurveChannelType = .master
    @State private var selectedGradingZone: GradingZone = .shadows

    @State private var previewImage: CIImage?
    @State private var isShowingOriginal = false
    @State private var isLoading = true
    @State private var isExporting = false
    @State private var toastMessage: String?
    @State private var alertTitle = ""
    @State private var alertMessage: String?

    private let accentAmber = Color(red: 0.95, green: 0.72, blue: 0.30)
    private let ivoryWhite = Color(red: 0.96, green: 0.95, blue: 0.93)
    private let dockBg = Color(red: 0.06, green: 0.06, blue: 0.07)

    var body: some View {
        VStack(spacing: 0) {
            topBar
            previewCanvas
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
            proControlDock
        }
        .background(Color.black.ignoresSafeArea())
        .overlay(alignment: .top) {
            if let toastMessage {
                HStack(spacing: 7) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(accentAmber)
                    Text(toastMessage)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.white)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().stroke(.white.opacity(0.14), lineWidth: 0.5))
                .padding(.top, 56)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .navigationBarBackButtonHidden(true)
        .toolbar(.hidden, for: .navigationBar)
        .task(id: item.url) {
            await loadRAW()
        }
        .sheet(isPresented: $isShowingInfoSheet) {
            PhotoInfoSheet(
                item: item,
                metadata: metadata,
                decodeMode: proxy?.decodeMode ?? .standardImage,
                histogram: liveHistogram
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $isShowingPaywall) {
            PaywallView()
        }
        .sheet(item: $exportSheetPayload) { payload in
            ExportSheetView(
                previewImage: payload.previewImage,
                metadata: metadata,
                isExporting: isExporting,
                isPro: storeManager.isPro,
                frameOptions: $exportFrameOptions,
                onUpgradeTap: {
                    exportSheetPayload = nil
                    isShowingPaywall = true
                },
                onExport: {
                    performExportWithCurrentOptions()
                }
            )
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $isShowingPresetSheet) {
            PresetSheetView(currentParameters: parameters) { preset in
                applyPreset(preset, intensity: 0.65)
            }
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .confirmationDialog(
            LF("永久刪除 %@？", item.fileName),
            isPresented: $isShowingDeleteConfirm,
            titleVisibility: .visible
        ) {
            Button("永久刪除原檔", role: .destructive) {
                performDelete()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("外接記憶卡檔案刪除後將無法復原。")
        }
        .alert(alertTitle, isPresented: Binding(
            get: { alertMessage != nil },
            set: { if !$0 { alertMessage = nil } }
        )) {
            Button("確定", role: .cancel) {}
        } message: {
            Text(alertMessage ?? "")
        }
    }

    // MARK: - Minimal Decluttered Top Bar (Photomator / Apple Pro Style)

    private var topBar: some View {
        HStack(spacing: 10) {
            Button {
                dismiss()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 34, height: 34)
                    .background(.white.opacity(0.08), in: Circle())
            }

            VStack(alignment: .leading, spacing: 1) {
                Text(item.fileName)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                HStack(spacing: 5) {
                    Text(proxy?.decodeMode.badgeText ?? item.fileExtension)
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .foregroundStyle(proxy?.decodeMode == .embeddedPreview ? Color.cyan : accentAmber)
                    if metadata.aperture != nil || metadata.iso != nil {
                        Text("• \(metadata.formattedAperture) \(metadata.formattedShutter) ISO \(metadata.formattedISO)")
                            .font(.system(size: 9.5, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.45))
                            .lineLimit(1)
                    } else {
                        Text("• \(item.formattedFileSize)")
                            .font(.system(size: 9.5, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.45))
                    }
                }
            }

            Spacer(minLength: 6)

            // Reset (subtle unless modified)
            Button {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                parameters.reset()
                selectedMaskID = nil
                isShowingMaskOverlay = false
                isBrushEraser = false
                isAutoApplied = false
                isAutoHorizonApplied = false
                isAutoGeometryApplied = false
                updatePreview()
            } label: {
                Image(systemName: "arrow.counterclockwise")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(parameters.isModified ? .white : .white.opacity(0.25))
                    .frame(width: 32, height: 32)
            }
            .disabled(!parameters.isModified || isExporting)
            .accessibilityLabel("重置全部")

            // Clean overflow menu: Copy/Paste, Presets, Info/EXIF, Live Histogram toggle, Delete
            Menu {
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    presetStore.copy(from: parameters)
                    showToast(L("已複製調色參數"))
                } label: {
                    Label(L("複製調色參數"), systemImage: "doc.on.doc")
                }
                .disabled(!parameters.isColorOrToneModified)

                if let copied = presetStore.copiedRecipe {
                    Button {
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                        parameters.apply(recipe: copied)
                        isAutoApplied = false
                        updatePreview()
                        showToast(L("已貼上調色參數"))
                    } label: {
                        Label(L("貼上調色參數"), systemImage: "doc.on.clipboard")
                    }
                }

                Button {
                    isShowingPresetSheet = true
                } label: {
                    Label(L("預設與風格…"), systemImage: "wand.and.stars")
                }

                Divider()

                Button {
                    openInfoSheet()
                } label: {
                    Label("相片資訊與 EXIF", systemImage: "info.circle")
                }

                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        isShowingMiniHistogram.toggle()
                        if isShowingMiniHistogram, let current = previewImage {
                            liveHistogram = RAWProcessingEngine.shared.computeHistogram(for: current)
                        }
                    }
                } label: {
                    Label(isShowingMiniHistogram ? L("隱藏浮動直方圖") : L("顯示浮動直方圖"), systemImage: "chart.bar.xaxis")
                }

                if onDelete != nil {
                    Divider()
                    Button(role: .destructive) {
                        isShowingDeleteConfirm = true
                    } label: {
                        Label("永久刪除記憶卡原檔", systemImage: "trash")
                    }
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.system(size: 17, weight: .regular))
                    .foregroundStyle(.white.opacity(0.85))
                    .frame(width: 32, height: 32)
            }
            .disabled(proxy == nil || isExporting)

            // Refined Ivory Export Pill
            Button {
                exportImage()
            } label: {
                HStack(spacing: 4) {
                    if isExporting {
                        ProgressView()
                            .tint(.black)
                            .scaleEffect(0.7)
                    } else {
                        Text("匯出")
                            .font(.system(size: 13, weight: .semibold))
                    }
                }
                .foregroundStyle(.black)
                .padding(.horizontal, 15)
                .frame(height: 32)
                .background(ivoryWhite, in: Capsule())
            }
            .disabled(proxy == nil || isExporting)
            .opacity(proxy == nil ? 0.45 : 1.0)
        }
        .padding(.horizontal, 14)
        .frame(height: 50)
        .background(Color.black)
    }

    // MARK: - Preview Canvas (Pinch-to-Zoom 1x–6x + LR Interactive Mask Handles + Brush)

    private var activeMaskIndex: Int? {
        if let id = selectedMaskID, let idx = parameters.masks.firstIndex(where: { $0.id == id }) {
            return idx
        }
        return parameters.masks.indices.last
    }

    private var activeMask: MaskParameters? {
        guard let idx = activeMaskIndex else { return nil }
        return parameters.masks[idx]
    }

    private var activeMaskBinding: Binding<MaskParameters>? {
        guard let idx = activeMaskIndex else { return nil }
        let targetID = parameters.masks[idx].id
        return Binding<MaskParameters>(
            get: {
                if let current = parameters.masks.first(where: { $0.id == targetID }) {
                    return current
                }
                return MaskParameters(type: .none)
            },
            set: { newValue in
                if let currentIdx = parameters.masks.firstIndex(where: { $0.id == targetID }) {
                    parameters.masks[currentIdx] = newValue
                }
            }
        )
    }

    private var isInteractiveCanvasOverlayActive: Bool {
        if selectedPanel == .crop && cropSubMode == .geometry && isGuidedUprightActive && !isShowingOriginal {
            return true
        }
        guard selectedPanel == .mask, !isShowingOriginal, let active = activeMask, active.isEnabled else {
            return false
        }
        return active.type == .linearSky || active.type == .radial || active.type == .brush
    }

    private var previewCanvas: some View {
        GeometryReader { stageGeo in
            ZStack {
                Color.black

                if let previewImage {
                    ZStack {
                        MetalImageView(image: previewImage)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .contentShape(Rectangle())
                            .onTapGesture(count: 2) {
                                guard !(selectedPanel == .mask && activeMask?.type == .brush && activeMask?.isEnabled == true) else { return }
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                                    if zoomScale > 1.05 {
                                        resetZoom()
                                    } else {
                                        zoomScale = 2.5
                                        lastZoomScale = 2.5
                                    }
                                }
                            }
                            .onLongPressGesture(minimumDuration: 0.25, maximumDistance: 30, pressing: { pressing in
                                guard !isInteractiveCanvasOverlayActive else { return }
                                if isShowingOriginal != pressing {
                                    if pressing {
                                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                    }
                                    isShowingOriginal = pressing
                                    updatePreview()
                                }
                            }, perform: {})

                        if selectedPanel == .crop && !isShowingOriginal {
                            CropGridOverlay(
                                imageSize: previewImage.extent.size,
                                dense: isDraggingGeometry || cropSubMode == .geometry
                            )
                            .allowsHitTesting(false)

                            if cropSubMode == .geometry && isGuidedUprightActive {
                                GuidedUprightOverlay(
                                    imageSize: previewImage.extent.size,
                                    guideLines: $parameters.crop.guideLines,
                                    isDragging: $isDraggingGuideLine,
                                    onChange: updatePreview
                                )
                            }
                        }

                        if selectedPanel == .mask, !isShowingOriginal,
                           let maskBinding = activeMaskBinding,
                           maskBinding.wrappedValue.isEnabled {
                            if maskBinding.wrappedValue.type == .linearSky {
                                LinearGradientHandleOverlay(
                                    imageSize: previewImage.extent.size,
                                    mask: maskBinding,
                                    isDragging: $isDraggingGradientHandle,
                                    onChange: updatePreview
                                )
                            } else if maskBinding.wrappedValue.type == .radial {
                                RadialGradientHandleOverlay(
                                    imageSize: previewImage.extent.size,
                                    mask: maskBinding,
                                    isDragging: $isDraggingGradientHandle,
                                    onChange: updatePreview
                                )
                            } else if maskBinding.wrappedValue.type == .brush {
                                BrushCanvasOverlay(
                                    imageSize: previewImage.extent.size,
                                    mask: maskBinding,
                                    isEraser: isBrushEraser,
                                    isPainting: $isDraggingGradientHandle,
                                    onChange: updatePreview
                                )
                            }
                        }
                    }
                    .scaleEffect(zoomScale)
                    .offset(panOffset)
                    .simultaneousGesture(
                        MagnificationGesture()
                            .onChanged { value in
                                let proposed = lastZoomScale * value
                                zoomScale = max(0.95, min(6.0, proposed))
                            }
                            .onEnded { _ in
                                if zoomScale < 1.03 {
                                    withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                                        resetZoom()
                                    }
                                } else {
                                    zoomScale = min(6.0, zoomScale)
                                    lastZoomScale = zoomScale
                                    clampPanOffset(in: stageGeo.size)
                                }
                            }
                    )
                    .simultaneousGesture(
                        DragGesture(minimumDistance: 6)
                            .onChanged { value in
                                guard zoomScale > 1.02, !isInteractiveCanvasOverlayActive else { return }
                                let proposed = CGSize(
                                    width: lastPanOffset.width + value.translation.width,
                                    height: lastPanOffset.height + value.translation.height
                                )
                                panOffset = clampedPan(proposed, in: stageGeo.size, scale: zoomScale)
                            }
                            .onEnded { _ in
                                guard zoomScale > 1.02, !isInteractiveCanvasOverlayActive else { return }
                                lastPanOffset = panOffset
                            }
                    )
                } else if isLoading {
                    VStack(spacing: 10) {
                        ProgressView().tint(.white)
                        Text("載入相片中…")
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.5))
                    }
                } else {
                    ContentUnavailableView(
                        "無法載入相片",
                        systemImage: "exclamationmark.triangle",
                        description: Text("請確認檔案是否存在或格式受 iOS 支援。")
                    )
                }
            }
            .clipped()
        }
        .overlay(alignment: .topLeading) {
            if zoomScale > 1.03 {
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                        resetZoom()
                    }
                } label: {
                    Text(String(format: "%.1f×", zoomScale))
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(.ultraThinMaterial, in: Capsule())
                        .overlay(Capsule().stroke(.white.opacity(0.2), lineWidth: 0.5))
                }
                .padding(10)
            }
        }
        .overlay(alignment: .topTrailing) {
            if isShowingMiniHistogram && !isShowingOriginal && !liveHistogram.red.isEmpty {
                RGBHistogramView(data: liveHistogram)
                    .frame(width: 112, height: 46)
                    .padding(10)
                    .onTapGesture {
                        openInfoSheet()
                    }
                    .transition(.opacity)
            }
        }
        .overlay(alignment: .top) {
            if isShowingOriginal {
                Text("原圖")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay(Capsule().stroke(.white.opacity(0.2), lineWidth: 0.5))
                    .padding(.top, 10)
                    .allowsHitTesting(false)
            }
        }
    }

    // MARK: - Flagship Control Dock (Locked Height: 294pt)

    private var proControlDock: some View {
        VStack(spacing: 0) {
            Group {
                switch selectedPanel {
                case .presets:
                    presetsInlinePanel
                case .crop:
                    cropGeometryPanel
                case .light:
                    lightPanelContainer
                case .color:
                    colorPanelContainer
                case .mask:
                    maskPanel
                case .effects:
                    effectsPanel
                }
            }
            .frame(height: 240)

            Rectangle()
                .fill(.white.opacity(0.08))
                .frame(height: 0.5)

            // Bottom 5-Button LR Toolbar: 自動 | 裁切 | 光線 | 色彩 | 效果
            HStack(spacing: 0) {
                Button {
                    applyAutoEnhance()
                } label: {
                    VStack(spacing: 4) {
                        ZStack(alignment: .topTrailing) {
                            Image(systemName: "wand.and.stars")
                                .font(.system(size: 16, weight: isAutoApplied ? .semibold : .regular))
                                .foregroundStyle(isAutoApplied ? accentAmber : .white.opacity(0.75))
                            if isAutoApplied {
                                Circle()
                                    .fill(accentAmber)
                                    .frame(width: 5, height: 5)
                                    .offset(x: 6, y: -2)
                            }
                        }
                        Text("自動")
                            .font(.system(size: 10, weight: isAutoApplied ? .semibold : .regular))
                            .foregroundStyle(isAutoApplied ? accentAmber : .white.opacity(0.65))
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 52)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(proxy == nil || isExporting)

                ForEach(EditorPanel.allCases) { panel in
                    let isSelected = panel == selectedPanel
                    let modified = panel.hasEdits(in: parameters)

                    Button {
                        UISelectionFeedbackGenerator().selectionChanged()
                        let wasShowingOverlay = isShowingMaskOverlay
                        selectedPanel = panel
                        if panel != .mask && wasShowingOverlay {
                            isShowingMaskOverlay = false
                            updatePreview()
                        }
                    } label: {
                        VStack(spacing: 4) {
                            ZStack(alignment: .topTrailing) {
                                Image(systemName: panel.symbol)
                                    .font(.system(size: 16, weight: isSelected ? .semibold : .regular))
                                    .foregroundStyle(isSelected ? .white : .white.opacity(0.48))

                                if modified {
                                    Circle()
                                        .fill(accentAmber)
                                        .frame(width: 4.5, height: 4.5)
                                        .offset(x: 6, y: -2)
                                }
                            }
                            Text(L(panel.rawValue))
                                .font(.system(size: 10, weight: isSelected ? .semibold : .regular))
                                .foregroundStyle(isSelected ? .white : .white.opacity(0.45))
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 52)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .frame(height: 54)
        }
        .background(
            dockBg
                .overlay(alignment: .top) {
                    Rectangle().fill(.white.opacity(0.1)).frame(height: 0.5)
                }
                .ignoresSafeArea(edges: .bottom)
        )
    }

    // MARK: - Panel 0: Inline Filters & AI Smart Presets + Live Intensity Slider

    private var presetsInlinePanel: some View {
        let allPresets = presetStore.smartAIPresets + presetStore.builtInPresets + presetStore.userPresets

        return VStack(spacing: 12) {
            // Top Row: Active Preset + Intensity % + Manage/Save Button
            HStack {
                if let active = activePreset {
                    HStack(spacing: 6) {
                        Text(active.name)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white)
                        Text("\(Int((presetIntensity * 100).rounded()))%")
                            .font(.system(size: 12, weight: .medium, design: .monospaced))
                            .foregroundStyle(accentAmber)
                    }
                } else {
                    Text(L("點選濾鏡套用風格"))
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.55))
                }

                Spacer()

                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    isShowingPresetSheet = true
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "slider.horizontal.3")
                            .font(.system(size: 11, weight: .semibold))
                        Text(L("管理預設"))
                            .font(.system(size: 11.5, weight: .semibold))
                    }
                    .foregroundStyle(.white.opacity(0.8))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.white.opacity(0.1), in: Capsule())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)

            // Live Intensity Slider (0% ... 100%)
            HStack(spacing: 10) {
                Text(L("強度"))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.65))
                Slider(
                    value: Binding(
                        get: { presetIntensity },
                        set: { newVal in
                            presetIntensity = newVal
                            if let active = activePreset {
                                applyPreset(active, intensity: newVal, showNotification: false)
                            }
                        }
                    ),
                    in: 0.0...1.0
                )
                .tint(accentAmber)
                .disabled(activePreset == nil)
            }
            .padding(.horizontal, 16)
            .opacity(activePreset == nil ? 0.35 : 1.0)

            // Horizontal Filter Cards
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    // Reset / Original Card
                    Button {
                        UISelectionFeedbackGenerator().selectionChanged()
                        activePreset = nil
                        presetIntensity = 0.65
                        parameters.apply(recipe: ColorRecipe())
                        parameters.masks = []
                        selectedMaskID = nil
                        updatePreview()
                    } label: {
                        VStack(spacing: 6) {
                            Image(systemName: "circle.slash")
                                .font(.system(size: 18, weight: .medium))
                                .foregroundStyle(activePreset == nil ? .black : .white.opacity(0.7))
                            Text(L("原圖"))
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(activePreset == nil ? .black : .white.opacity(0.8))
                        }
                        .frame(width: 72, height: 84)
                        .background(
                            activePreset == nil ? Color.white : Color.white.opacity(0.08),
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                        )
                    }
                    .buttonStyle(.plain)

                    ForEach(allPresets) { preset in
                        let isSelected = activePreset?.id == preset.id
                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            let defaultStrength = preset.isSmartAI ? 0.65 : 0.85
                            presetIntensity = defaultStrength
                            applyPreset(preset, intensity: defaultStrength, showNotification: true)
                        } label: {
                            VStack(spacing: 6) {
                                ZStack(alignment: .topTrailing) {
                                    Image(systemName: preset.isSmartAI ? "sparkles" : "camera.filters")
                                        .font(.system(size: 18, weight: .medium))
                                        .foregroundStyle(isSelected ? .black : (preset.isSmartAI ? accentAmber : .white.opacity(0.8)))
                                        .frame(width: 34, height: 26)
                                    if preset.isSmartAI {
                                        Text("AI")
                                            .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                                            .foregroundStyle(isSelected ? accentAmber : .black)
                                            .padding(.horizontal, 4)
                                            .padding(.vertical, 1)
                                            .background(isSelected ? Color.black : accentAmber, in: Capsule())
                                            .offset(x: 12, y: -6)
                                    }
                                }
                                Text(preset.name)
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(isSelected ? .black : .white.opacity(0.9))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.8)
                                    .padding(.horizontal, 6)
                            }
                            .frame(width: 86, height: 84)
                            .background(
                                isSelected ? Color.white : Color.white.opacity(0.08),
                                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .stroke(preset.isSmartAI && !isSelected ? accentAmber.opacity(0.35) : Color.clear, lineWidth: 0.8)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
            }

            Spacer(minLength: 0)
        }
    }

    private func applyPreset(_ preset: SavedPreset, intensity: Double, showNotification: Bool = true) {
        activePreset = preset
        let s = max(0.0, min(1.0, intensity))

        var scaledRecipe = preset.recipe
        scaledRecipe.exposure *= s
        scaledRecipe.contrast *= s
        scaledRecipe.highlights *= s
        scaledRecipe.shadows *= s
        scaledRecipe.whites *= s
        scaledRecipe.blacks *= s
        scaledRecipe.temperature *= s
        scaledRecipe.tint *= s
        scaledRecipe.vibrance *= s
        scaledRecipe.saturation *= s
        scaledRecipe.clarity *= s
        scaledRecipe.texture *= s
        scaledRecipe.dehaze *= s
        scaledRecipe.vignette *= s
        scaledRecipe.grain *= s
        scaledRecipe.sharpening *= s

        parameters.apply(recipe: scaledRecipe)
        isAutoApplied = false
        isAutoHorizonApplied = false
        isAutoGeometryApplied = false

        if let aiMasks = preset.aiMasks, !aiMasks.isEmpty {
            let avgLuma = proxy.map { RAWProcessingEngine.shared.measureAverageLuminance(for: $0.baseImage) } ?? 0.45
            let lumaFactor = max(0.65, min(1.20, 0.65 + (avgLuma - 0.20) * 1.10))

            let freshMasks: [MaskParameters] = aiMasks.map { template in
                var copy = template
                copy.id = UUID()
                let bgScale = copy.invert ? (s * lumaFactor) : s
                copy.exposure = max(-0.50, copy.exposure * bgScale)
                copy.highlights *= s
                copy.shadows *= s
                copy.contrast *= s
                copy.temperature *= s
                copy.saturation *= s
                for ch in HSLColorChannel.allCases {
                    var adj = copy.hsl[ch]
                    adj.hue *= s
                    adj.saturation *= s
                    adj.luminance *= s
                    copy.hsl[ch] = adj
                }
                return copy
            }
            parameters.masks = freshMasks
            selectedMaskID = freshMasks.first?.id
            isShowingMaskOverlay = false

            if let currentProxy = proxy, currentProxy.cachedSubjectMask == nil {
                if showNotification {
                    showToast(L("AI 正在偵測主體並套用分層濾鏡…"))
                }
                let baseImage = currentProxy.baseImage
                Task.detached(priority: .userInitiated) {
                    let matte = RAWProcessingEngine.shared.generateSubjectMask(for: baseImage)
                    await MainActor.run {
                        proxy?.cachedSubjectMask = matte
                        updatePreview()
                        if showNotification {
                            if matte != nil {
                                showToast(LF("已套用 AI「%@」（已建立主體＋背景雙層遮色片）", preset.name))
                            } else {
                                showToast(LF("已套用「%@」（未偵測到明顯主體，可於遮色片手動調整）", preset.name))
                            }
                        }
                    }
                }
            } else {
                updatePreview()
                if showNotification {
                    showToast(LF("已套用 AI「%@」（已建立主體＋背景雙層遮色片）", preset.name))
                }
            }
        } else {
            updatePreview()
            if showNotification {
                showToast(LF("已套用「%@」", preset.name))
            }
        }
    }

    // MARK: - Panel 1: Pro Crop & Lightroom-Style Geometry + Guided Upright (裁切 | 幾何)

    private var cropGeometryPanel: some View {
        VStack(spacing: 8) {
            // Top Switcher: 裁切 | 幾何 + Contextual Quick Actions
            HStack(spacing: 6) {
                ForEach(CropSubMode.allCases) { mode in
                    let isSelected = cropSubMode == mode
                    let hasDot = (mode == .geometry && parameters.crop.isGeometryModified)
                    Button {
                        UISelectionFeedbackGenerator().selectionChanged()
                        cropSubMode = mode
                        if mode != .geometry && isGuidedUprightActive {
                            isGuidedUprightActive = false
                            updatePreview()
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(L(mode.rawValue))
                                .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                            if hasDot && !isSelected {
                                Circle().fill(accentAmber).frame(width: 4, height: 4)
                            }
                        }
                        .foregroundStyle(isSelected ? .black : .white.opacity(0.75))
                        .padding(.horizontal, 12)
                        .frame(height: 28)
                        .background(
                            isSelected ? ivoryWhite : Color.white.opacity(0.08),
                            in: Capsule()
                        )
                    }
                    .buttonStyle(.plain)
                }

                Spacer(minLength: 4)

                if cropSubMode == .crop {
                    // Apple Vision Auto-Horizon Level toggle (unlit until active!)
                    Button {
                        if isAutoHorizonApplied {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            parameters.crop.straightenAngle = 0
                            isAutoHorizonApplied = false
                            updatePreview()
                        } else {
                            applyAutoHorizon()
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "wand.and.rays")
                                .font(.system(size: 11, weight: .semibold))
                            Text("自動水平")
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .foregroundStyle(isAutoHorizonApplied ? .black : .white.opacity(0.78))
                        .padding(.horizontal, 10)
                        .frame(height: 28)
                        .background(
                            isAutoHorizonApplied ? accentAmber : Color.white.opacity(0.08),
                            in: Capsule()
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(proxy == nil)
                } else {
                    // One-Tap Auto Geometry toggle (unlit until active!)
                    Button {
                        if isAutoGeometryApplied {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            parameters.crop.straightenAngle = 0
                            parameters.crop.verticalPerspective = 0
                            parameters.crop.horizontalPerspective = 0
                            isAutoGeometryApplied = false
                            updatePreview()
                        } else {
                            applyAutoGeometry()
                        }
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "wand.and.rays")
                                .font(.system(size: 10.5, weight: .semibold))
                            Text(L("自動幾何"))
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .foregroundStyle(isAutoGeometryApplied ? .black : .white.opacity(0.78))
                        .padding(.horizontal, 9)
                        .frame(height: 28)
                        .background(
                            isAutoGeometryApplied ? accentAmber : Color.white.opacity(0.08),
                            in: Capsule()
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(proxy == nil)

                    // Lightroom Guided Upright Reference Line Tool
                    Button {
                        UISelectionFeedbackGenerator().selectionChanged()
                        isGuidedUprightActive.toggle()
                        updatePreview()
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "lines.measurement.horizontal")
                                .font(.system(size: 10.5, weight: .semibold))
                            Text(
                                parameters.crop.guideLines.isEmpty
                                    ? L("參考線")
                                    : "\(L("參考線")) \(parameters.crop.guideLines.count)/4"
                            )
                            .font(.system(size: 11, weight: .semibold))
                        }
                        .foregroundStyle(isGuidedUprightActive ? .black : .white.opacity(0.85))
                        .padding(.horizontal, 9)
                        .frame(height: 28)
                        .background(
                            isGuidedUprightActive ? accentAmber : Color.white.opacity(0.09),
                            in: Capsule()
                        )
                    }
                    .buttonStyle(.plain)

                    if !parameters.crop.guideLines.isEmpty {
                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            parameters.crop.guideLines.removeLast()
                            updatePreview()
                        } label: {
                            Image(systemName: "arrow.uturn.backward")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.8))
                                .frame(width: 28, height: 28)
                                .background(Color.white.opacity(0.08), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }

                    if parameters.crop.isGeometryModified {
                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            parameters.crop.resetGeometry()
                            isAutoGeometryApplied = false
                            updatePreview()
                        } label: {
                            Text("重置")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(accentAmber)
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)

            if cropSubMode == .crop {
                cropSubPanelContent
            } else {
                geometrySubPanelContent
            }
        }
    }

    private var cropSubPanelContent: some View {
        let angleVal = parameters.crop.straightenAngle
        let isAngleModified = abs(angleVal) > 0.05

        return VStack(spacing: 11) {
            VStack(spacing: 5) {
                HStack(spacing: 8) {
                    Text(L("水平角度"))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.5))

                    Text(abs(angleVal) < 0.05 ? "0.0°" : String(format: "%+.1f°", angleVal))
                        .font(.system(size: 14, weight: .bold, design: .monospaced))
                        .foregroundStyle(isAngleModified ? accentAmber : .white)

                    if isAngleModified {
                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            parameters.crop.straightenAngle = 0.0
                            updatePreview()
                        } label: {
                            Text("歸零")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.75))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(.white.opacity(0.12), in: Capsule())
                        }
                    }
                }
                .frame(height: 20)

                PrecisionDialRuler(
                    value: Binding(
                        get: { parameters.crop.straightenAngle },
                        set: { newVal in
                            parameters.crop.straightenAngle = newVal
                            isAutoHorizonApplied = false
                            updatePreview()
                        }
                    ),
                    range: -45.0...45.0,
                    accentColor: accentAmber,
                    isDragging: $isDraggingGeometry
                )
                .padding(.horizontal, 16)
            }

            // Aspect Ratio Selector Strip
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(CropAspectRatio.allCases) { ratio in
                        let isSelected = parameters.crop.aspectRatio == ratio
                        Button {
                            UISelectionFeedbackGenerator().selectionChanged()
                            parameters.crop.aspectRatio = ratio
                            updatePreview()
                        } label: {
                            Text(ratio.localizedTitle)
                                .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                                .foregroundStyle(isSelected ? .black : .white.opacity(0.75))
                                .padding(.horizontal, 11)
                                .frame(height: 26)
                                .background(
                                    isSelected ? accentAmber : Color.white.opacity(0.08),
                                    in: Capsule()
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
            }
            .frame(height: 28)

            // Compact Rotate 90° / Flip / Reset Bar
            HStack(spacing: 8) {
                compactGeometryButton(icon: "rotate.left", label: "左轉") {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    parameters.crop.rotateLeft90()
                    updatePreview()
                }
                compactGeometryButton(icon: "rotate.right", label: "右轉") {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    parameters.crop.rotateRight90()
                    updatePreview()
                }
                compactGeometryButton(
                    icon: "arrow.left.and.right.righttriangle.left.righttriangle.right",
                    label: "翻轉",
                    active: parameters.crop.flipHorizontal
                ) {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    parameters.crop.flipHorizontal.toggle()
                    updatePreview()
                }
                compactGeometryButton(
                    icon: "arrow.counterclockwise",
                    label: "重置",
                    enabled: parameters.crop.isModified
                ) {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    parameters.crop.reset()
                    isGuidedUprightActive = false
                    isAutoHorizonApplied = false
                    isAutoGeometryApplied = false
                    updatePreview()
                }
            }
            .padding(.horizontal, 16)
        }
        .padding(.bottom, 10)
    }

    private var geometrySubPanelContent: some View {
        VStack(spacing: 6) {
            if isGuidedUprightActive {
                HStack(spacing: 6) {
                    Image(systemName: "hand.draw")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(accentAmber)
                    Text(
                        parameters.crop.guideLines.count < 2
                            ? L("沿歪斜牆面或地平線畫 2～4 條線，放開即自動拉正")
                            : L("已自動拉正！可拖曳端點微調，或關閉參考線")
                    )
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.78))
                    .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(accentAmber.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .padding(.horizontal, 16)
            }

            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 9) {
                    ProPillSliderRow(
                        title: "垂直",
                        value: $parameters.crop.verticalPerspective,
                        range: -100...100,
                        defaultValue: 0.0,
                        displayText: formattedInt(parameters.crop.verticalPerspective),
                        accentColor: accentAmber,
                        trackGradient: nil,
                        onChange: updatePreview
                    )
                    ProPillSliderRow(
                        title: "水平",
                        value: $parameters.crop.horizontalPerspective,
                        range: -100...100,
                        defaultValue: 0.0,
                        displayText: formattedInt(parameters.crop.horizontalPerspective),
                        accentColor: accentAmber,
                        trackGradient: nil,
                        onChange: updatePreview
                    )
                    ProPillSliderRow(
                        title: "長寬比",
                        value: $parameters.crop.aspectAdjust,
                        range: -100...100,
                        defaultValue: 0.0,
                        displayText: formattedInt(parameters.crop.aspectAdjust),
                        accentColor: accentAmber,
                        trackGradient: nil,
                        onChange: updatePreview
                    )
                    ProPillSliderRow(
                        title: "縮放",
                        value: $parameters.crop.scaleAdjust,
                        range: 0...100,
                        defaultValue: 0.0,
                        displayText: "\(Int((100 + parameters.crop.scaleAdjust).rounded()))%",
                        accentColor: accentAmber,
                        trackGradient: nil,
                        onChange: updatePreview
                    )
                    ProPillSliderRow(
                        title: "X 偏移",
                        value: $parameters.crop.offsetX,
                        range: -100...100,
                        defaultValue: 0.0,
                        displayText: formattedInt(parameters.crop.offsetX),
                        accentColor: accentAmber,
                        trackGradient: nil,
                        onChange: updatePreview
                    )
                    ProPillSliderRow(
                        title: "Y 偏移",
                        value: $parameters.crop.offsetY,
                        range: -100...100,
                        defaultValue: 0.0,
                        displayText: formattedInt(parameters.crop.offsetY),
                        accentColor: accentAmber,
                        trackGradient: nil,
                        onChange: updatePreview
                    )
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 4)
                .padding(.bottom, 10)
            }
        }
    }

    private func compactGeometryButton(
        icon: String,
        label: String,
        active: Bool = false,
        enabled: Bool = true,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .medium))
                Text(L(label))
                    .font(.system(size: 11.5, weight: .medium))
            }
            .foregroundStyle(active ? .black : (enabled ? .white.opacity(0.85) : .white.opacity(0.28)))
            .frame(maxWidth: .infinity)
            .frame(height: 32)
            .background(
                active ? ivoryWhite : Color.white.opacity(enabled ? 0.08 : 0.03),
                in: RoundedRectangle(cornerRadius: 9, style: .continuous)
            )
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }

    // MARK: - Panel 2: Light + Top-Right "曲線" Toggle (LR-style)

    private var lightPanelContainer: some View {
        VStack(spacing: 0) {
            HStack {
                Text(isShowingToneCurve ? "色調曲線" : "光線")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.55))

                Spacer()

                Button {
                    UISelectionFeedbackGenerator().selectionChanged()
                    isShowingToneCurve.toggle()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "point.topleft.down.to.point.bottomright.curvepath")
                            .font(.system(size: 11, weight: .semibold))
                        Text(isShowingToneCurve ? "返回滑桿" : "曲線")
                            .font(.system(size: 11.5, weight: .semibold))
                    }
                    .foregroundStyle(
                        isShowingToneCurve
                            ? .black
                            : (parameters.toneCurve.isModified ? accentAmber : .white.opacity(0.85))
                    )
                    .padding(.horizontal, 11)
                    .frame(height: 26)
                    .background(
                        isShowingToneCurve ? ivoryWhite : Color.white.opacity(0.09),
                        in: Capsule()
                    )
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 16)
            .frame(height: 36)

            if isShowingToneCurve {
                toneCurveContent
            } else {
                lightSlidersContent
            }
        }
    }

    private var lightSlidersContent: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 9) {
                ProPillSliderRow(
                    title: "曝光",
                    value: $parameters.exposure,
                    range: -2.0...2.0,
                    defaultValue: 0.0,
                    displayText: abs(parameters.exposure) < 0.005 ? "0.00" : String(format: "%+.2f", parameters.exposure),
                    accentColor: accentAmber,
                    trackGradient: nil,
                    onChange: updatePreview
                )
                ProPillSliderRow(
                    title: "對比",
                    value: $parameters.contrast,
                    range: -100...100,
                    defaultValue: 0.0,
                    displayText: formattedInt(parameters.contrast),
                    accentColor: accentAmber,
                    trackGradient: nil,
                    onChange: updatePreview
                )
                ProPillSliderRow(
                    title: "高光",
                    value: $parameters.highlights,
                    range: -100...100,
                    defaultValue: 0.0,
                    displayText: formattedInt(parameters.highlights),
                    accentColor: accentAmber,
                    trackGradient: nil,
                    onChange: updatePreview
                )
                ProPillSliderRow(
                    title: "陰影",
                    value: $parameters.shadows,
                    range: -100...100,
                    defaultValue: 0.0,
                    displayText: formattedInt(parameters.shadows),
                    accentColor: accentAmber,
                    trackGradient: nil,
                    onChange: updatePreview
                )
                ProPillSliderRow(
                    title: "白色",
                    value: $parameters.whites,
                    range: -100...100,
                    defaultValue: 0.0,
                    displayText: formattedInt(parameters.whites),
                    accentColor: accentAmber,
                    trackGradient: nil,
                    onChange: updatePreview
                )
                ProPillSliderRow(
                    title: "黑色",
                    value: $parameters.blacks,
                    range: -100...100,
                    defaultValue: 0.0,
                    displayText: formattedInt(parameters.blacks),
                    accentColor: accentAmber,
                    trackGradient: nil,
                    onChange: updatePreview
                )
            }
            .padding(.horizontal, 16)
            .padding(.top, 4)
            .padding(.bottom, 12)
        }
    }

    private var activeCurveBinding: Binding<ToneCurveChannel> {
        switch selectedCurveChannel {
        case .master: return $parameters.toneCurve.master
        case .red: return $parameters.toneCurve.red
        case .green: return $parameters.toneCurve.green
        case .blue: return $parameters.toneCurve.blue
        }
    }

    private var toneCurveContent: some View {
        HStack(spacing: 14) {
            VStack(spacing: 7) {
                ForEach(CurveChannelType.allCases) { ch in
                    let isSelected = ch == selectedCurveChannel
                    let isMod = isCurveModified(ch)

                    Button {
                        UISelectionFeedbackGenerator().selectionChanged()
                        selectedCurveChannel = ch
                    } label: {
                        HStack(spacing: 5) {
                            Circle().fill(ch.color).frame(width: 7, height: 7)
                            Text(ch.rawValue)
                                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                .foregroundStyle(isSelected ? .white : .white.opacity(0.55))
                        }
                        .frame(width: 62, height: 28)
                        .background(
                            isSelected ? Color.white.opacity(0.14) : Color.white.opacity(0.04),
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .stroke(isSelected ? ch.color.opacity(0.7) : (isMod ? ch.color.opacity(0.35) : Color.clear), lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                }

                Spacer(minLength: 2)

                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    switch selectedCurveChannel {
                    case .master: parameters.toneCurve.master.reset()
                    case .red: parameters.toneCurve.red.reset()
                    case .green: parameters.toneCurve.green.reset()
                    case .blue: parameters.toneCurve.blue.reset()
                    }
                    updatePreview()
                } label: {
                    Text("重置")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(isCurveModified(selectedCurveChannel) ? accentAmber : .white.opacity(0.3))
                        .frame(width: 62, height: 26)
                        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .disabled(!isCurveModified(selectedCurveChannel))
            }

            ToneCurveEditorView(
                channel: activeCurveBinding,
                allCurves: parameters.toneCurve,
                activeChannelType: selectedCurveChannel,
                onChange: updatePreview
            )
            .frame(maxWidth: .infinity)
            .frame(height: 186)
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 10)
    }

    private func isCurveModified(_ ch: CurveChannelType) -> Bool {
        switch ch {
        case .master: return parameters.toneCurve.master.isModified
        case .red: return parameters.toneCurve.red.isModified
        case .green: return parameters.toneCurve.green.isModified
        case .blue: return parameters.toneCurve.blue.isModified
        }
    }

    // MARK: - Panel 3: Color (基本 | 單色微調 | 色輪)

    private var colorPanelContainer: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                ForEach(ColorSubMode.allCases) { mode in
                    let isSelected = colorSubMode == mode
                    let hasEdit = isColorSubModeModified(mode)

                    Button {
                        UISelectionFeedbackGenerator().selectionChanged()
                        colorSubMode = mode
                    } label: {
                        HStack(spacing: 4) {
                            Text(L(mode.rawValue))
                                .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                                .foregroundStyle(isSelected ? .black : .white.opacity(0.75))
                            if hasEdit && !isSelected {
                                Circle().fill(accentAmber).frame(width: 4, height: 4)
                            }
                        }
                        .padding(.horizontal, 12)
                        .frame(height: 26)
                        .background(isSelected ? ivoryWhite : Color.white.opacity(0.08), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
            }
            .padding(.horizontal, 16)
            .frame(height: 36)

            switch colorSubMode {
            case .basic:
                colorBasicContent
            case .singleColor:
                singleColorHSLContent
            case .wheels:
                colorWheelsContent
            }
        }
    }

    private func isColorSubModeModified(_ mode: ColorSubMode) -> Bool {
        switch mode {
        case .basic: return parameters.isColorModified
        case .singleColor: return parameters.hsl.isModified
        case .wheels: return parameters.colorGrading.isModified
        }
    }

    private var colorBasicContent: some View {
        VStack(spacing: 10) {
            ProPillSliderRow(
                title: "色溫",
                value: $parameters.temperature,
                range: -100...100,
                defaultValue: 0.0,
                displayText: formattedInt(parameters.temperature),
                accentColor: accentAmber,
                trackGradient: LinearGradient(
                    colors: [Color(red: 0.22, green: 0.52, blue: 0.98), Color(white: 0.22), Color(red: 0.98, green: 0.68, blue: 0.20)],
                    startPoint: .leading,
                    endPoint: .trailing
                ),
                onChange: updatePreview
            )
            ProPillSliderRow(
                title: "色調",
                value: $parameters.tint,
                range: -100...100,
                defaultValue: 0.0,
                displayText: formattedInt(parameters.tint),
                accentColor: accentAmber,
                trackGradient: LinearGradient(
                    colors: [Color(red: 0.22, green: 0.80, blue: 0.42), Color(white: 0.22), Color(red: 0.92, green: 0.28, blue: 0.78)],
                    startPoint: .leading,
                    endPoint: .trailing
                ),
                onChange: updatePreview
            )
            ProPillSliderRow(
                title: "自然飽和度",
                value: $parameters.vibrance,
                range: -100...100,
                defaultValue: 0.0,
                displayText: formattedInt(parameters.vibrance),
                accentColor: accentAmber,
                trackGradient: nil,
                onChange: updatePreview
            )
            ProPillSliderRow(
                title: "飽和度",
                value: $parameters.saturation,
                range: -100...100,
                defaultValue: 0.0,
                displayText: formattedInt(parameters.saturation),
                accentColor: accentAmber,
                trackGradient: LinearGradient(
                    colors: [Color(white: 0.22), Color(red: 0.85, green: 0.45, blue: 0.22), Color(red: 0.92, green: 0.24, blue: 0.34)],
                    startPoint: .leading,
                    endPoint: .trailing
                ),
                onChange: updatePreview
            )
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 10)
    }

    private var activeHSLBinding: Binding<HSLChannelAdjustment> {
        Binding(
            get: { parameters.hsl[selectedHSLChannel] },
            set: { parameters.hsl[selectedHSLChannel] = $0 }
        )
    }

    private var singleColorHSLContent: some View {
        VStack(spacing: 8) {
            HStack(spacing: 0) {
                ForEach(HSLColorChannel.allCases) { ch in
                    let isSelected = ch == selectedHSLChannel
                    let isMod = parameters.hsl[ch].isModified

                    Button {
                        UISelectionFeedbackGenerator().selectionChanged()
                        selectedHSLChannel = ch
                    } label: {
                        VStack(spacing: 3) {
                            Circle()
                                .fill(ch.swiftUIColor)
                                .frame(width: isSelected ? 22 : 18, height: isSelected ? 22 : 18)
                                .overlay(Circle().stroke(Color.white, lineWidth: isSelected ? 2 : 0))
                                .frame(height: 24)
                            Circle()
                                .fill(isMod ? Color.white : Color.clear)
                                .frame(width: 4, height: 4)
                        }
                        .frame(maxWidth: .infinity)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)

            VStack(spacing: 8) {
                ProPillSliderRow(
                    title: LF("%@色・色相", selectedHSLChannel.label),
                    value: Binding(
                        get: { activeHSLBinding.wrappedValue.hue },
                        set: { activeHSLBinding.wrappedValue.hue = $0 }
                    ),
                    range: -100...100,
                    defaultValue: 0.0,
                    displayText: formattedInt(activeHSLBinding.wrappedValue.hue),
                    accentColor: selectedHSLChannel.swiftUIColor,
                    trackGradient: selectedHSLChannel.hueGradient,
                    onChange: updatePreview
                )
                ProPillSliderRow(
                    title: LF("%@色・飽和度", selectedHSLChannel.label),
                    value: Binding(
                        get: { activeHSLBinding.wrappedValue.saturation },
                        set: { activeHSLBinding.wrappedValue.saturation = $0 }
                    ),
                    range: -100...100,
                    defaultValue: 0.0,
                    displayText: formattedInt(activeHSLBinding.wrappedValue.saturation),
                    accentColor: selectedHSLChannel.swiftUIColor,
                    trackGradient: selectedHSLChannel.saturationGradient,
                    onChange: updatePreview
                )
                ProPillSliderRow(
                    title: LF("%@色・明度", selectedHSLChannel.label),
                    value: Binding(
                        get: { activeHSLBinding.wrappedValue.luminance },
                        set: { activeHSLBinding.wrappedValue.luminance = $0 }
                    ),
                    range: -100...100,
                    defaultValue: 0.0,
                    displayText: formattedInt(activeHSLBinding.wrappedValue.luminance),
                    accentColor: selectedHSLChannel.swiftUIColor,
                    trackGradient: selectedHSLChannel.luminanceGradient,
                    onChange: updatePreview
                )
            }
            .padding(.horizontal, 16)

            HStack {
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    parameters.hsl[selectedHSLChannel].reset()
                    updatePreview()
                } label: {
                    Text(LF("重置%@色", selectedHSLChannel.label))
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(activeHSLBinding.wrappedValue.isModified ? accentAmber : .white.opacity(0.28))
                }
                .disabled(!activeHSLBinding.wrappedValue.isModified)

                Spacer()

                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    parameters.hsl.reset()
                    updatePreview()
                } label: {
                    Text("重置全部顏色")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(parameters.hsl.isModified ? .white.opacity(0.75) : .white.opacity(0.25))
                }
                .disabled(!parameters.hsl.isModified)
            }
            .padding(.horizontal, 18)
        }
        .padding(.top, 2)
    }

    private var activeWheelBinding: Binding<ColorWheelValue> {
        switch selectedGradingZone {
        case .shadows: return $parameters.colorGrading.shadows
        case .midtones: return $parameters.colorGrading.midtones
        case .highlights: return $parameters.colorGrading.highlights
        }
    }

    private var colorWheelsContent: some View {
        HStack(spacing: 14) {
            ColorWheelControl(
                wheel: activeWheelBinding,
                onChange: updatePreview
            )
            .frame(width: 152, height: 152)

            VStack(spacing: 10) {
                HStack(spacing: 5) {
                    ForEach(GradingZone.allCases) { zone in
                        let isSelected = zone == selectedGradingZone
                        let wheelVal = wheelValue(for: zone)

                        Button {
                            UISelectionFeedbackGenerator().selectionChanged()
                            selectedGradingZone = zone
                        } label: {
                            HStack(spacing: 3) {
                                if wheelVal.saturation > 0.01 {
                                    Circle()
                                        .fill(Color(hue: wheelVal.hue / 360.0, saturation: max(0.4, wheelVal.saturation), brightness: 1.0))
                                        .frame(width: 5, height: 5)
                                }
                                Text(L(zone.rawValue))
                                    .font(.system(size: 11, weight: isSelected ? .semibold : .regular))
                                    .foregroundStyle(isSelected ? .black : .white.opacity(0.75))
                            }
                            .frame(maxWidth: .infinity)
                            .frame(height: 26)
                            .background(
                                isSelected ? ivoryWhite : Color.white.opacity(0.08),
                                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }

                ProPillSliderRow(
                    title: LF("%@明度", L(selectedGradingZone.rawValue)),
                    value: Binding(
                        get: { activeWheelBinding.wrappedValue.luminance },
                        set: { activeWheelBinding.wrappedValue.luminance = $0 }
                    ),
                    range: -100...100,
                    defaultValue: 0.0,
                    displayText: formattedInt(activeWheelBinding.wrappedValue.luminance),
                    accentColor: accentAmber,
                    trackGradient: nil,
                    onChange: updatePreview
                )

                ProPillSliderRow(
                    title: "平衡",
                    value: $parameters.colorGrading.balance,
                    range: -100...100,
                    defaultValue: 0.0,
                    displayText: formattedInt(parameters.colorGrading.balance),
                    accentColor: accentAmber,
                    trackGradient: nil,
                    onChange: updatePreview
                )

                HStack {
                    Text(activeWheelBinding.wrappedValue.saturation > 0.005
                         ? LF("色相 %.0f°  強度 %.0f%%", activeWheelBinding.wrappedValue.hue, activeWheelBinding.wrappedValue.saturation * 100)
                         : L("拖曳色輪調整色調"))
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.5))
                    Spacer()
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        switch selectedGradingZone {
                        case .shadows: parameters.colorGrading.shadows.reset()
                        case .midtones: parameters.colorGrading.midtones.reset()
                        case .highlights: parameters.colorGrading.highlights.reset()
                        }
                        updatePreview()
                    } label: {
                        Text("重置")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(activeWheelBinding.wrappedValue.isModified ? accentAmber : .white.opacity(0.28))
                    }
                    .disabled(!activeWheelBinding.wrappedValue.isModified)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    private func wheelValue(for zone: GradingZone) -> ColorWheelValue {
        switch zone {
        case .shadows: return parameters.colorGrading.shadows
        case .midtones: return parameters.colorGrading.midtones
        case .highlights: return parameters.colorGrading.highlights
        }
    }

    // MARK: - Panel 4: Multi-Layer Local AI Subject, LR Gradients & Soft Brush Masking (多重遮色片 + 8 色 HSL)

    private var maskPanel: some View {
        let maskChoices: [MaskType] = [.subject, .linearSky, .radial, .brush]

        return VStack(spacing: 6) {
            // Row 1: Empty quick-create pills OR Multi-Layer Strip + Add Menu + Active Layer Actions
            HStack(spacing: 6) {
                if parameters.masks.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(maskChoices) { choice in
                                Button {
                                    addMaskLayer(choice)
                                } label: {
                                    HStack(spacing: 4) {
                                        Image(systemName: choice.symbol)
                                            .font(.system(size: 11, weight: .semibold))
                                        Text(choice.localizedTitle)
                                            .font(.system(size: 11.5, weight: .medium))
                                    }
                                    .foregroundStyle(.white.opacity(0.85))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(Color.white.opacity(0.09), in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(Array(parameters.masks.enumerated()), id: \.element.id) { index, layer in
                                let isSelected = activeMask?.id == layer.id
                                Button {
                                    UISelectionFeedbackGenerator().selectionChanged()
                                    if selectedMaskID != layer.id {
                                        selectedMaskID = layer.id
                                        isBrushEraser = false
                                        flashMaskOverlayBriefly()
                                    }
                                } label: {
                                    HStack(spacing: 4) {
                                        Image(systemName: layer.type.symbol)
                                            .font(.system(size: 10.5, weight: .semibold))
                                        Text("#\(index + 1)")
                                            .font(.system(size: 11, weight: isSelected ? .bold : .semibold, design: .monospaced))
                                        if layer.isModified && !isSelected {
                                            Circle()
                                                .fill(accentAmber)
                                                .frame(width: 4, height: 4)
                                        }
                                    }
                                    .foregroundStyle(isSelected ? .black : .white.opacity(layer.isEnabled ? 0.85 : 0.35))
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 5)
                                    .background(
                                        isSelected
                                            ? (layer.isEnabled ? Color.white : Color.white.opacity(0.5))
                                            : Color.white.opacity(layer.isEnabled ? 0.1 : 0.04),
                                        in: Capsule()
                                    )
                                }
                                .buttonStyle(.plain)
                            }

                            // Add Layer (+) Menu (up to 8 layers)
                            Menu {
                                ForEach(maskChoices) { choice in
                                    Button {
                                        addMaskLayer(choice)
                                    } label: {
                                        Label(choice.localizedTitle, systemImage: choice.symbol)
                                    }
                                }
                            } label: {
                                HStack(spacing: 3) {
                                    Image(systemName: "plus")
                                        .font(.system(size: 11, weight: .bold))
                                }
                                .foregroundStyle(accentAmber)
                                .frame(width: 28, height: 26)
                                .background(accentAmber.opacity(0.16), in: Capsule())
                            }
                            .disabled(isGeneratingAIMask)
                        }
                    }

                    if let maskBinding = activeMaskBinding {
                        // Ruby Mask Overlay toggle
                        Button {
                            UISelectionFeedbackGenerator().selectionChanged()
                            isShowingMaskOverlay.toggle()
                            updatePreview()
                        } label: {
                            Image(systemName: isShowingMaskOverlay ? "eye.fill" : "eye")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(isShowingMaskOverlay ? Color(red: 1.0, green: 0.35, blue: 0.35) : .white.opacity(0.75))
                                .frame(width: 26, height: 26)
                                .background(
                                    isShowingMaskOverlay ? Color.red.opacity(0.2) : Color.white.opacity(0.08),
                                    in: Capsule()
                                )
                        }
                        .buttonStyle(.plain)

                        // Toggle current layer enabled/disabled
                        Button {
                            UISelectionFeedbackGenerator().selectionChanged()
                            maskBinding.wrappedValue.isEnabled.toggle()
                            updatePreview()
                        } label: {
                            Image(systemName: maskBinding.wrappedValue.isEnabled ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(maskBinding.wrappedValue.isEnabled ? accentAmber : .white.opacity(0.4))
                                .frame(width: 26, height: 26)
                                .background(Color.white.opacity(0.08), in: Capsule())
                        }
                        .buttonStyle(.plain)

                        // Delete current layer
                        Button {
                            deleteActiveMaskLayer()
                        } label: {
                            Image(systemName: "trash")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(Color(red: 1.0, green: 0.42, blue: 0.42))
                                .frame(width: 26, height: 26)
                                .background(Color.white.opacity(0.08), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)

            if isGeneratingAIMask {
                HStack(spacing: 10) {
                    ProgressView()
                        .tint(.white)
                    Text(L("正在以本地 AI 辨識主體…"))
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.white.opacity(0.7))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let maskBinding = activeMaskBinding {
                let currentMask = maskBinding.wrappedValue
                let activeType = currentMask.type

                // Row 2: Sub-Mode Switcher (基本 | 單色微調) + Brush Eraser/Undo + Universal 反轉
                HStack(spacing: 6) {
                    ForEach(MaskSubMode.allCases) { mode in
                        let isSelected = maskSubMode == mode
                        let hasDot = (mode == .hsl && currentMask.hsl.isModified)
                        Button {
                            UISelectionFeedbackGenerator().selectionChanged()
                            maskSubMode = mode
                        } label: {
                            HStack(spacing: 4) {
                                Text(L(mode.rawValue))
                                    .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                                if hasDot {
                                    Circle()
                                        .fill(isSelected ? .black : accentAmber)
                                        .frame(width: 4, height: 4)
                                }
                            }
                            .foregroundStyle(isSelected ? .black : .white.opacity(0.65))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(
                                isSelected ? Color.white.opacity(0.92) : Color.white.opacity(0.06),
                                in: Capsule()
                            )
                        }
                        .buttonStyle(.plain)
                    }

                    Spacer()

                    if activeType == .brush {
                        Button {
                            UISelectionFeedbackGenerator().selectionChanged()
                            isBrushEraser.toggle()
                        } label: {
                            Image(systemName: isBrushEraser ? "eraser.fill" : "eraser")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(isBrushEraser ? .black : .white.opacity(0.75))
                                .frame(width: 26, height: 24)
                                .background(isBrushEraser ? Color.white : Color.white.opacity(0.07), in: Capsule())
                        }
                        .buttonStyle(.plain)

                        Button {
                            guard !currentMask.brushStrokes.isEmpty else { return }
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            maskBinding.wrappedValue.brushStrokes.removeLast()
                            updatePreview()
                        } label: {
                            Image(systemName: "arrow.uturn.backward")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(currentMask.brushStrokes.isEmpty ? .white.opacity(0.25) : .white.opacity(0.8))
                                .frame(width: 26, height: 24)
                                .background(Color.white.opacity(0.07), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .disabled(currentMask.brushStrokes.isEmpty)
                    }

                    // Universal Lightroom-style Invert (works on AI Subject, Linear, Radial, and Brush!)
                    Button {
                        UISelectionFeedbackGenerator().selectionChanged()
                        maskBinding.wrappedValue.invert.toggle()
                        flashMaskOverlayBriefly()
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "arrow.left.arrow.right")
                                .font(.system(size: 10, weight: .semibold))
                            Text(L("反轉"))
                                .font(.system(size: 11, weight: .medium))
                        }
                        .foregroundStyle(currentMask.invert ? .black : .white.opacity(0.72))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(
                            currentMask.invert ? accentAmber : Color.white.opacity(0.07),
                            in: Capsule()
                        )
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 16)

                if maskSubMode == .basic {
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(spacing: 9) {
                            if activeType == .brush {
                                ProPillSliderRow(
                                    title: "筆刷大小",
                                    value: maskBinding.brushSize,
                                    range: 0.03...0.32,
                                    defaultValue: 0.12,
                                    displayText: "\(Int((currentMask.brushSize * 100).rounded()))",
                                    accentColor: accentAmber,
                                    trackGradient: nil,
                                    onChange: {}
                                )
                            }
                            ProPillSliderRow(
                                title: "曝光",
                                value: maskBinding.exposure,
                                range: -2.0...2.0,
                                defaultValue: 0.0,
                                displayText: abs(currentMask.exposure) < 0.005
                                    ? "0.00"
                                    : String(format: "%+.2f", currentMask.exposure),
                                accentColor: accentAmber,
                                trackGradient: nil,
                                onChange: updatePreview
                            )
                            ProPillSliderRow(
                                title: "高光",
                                value: maskBinding.highlights,
                                range: -100...100,
                                defaultValue: 0.0,
                                displayText: formattedInt(currentMask.highlights),
                                accentColor: accentAmber,
                                trackGradient: nil,
                                onChange: updatePreview
                            )
                            ProPillSliderRow(
                                title: "陰影",
                                value: maskBinding.shadows,
                                range: -100...100,
                                defaultValue: 0.0,
                                displayText: formattedInt(currentMask.shadows),
                                accentColor: accentAmber,
                                trackGradient: nil,
                                onChange: updatePreview
                            )
                            ProPillSliderRow(
                                title: "對比",
                                value: maskBinding.contrast,
                                range: -100...100,
                                defaultValue: 0.0,
                                displayText: formattedInt(currentMask.contrast),
                                accentColor: accentAmber,
                                trackGradient: nil,
                                onChange: updatePreview
                            )
                            ProPillSliderRow(
                                title: "色溫",
                                value: maskBinding.temperature,
                                range: -100...100,
                                defaultValue: 0.0,
                                displayText: formattedInt(currentMask.temperature),
                                accentColor: accentAmber,
                                trackGradient: nil,
                                onChange: updatePreview
                            )
                            ProPillSliderRow(
                                title: "飽和度",
                                value: maskBinding.saturation,
                                range: -100...100,
                                defaultValue: 0.0,
                                displayText: formattedInt(currentMask.saturation),
                                accentColor: accentAmber,
                                trackGradient: nil,
                                onChange: updatePreview
                            )
                            if activeType != .linearSky {
                                ProPillSliderRow(
                                    title: "羽化",
                                    value: maskBinding.feather,
                                    range: 0...100,
                                    defaultValue: 40.0,
                                    displayText: "\(Int(currentMask.feather.rounded()))",
                                    accentColor: accentAmber,
                                    trackGradient: nil,
                                    onChange: updatePreview
                                )
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.bottom, 12)
                    }
                } else {
                    maskHSLSubPanel(mask: maskBinding)
                }
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "square.stack.3d.up")
                        .font(.system(size: 24, weight: .light))
                        .foregroundStyle(.white.opacity(0.4))
                    Text(L("選擇上方遮色片，支援多圖層疊加與獨立 8 色 HSL"))
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.5))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 28)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private func maskHSLSubPanel(mask: Binding<MaskParameters>) -> some View {
        let ch = selectedMaskHSLChannel
        let binding = Binding<HSLChannelAdjustment>(
            get: { mask.wrappedValue.hsl[ch] },
            set: { mask.wrappedValue.hsl[ch] = $0 }
        )

        return VStack(spacing: 8) {
            // 8-Color Channel Dot Selector
            HStack(spacing: 0) {
                ForEach(HSLColorChannel.allCases) { channel in
                    let isSelected = channel == selectedMaskHSLChannel
                    let isEdited = mask.wrappedValue.hsl[channel].isModified
                    Button {
                        UISelectionFeedbackGenerator().selectionChanged()
                        selectedMaskHSLChannel = channel
                    } label: {
                        VStack(spacing: 3) {
                            ZStack {
                                Circle()
                                    .fill(channel.swiftUIColor)
                                    .frame(width: isSelected ? 22 : 17, height: isSelected ? 22 : 17)
                                    .overlay(
                                        Circle()
                                            .stroke(Color.white, lineWidth: isSelected ? 2.0 : 0)
                                    )
                            }
                            .frame(height: 24)

                            Circle()
                                .fill(isEdited ? Color.white : Color.clear)
                                .frame(width: 4, height: 4)
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 14)

            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 8) {
                    ProPillSliderRow(
                        title: LF("%@色・色相", ch.label),
                        value: Binding(
                            get: { binding.wrappedValue.hue },
                            set: { binding.wrappedValue.hue = $0 }
                        ),
                        range: -100...100,
                        defaultValue: 0.0,
                        displayText: formattedInt(binding.wrappedValue.hue),
                        accentColor: ch.swiftUIColor,
                        trackGradient: ch.hueGradient,
                        onChange: updatePreview
                    )
                    ProPillSliderRow(
                        title: LF("%@色・飽和度", ch.label),
                        value: Binding(
                            get: { binding.wrappedValue.saturation },
                            set: { binding.wrappedValue.saturation = $0 }
                        ),
                        range: -100...100,
                        defaultValue: 0.0,
                        displayText: formattedInt(binding.wrappedValue.saturation),
                        accentColor: ch.swiftUIColor,
                        trackGradient: ch.saturationGradient,
                        onChange: updatePreview
                    )
                    ProPillSliderRow(
                        title: LF("%@色・明度", ch.label),
                        value: Binding(
                            get: { binding.wrappedValue.luminance },
                            set: { binding.wrappedValue.luminance = $0 }
                        ),
                        range: -100...100,
                        defaultValue: 0.0,
                        displayText: formattedInt(binding.wrappedValue.luminance),
                        accentColor: ch.swiftUIColor,
                        trackGradient: nil,
                        onChange: updatePreview
                    )
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 10)
            }
        }
    }

    private func addMaskLayer(_ type: MaskType) {
        guard parameters.masks.count < 8 else {
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
            showToast(L("已達最多 8 層遮色片"))
            return
        }

        UIImpactFeedbackGenerator(style: .light).impactOccurred()

        let appendAndSelect: () -> Void = {
            let newLayer = MaskParameters(type: type)
            parameters.masks.append(newLayer)
            selectedMaskID = newLayer.id
            isBrushEraser = false
            flashMaskOverlayBriefly()
        }

        guard type.isAI else {
            appendAndSelect()
            return
        }

        guard let proxy else { return }
        if proxy.cachedSubjectMask != nil {
            appendAndSelect()
            return
        }

        // Compute Apple Vision AI foreground subject mask 100% locally on Neural Engine
        isGeneratingAIMask = true
        let baseImage = proxy.baseImage
        Task {
            let maskCI = await Task.detached(priority: .userInitiated) {
                RAWProcessingEngine.shared.generateSubjectMask(for: baseImage)
            }.value

            isGeneratingAIMask = false
            if let maskCI {
                proxy.cachedSubjectMask = maskCI
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                appendAndSelect()
            } else {
                UINotificationFeedbackGenerator().notificationOccurred(.warning)
                showToast(L("未偵測到明顯主體，可改用天空漸層或徑向光圈"))
            }
        }
    }

    private func deleteActiveMaskLayer() {
        guard let idx = activeMaskIndex else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        parameters.masks.remove(at: idx)
        if parameters.masks.isEmpty {
            selectedMaskID = nil
            isShowingMaskOverlay = false
            isBrushEraser = false
        } else {
            let nextIdx = min(idx, parameters.masks.count - 1)
            selectedMaskID = parameters.masks[nextIdx].id
        }
        updatePreview()
    }

    private func flashMaskOverlayBriefly() {
        isShowingMaskOverlay = true
        updatePreview()
        Task {
            try? await Task.sleep(for: .milliseconds(900))
            if isShowingMaskOverlay {
                isShowingMaskOverlay = false
                updatePreview()
            }
        }
    }

    // MARK: - Panel 5: Effects & Detail (效果)

    private var effectsPanel: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 9) {
                ProPillSliderRow(
                    title: "紋理",
                    value: $parameters.texture,
                    range: -100...100,
                    defaultValue: 0.0,
                    displayText: formattedInt(parameters.texture),
                    accentColor: accentAmber,
                    trackGradient: nil,
                    onChange: updatePreview
                )
                ProPillSliderRow(
                    title: "清晰度",
                    value: $parameters.clarity,
                    range: -100...100,
                    defaultValue: 0.0,
                    displayText: formattedInt(parameters.clarity),
                    accentColor: accentAmber,
                    trackGradient: nil,
                    onChange: updatePreview
                )
                ProPillSliderRow(
                    title: "去朦朧",
                    value: $parameters.dehaze,
                    range: -100...100,
                    defaultValue: 0.0,
                    displayText: formattedInt(parameters.dehaze),
                    accentColor: accentAmber,
                    trackGradient: nil,
                    onChange: updatePreview
                )
                ProPillSliderRow(
                    title: "暗角",
                    value: $parameters.vignette,
                    range: -100...100,
                    defaultValue: 0.0,
                    displayText: formattedInt(parameters.vignette),
                    accentColor: accentAmber,
                    trackGradient: nil,
                    onChange: updatePreview
                )
                ProPillSliderRow(
                    title: "顆粒",
                    value: $parameters.grain,
                    range: 0...100,
                    defaultValue: 0.0,
                    displayText: "\(Int(parameters.grain.rounded()))",
                    accentColor: accentAmber,
                    trackGradient: nil,
                    onChange: updatePreview
                )
                ProPillSliderRow(
                    title: "銳利化",
                    value: $parameters.sharpening,
                    range: 0...100,
                    defaultValue: 0.0,
                    displayText: "\(Int(parameters.sharpening.rounded()))",
                    accentColor: accentAmber,
                    trackGradient: nil,
                    onChange: updatePreview
                )
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
    }

    // MARK: - Helpers & Actions

    private func formattedInt(_ value: Double) -> String {
        let r = Int(value.rounded())
        return r == 0 ? "0" : String(format: "%+d", r)
    }

    private func loadRAW() async {
        isLoading = true
        defer { isLoading = false }

        do {
            let loaded = try await RAWProcessingEngine.shared.loadPreviewProxyAsync(
                url: item.url,
                maxPreviewDimension: 1800
            )

            self.proxy = loaded
            self.metadata = loaded.metadata
            updatePreview()
        } catch {
            alertTitle = "載入失敗"
            alertMessage = error.localizedDescription
        }
    }

    private func openInfoSheet() {
        if let current = previewImage {
            liveHistogram = RAWProcessingEngine.shared.computeHistogram(for: current)
        }
        isShowingInfoSheet = true
    }

    private func resetZoom() {
        zoomScale = 1.0
        lastZoomScale = 1.0
        panOffset = .zero
        lastPanOffset = .zero
    }

    private func clampPanOffset(in size: CGSize) {
        panOffset = clampedPan(panOffset, in: size, scale: zoomScale)
        lastPanOffset = panOffset
    }

    private func clampedPan(_ offset: CGSize, in size: CGSize, scale: CGFloat) -> CGSize {
        let maxX = max(0, (size.width * (scale - 1)) * 0.5)
        let maxY = max(0, (size.height * (scale - 1)) * 0.5)
        return CGSize(
            width: max(-maxX, min(maxX, offset.width)),
            height: max(-maxY, min(maxY, offset.height))
        )
    }

    private func updatePreview() {
        guard let proxy else { return }
        let showOverlay = (isShowingMaskOverlay || isDraggingGradientHandle) && selectedPanel == .mask
        let bypassGuides = isDraggingGuideLine && selectedPanel == .crop && cropSubMode == .geometry
        let rendered = RAWProcessingEngine.shared.renderPreview(
            proxy: proxy,
            parameters: parameters,
            showOriginal: isShowingOriginal,
            activeMaskID: activeMask?.id,
            showMaskOverlay: showOverlay,
            bypassGuidedWarp: bypassGuides
        )
        previewImage = rendered
        if isShowingMiniHistogram, let rendered {
            liveHistogram = RAWProcessingEngine.shared.computeHistogram(for: rendered)
        }
    }

    private func applyAutoGeometry() {
        guard let proxy else { return }
        let sourceImage = proxy.baseImage
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                RAWProcessingEngine.shared.detectAutoGeometry(for: sourceImage)
            }.value

            if let result {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                parameters.crop.guideLines = []
                isGuidedUprightActive = false
                parameters.crop.straightenAngle = result.straightenAngle
                parameters.crop.verticalPerspective = result.verticalPerspective
                parameters.crop.horizontalPerspective = result.horizontalPerspective
                isAutoGeometryApplied = true
                updatePreview()
                showToast(L("已自動校正水平與垂直透視"))
            } else {
                UISelectionFeedbackGenerator().selectionChanged()
                isAutoGeometryApplied = false
                showToast(L("畫面結構已端正，或可改用參考線手動拉正"))
            }
        }
    }

    private func applyAutoHorizon() {
        guard let proxy else { return }
        let sourceImage = proxy.baseImage
        Task {
            let angle = await Task.detached(priority: .userInitiated) {
                RAWProcessingEngine.shared.detectHorizonAngle(for: sourceImage)
            }.value

            if let angle, abs(angle) >= 0.2 {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                parameters.crop.straightenAngle = angle
                isAutoHorizonApplied = true
                updatePreview()
                showToast(LF("已自動水平校正 %+.1f°", angle))
            } else if angle != nil {
                UISelectionFeedbackGenerator().selectionChanged()
                parameters.crop.straightenAngle = 0
                isAutoHorizonApplied = false
                updatePreview()
                showToast(L("畫面已經很水平囉"))
            } else {
                isAutoHorizonApplied = false
                showToast(L("未偵測到明顯地平線，請手動拖動角度尺"))
            }
        }
    }

    private func applyAutoEnhance() {
        guard let proxy else { return }
        let currentCrop = parameters.crop
        if isAutoApplied {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            parameters.reset()
            parameters.crop = currentCrop
            isAutoApplied = false
            updatePreview()
            showToast(L("已還原自動調色"))
            return
        }

        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        var autoParams = RAWProcessingEngine.shared.computeAutoParameters(for: proxy.baseImage)
        autoParams.crop = currentCrop
        parameters = autoParams
        isAutoApplied = true
        updatePreview()
        showToast(L("已套用一鍵自動調色"))
    }

    private func performDelete() {
        guard let onDelete else { return }
        isDeleting = true
        Task {
            defer { isDeleting = false }
            let deleted = await onDelete(item)
            if deleted {
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                dismiss()
            } else {
                UINotificationFeedbackGenerator().notificationOccurred(.error)
            }
        }
    }

    private func showToast(_ text: String) {
        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
            toastMessage = text
        }
        Task {
            try? await Task.sleep(for: .seconds(1.8))
            withAnimation(.easeOut(duration: 0.25)) {
                if toastMessage == text {
                    toastMessage = nil
                }
            }
        }
    }

    private func exportImage() {
        guard let previewImage,
              let uiImg = RAWProcessingEngine.shared.makeUIImage(from: previewImage) else {
            return
        }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        exportSheetPayload = ExportSheetPayload(previewImage: uiImg)
    }

    private func performExportWithCurrentOptions() {
        let usesProFeatures = (item.fileKind == .raw)
            || parameters.hasActiveMasks
            || parameters.toneCurve.isModified
            || parameters.colorGrading.isModified
            || (exportFrameOptions.style != .none)

        if usesProFeatures && !storeManager.canExport {
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
            exportSheetPayload = nil
            isShowingPaywall = true
            return
        }

        isExporting = true
        let currentParams = parameters
        var currentFrame = exportFrameOptions
        currentFrame.includeWatermark = !storeManager.isPro
        let targetURL = item.url

        Task {
            defer { isExporting = false }
            do {
                try await RAWProcessingEngine.shared.exportFullResolutionJPEG(
                    url: targetURL,
                    parameters: currentParams,
                    frameOptions: currentFrame
                )
                if usesProFeatures {
                    storeManager.recordSuccessfulExport()
                }
                exportSheetPayload = nil
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                if storeManager.isPro || !usesProFeatures {
                    showToast(L("已匯出全解析度 JPEG 至相簿"))
                } else {
                    showToast(LF("已匯出至相簿（剩餘 %d 次免費）", storeManager.remainingFreeExports))
                }
            } catch {
                UINotificationFeedbackGenerator().notificationOccurred(.error)
                alertTitle = L("匯出失敗")
                alertMessage = error.localizedDescription
            }
        }
    }
}

// MARK: - Lightroom-Style Interactive Mask Overlays (3-Line Linear, Elliptical Radial, Soft Brush)

private func aspectFittedRect(container: CGSize, image: CGSize) -> CGRect {
    guard image.width > 0, image.height > 0, container.width > 0, container.height > 0 else {
        return CGRect(origin: .zero, size: container)
    }
    let scale = min(container.width / image.width, container.height / image.height)
    let w = image.width * scale
    let h = image.height * scale
    return CGRect(
        x: (container.width - w) * 0.5,
        y: (container.height - h) * 0.5,
        width: w,
        height: h
    )
}

/// Real Lightroom Mobile 3-line 2-point Linear Gradient control:
/// - Drag Start or End handles to rotate angle & stretch transition feather in one motion
/// - Drag Center Pin to move the gradient
/// - Drag anywhere else on the photo to draw a brand-new gradient from scratch!
private struct LinearGradientHandleOverlay: View {
    let imageSize: CGSize
    @Binding var mask: MaskParameters
    @Binding var isDragging: Bool
    let onChange: () -> Void

    private enum DragTarget {
        case none, start, end, center, drawNew(CGPoint)
    }
    @State private var activeTarget: DragTarget = .none
    @State private var dragOriginStart: CGPoint = .zero
    @State private var dragOriginEnd: CGPoint = .zero

    var body: some View {
        GeometryReader { geo in
            let rect = aspectFittedRect(container: geo.size, image: imageSize)
            let pStart = CGPoint(x: rect.minX + rect.width * mask.linearStartX, y: rect.minY + rect.height * mask.linearStartY)
            let pEnd = CGPoint(x: rect.minX + rect.width * mask.linearEndX, y: rect.minY + rect.height * mask.linearEndY)
            let pMid = CGPoint(x: (pStart.x + pEnd.x) * 0.5, y: (pStart.y + pEnd.y) * 0.5)
            let angleRad = atan2(pEnd.y - pStart.y, pEnd.x - pStart.x)
            let perpDeg = (angleRad * 180.0 / .pi) + 90.0
            let lineLen = max(rect.width, rect.height) * 1.6

            ZStack {
                // Start line (100% mask edge)
                Rectangle()
                    .fill(Color.white.opacity(isDragging ? 0.8 : 0.45))
                    .frame(width: lineLen, height: 1)
                    .rotationEffect(.degrees(perpDeg))
                    .position(pStart)
                    .allowsHitTesting(false)

                // Center line (50% transition midpoint)
                Rectangle()
                    .fill(Color.white.opacity(isDragging ? 0.55 : 0.25))
                    .frame(width: lineLen, height: 0.75)
                    .rotationEffect(.degrees(perpDeg))
                    .position(pMid)
                    .allowsHitTesting(false)

                // End line (0% mask edge)
                Rectangle()
                    .fill(Color.white.opacity(isDragging ? 0.8 : 0.45))
                    .frame(width: lineLen, height: 1)
                    .rotationEffect(.degrees(perpDeg))
                    .position(pEnd)
                    .allowsHitTesting(false)

                // Spine connecting Start -> End
                Path { path in
                    path.move(to: pStart)
                    path.addLine(to: pEnd)
                }
                .stroke(Color.white.opacity(0.65), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                .allowsHitTesting(false)

                // Start & End handles
                handleDot(at: pStart, size: 13, filled: false)
                handleDot(at: pEnd, size: 13, filled: false)

                // Center Pin handle
                handleDot(at: pMid, size: 17, filled: true)
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard rect.width > 1, rect.height > 1 else { return }
                        if !isDragging {
                            isDragging = true
                            let loc = value.startLocation
                            let dMid = hypot(loc.x - pMid.x, loc.y - pMid.y)
                            let dStart = hypot(loc.x - pStart.x, loc.y - pStart.y)
                            let dEnd = hypot(loc.x - pEnd.x, loc.y - pEnd.y)
                            let hitRadius: CGFloat = 34
                            if dMid < hitRadius && dMid <= dStart && dMid <= dEnd {
                                activeTarget = .center
                                dragOriginStart = CGPoint(x: mask.linearStartX, y: mask.linearStartY)
                                dragOriginEnd = CGPoint(x: mask.linearEndX, y: mask.linearEndY)
                            } else if dStart < hitRadius && dStart <= dEnd {
                                activeTarget = .start
                            } else if dEnd < hitRadius {
                                activeTarget = .end
                            } else {
                                activeTarget = .drawNew(loc)
                            }
                        }

                        let nx = max(-0.2, min(1.2, (value.location.x - rect.minX) / rect.width))
                        let ny = max(-0.2, min(1.2, (value.location.y - rect.minY) / rect.height))

                        switch activeTarget {
                        case .start:
                            mask.linearStartX = nx
                            mask.linearStartY = ny
                        case .end:
                            mask.linearEndX = nx
                            mask.linearEndY = ny
                        case .center:
                            let dx = value.translation.width / rect.width
                            let dy = value.translation.height / rect.height
                            mask.linearStartX = max(-0.3, min(1.3, dragOriginStart.x + dx))
                            mask.linearStartY = max(-0.3, min(1.3, dragOriginStart.y + dy))
                            mask.linearEndX = max(-0.3, min(1.3, dragOriginEnd.x + dx))
                            mask.linearEndY = max(-0.3, min(1.3, dragOriginEnd.y + dy))
                        case .drawNew(let origin):
                            let ox = max(0.0, min(1.0, (origin.x - rect.minX) / rect.width))
                            let oy = max(0.0, min(1.0, (origin.y - rect.minY) / rect.height))
                            mask.linearStartX = ox
                            mask.linearStartY = oy
                            mask.linearEndX = nx
                            mask.linearEndY = ny
                        case .none:
                            break
                        }
                        onChange()
                    }
                    .onEnded { _ in
                        isDragging = false
                        activeTarget = .none
                        onChange()
                    }
            )
        }
    }

    private func handleDot(at point: CGPoint, size: CGFloat, filled: Bool) -> some View {
        Circle()
            .fill(filled ? Color.white : Color.black.opacity(0.45))
            .frame(width: size, height: size)
            .overlay(
                Circle()
                    .stroke(Color.white, lineWidth: filled ? 2 : 1.8)
            )
            .shadow(color: .black.opacity(0.55), radius: 3)
            .position(point)
            .allowsHitTesting(false)
    }
}

/// Real Lightroom Mobile Elliptical Radial Gradient control:
/// - Center Pin moves ellipse
/// - Right Edge Handle stretches width (`radiusX`) & rotates angle (`radialAngle`)
/// - Bottom Edge Handle stretches height (`radiusY`) independently
private struct RadialGradientHandleOverlay: View {
    let imageSize: CGSize
    @Binding var mask: MaskParameters
    @Binding var isDragging: Bool
    let onChange: () -> Void

    private enum DragTarget {
        case none, center, widthRotate, height
    }
    @State private var activeTarget: DragTarget = .none

    var body: some View {
        GeometryReader { geo in
            let rect = aspectFittedRect(container: geo.size, image: imageSize)
            let cx = rect.minX + rect.width * mask.centerX
            let cy = rect.minY + rect.height * mask.centerY
            let rx = max(14, rect.width * mask.radiusX)
            let ry = max(14, rect.height * mask.radiusY)
            let rad = mask.radialAngle * .pi / 180.0
            let cosA = cos(rad)
            let sinA = sin(rad)

            let pCenter = CGPoint(x: cx, y: cy)
            let pRight = CGPoint(x: cx + rx * cosA, y: cy + rx * sinA)
            let pBottom = CGPoint(x: cx - ry * sinA, y: cy + ry * cosA)

            let innerScale = max(0.06, 1.0 - (mask.feather / 100.0) * 0.94)

            ZStack {
                // Outer ellipse boundary
                Ellipse()
                    .stroke(Color.white.opacity(isDragging ? 0.85 : 0.55), style: StrokeStyle(lineWidth: 1.2, dash: [5, 4]))
                    .frame(width: rx * 2, height: ry * 2)
                    .rotationEffect(.degrees(mask.radialAngle))
                    .position(pCenter)
                    .allowsHitTesting(false)

                // Inner feather ring
                Ellipse()
                    .stroke(Color.white.opacity(isDragging ? 0.45 : 0.22), lineWidth: 0.75)
                    .frame(width: rx * 2 * innerScale, height: ry * 2 * innerScale)
                    .rotationEffect(.degrees(mask.radialAngle))
                    .position(pCenter)
                    .allowsHitTesting(false)

                // Width + Rotate Handle (Right)
                Circle()
                    .fill(Color.black.opacity(0.45))
                    .frame(width: 14, height: 14)
                    .overlay(Circle().stroke(Color.white, lineWidth: 1.8))
                    .shadow(color: .black.opacity(0.55), radius: 3)
                    .position(pRight)
                    .allowsHitTesting(false)

                // Height Handle (Bottom)
                Circle()
                    .fill(Color.black.opacity(0.45))
                    .frame(width: 14, height: 14)
                    .overlay(Circle().stroke(Color.white, lineWidth: 1.8))
                    .shadow(color: .black.opacity(0.55), radius: 3)
                    .position(pBottom)
                    .allowsHitTesting(false)

                // Center Pin
                Circle()
                    .fill(Color.white)
                    .frame(width: 16, height: 16)
                    .overlay(Circle().stroke(Color.black.opacity(0.45), lineWidth: 1.5))
                    .shadow(color: .black.opacity(0.55), radius: 4)
                    .position(pCenter)
                    .allowsHitTesting(false)
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard rect.width > 1, rect.height > 1 else { return }
                        if !isDragging {
                            isDragging = true
                            let loc = value.startLocation
                            let dRight = hypot(loc.x - pRight.x, loc.y - pRight.y)
                            let dBottom = hypot(loc.x - pBottom.x, loc.y - pBottom.y)
                            if dRight < 34 && dRight <= dBottom {
                                activeTarget = .widthRotate
                            } else if dBottom < 34 {
                                activeTarget = .height
                            } else {
                                activeTarget = .center
                            }
                        }

                        switch activeTarget {
                        case .center:
                            mask.centerX = max(0.0, min(1.0, (value.location.x - rect.minX) / rect.width))
                            mask.centerY = max(0.0, min(1.0, (value.location.y - rect.minY) / rect.height))
                        case .widthRotate:
                            let vx = value.location.x - cx
                            let vy = value.location.y - cy
                            let dist = max(14, hypot(vx, vy))
                            mask.radiusX = max(0.06, min(0.95, dist / rect.width))
                            mask.radialAngle = atan2(vy, vx) * 180.0 / .pi
                        case .height:
                            let vx = value.location.x - cx
                            let vy = value.location.y - cy
                            let dist = max(14, hypot(vx, vy))
                            mask.radiusY = max(0.06, min(0.95, dist / rect.height))
                        case .none:
                            break
                        }
                        onChange()
                    }
                    .onEnded { _ in
                        isDragging = false
                        activeTarget = .none
                        onChange()
                    }
            )
        }
    }
}

/// Interactive Freehand Soft Brush painting canvas (respects active pinch-zoom & pan).
private struct BrushCanvasOverlay: View {
    let imageSize: CGSize
    @Binding var mask: MaskParameters
    let isEraser: Bool
    @Binding var isPainting: Bool
    let onChange: () -> Void

    @State private var activeStrokeIndex: Int?
    @State private var cursorPosition: CGPoint?

    var body: some View {
        GeometryReader { geo in
            let rect = aspectFittedRect(container: geo.size, image: imageSize)
            let brushDiameter = max(10, min(rect.width, rect.height) * mask.brushSize)

            ZStack {
                if let cursor = cursorPosition, isPainting {
                    Circle()
                        .stroke(isEraser ? Color.white : Color(red: 1.0, green: 0.32, blue: 0.32), lineWidth: 1.5)
                        .frame(width: brushDiameter, height: brushDiameter)
                        .position(cursor)
                        .allowsHitTesting(false)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard rect.width > 1, rect.height > 1 else { return }
                        let nx = max(0.0, min(1.0, (value.location.x - rect.minX) / rect.width))
                        let ny = max(0.0, min(1.0, (value.location.y - rect.minY) / rect.height))
                        let pt = MaskPoint(x: nx, y: ny)
                        cursorPosition = value.location

                        if activeStrokeIndex == nil {
                            isPainting = true
                            let stroke = BrushStroke(points: [pt], size: mask.brushSize, isEraser: isEraser)
                            mask.brushStrokes.append(stroke)
                            activeStrokeIndex = mask.brushStrokes.count - 1
                        } else if let idx = activeStrokeIndex, idx < mask.brushStrokes.count {
                            if let last = mask.brushStrokes[idx].points.last {
                                let d = hypot(pt.x - last.x, pt.y - last.y)
                                if d > 0.004 {
                                    mask.brushStrokes[idx].points.append(pt)
                                }
                            } else {
                                mask.brushStrokes[idx].points.append(pt)
                            }
                        }
                        onChange()
                    }
                    .onEnded { _ in
                        isPainting = false
                        activeStrokeIndex = nil
                        cursorPosition = nil
                        onChange()
                    }
            )
        }
    }
}

// MARK: - Dynamic 3x3 / 9x9 Crop & Horizon Alignment Grid

private struct CropGridOverlay: View {
    let imageSize: CGSize
    let dense: Bool

    var body: some View {
        GeometryReader { geo in
            let container = geo.size
            let imgW = max(1, imageSize.width)
            let imgH = max(1, imageSize.height)
            let scale = min(container.width / imgW, container.height / imgH)
            let drawW = imgW * scale
            let drawH = imgH * scale
            let originX = (container.width - drawW) * 0.5
            let originY = (container.height - drawH) * 0.5
            let divisions = dense ? 9 : 3

            Path { path in
                let rect = CGRect(x: originX, y: originY, width: drawW, height: drawH)
                path.addRect(rect)
                for i in 1..<divisions {
                    let x = originX + drawW * CGFloat(i) / CGFloat(divisions)
                    path.move(to: CGPoint(x: x, y: originY))
                    path.addLine(to: CGPoint(x: x, y: originY + drawH))
                    let y = originY + drawH * CGFloat(i) / CGFloat(divisions)
                    path.move(to: CGPoint(x: originX, y: y))
                    path.addLine(to: CGPoint(x: originX + drawW, y: y))
                }
            }
            .stroke(Color.white.opacity(dense ? 0.35 : 0.55), lineWidth: dense ? 0.5 : 0.75)

            // Crisp corner brackets like Apple Photos / Lightroom
            Path { path in
                let len: CGFloat = 16
                let minX = originX, maxX = originX + drawW
                let minY = originY, maxY = originY + drawH
                // Top-left
                path.move(to: CGPoint(x: minX, y: minY + len))
                path.addLine(to: CGPoint(x: minX, y: minY))
                path.addLine(to: CGPoint(x: minX + len, y: minY))
                // Top-right
                path.move(to: CGPoint(x: maxX - len, y: minY))
                path.addLine(to: CGPoint(x: maxX, y: minY))
                path.addLine(to: CGPoint(x: maxX, y: minY + len))
                // Bottom-left
                path.move(to: CGPoint(x: minX, y: maxY - len))
                path.addLine(to: CGPoint(x: minX, y: maxY))
                path.addLine(to: CGPoint(x: minX + len, y: maxY))
                // Bottom-right
                path.move(to: CGPoint(x: maxX - len, y: maxY))
                path.addLine(to: CGPoint(x: maxX, y: maxY))
                path.addLine(to: CGPoint(x: maxX, y: maxY - len))
            }
            .stroke(Color.white, lineWidth: 2)
        }
    }
}

// MARK: - Minimalist Precision Degree Dial Ruler

private struct PrecisionDialRuler: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    let accentColor: Color
    @Binding var isDragging: Bool

    @State private var lastSnapBucket: Int = 0
    private let tickCount = 49

    var body: some View {
        GeometryReader { geo in
            let width = max(1, geo.size.width)
            let span = range.upperBound - range.lowerBound
            let normVal = span > 0 ? (value - range.lowerBound) / span : 0.5
            let thumbX = max(0, min(width, width * normVal))
            let centerX = width * 0.5

            ZStack(alignment: .leading) {
                HStack(spacing: 0) {
                    ForEach(0..<tickCount, id: \.self) { i in
                        let isCenter = i == tickCount / 2
                        let isMajor = i % 6 == 0
                        Rectangle()
                            .fill(Color.white.opacity(isCenter ? 0.85 : (isMajor ? 0.35 : 0.14)))
                            .frame(width: 1, height: isCenter ? 18 : (isMajor ? 12 : 7))
                        if i < tickCount - 1 {
                            Spacer(minLength: 0)
                        }
                    }
                }

                let startX = min(centerX, thumbX)
                let fillW = abs(thumbX - centerX)
                Rectangle()
                    .fill(Color.white.opacity(0.85))
                    .frame(width: max(1, fillW), height: 1.5)
                    .offset(x: startX, y: 12)

                Rectangle()
                    .fill(Color.white)
                    .frame(width: 2, height: 22)
                    .offset(x: thumbX - 1)
            }
            .frame(height: 36)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { gesture in
                        isDragging = true
                        let ratio = max(0, min(1, gesture.location.x / width))
                        var updated = range.lowerBound + ratio * span

                        if abs(updated) < 1.0 {
                            updated = 0.0
                        }

                        let bucket = Int((updated / 5.0).rounded())
                        if bucket != lastSnapBucket || (updated == 0.0 && lastSnapBucket != 999) {
                            if updated == 0.0 {
                                UISelectionFeedbackGenerator().selectionChanged()
                                lastSnapBucket = 999
                            } else if bucket != lastSnapBucket {
                                UISelectionFeedbackGenerator().selectionChanged()
                                lastSnapBucket = bucket
                            }
                        }

                        value = (updated * 10.0).rounded() / 10.0
                    }
                    .onEnded { _ in
                        isDragging = false
                    }
            )
            .onTapGesture(count: 2) {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                value = 0.0
            }
        }
        .frame(height: 36)
    }
}

// MARK: - Clean Minimalist Hairline Slider Row (Lightroom Mobile Style)

private struct ProPillSliderRow: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let defaultValue: Double
    let displayText: String
    let accentColor: Color
    let trackGradient: LinearGradient?
    let onChange: () -> Void

    @State private var snappedAtDefault = false

    private var isModified: Bool {
        abs(value - defaultValue) > (range.upperBound - range.lowerBound) * 0.002
    }

    var body: some View {
        VStack(spacing: 4) {
            HStack {
                Text(L(title))
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(.white.opacity(0.78))
                Spacer()
                Text(displayText)
                    .font(.system(size: 12, weight: .medium, design: .monospaced))
                    .foregroundStyle(isModified ? .white : .white.opacity(0.45))
            }
            .contentShape(Rectangle())
            .onTapGesture(count: 2) {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                value = defaultValue
                onChange()
            }

            GeometryReader { geo in
                let width = max(1, geo.size.width)
                let span = range.upperBound - range.lowerBound
                let normVal = span > 0 ? (value - range.lowerBound) / span : 0.5
                let normDef = span > 0 ? (defaultValue - range.lowerBound) / span : 0.5
                let thumbX = max(0, min(width, width * normVal))
                let defX = max(0, min(width, width * normDef))

                ZStack(alignment: .leading) {
                    if let trackGradient {
                        Capsule()
                            .fill(trackGradient.opacity(0.55))
                            .frame(height: 2.5)
                    } else {
                        Capsule()
                            .fill(Color.white.opacity(0.18))
                            .frame(height: 2)

                        let barStart = min(defX, thumbX)
                        let barWidth = abs(thumbX - defX)
                        Capsule()
                            .fill(Color.white.opacity(0.9))
                            .frame(width: max(1, barWidth), height: 2)
                            .offset(x: barStart)
                    }

                    if defaultValue > range.lowerBound && defaultValue < range.upperBound {
                        Rectangle()
                            .fill(Color.white.opacity(0.4))
                            .frame(width: 1, height: 6)
                            .offset(x: defX - 0.5)
                    }

                    Circle()
                        .fill(Color.white)
                        .frame(width: 14, height: 14)
                        .shadow(color: .black.opacity(0.45), radius: 2, y: 1)
                        .offset(x: thumbX - 7)
                }
                .frame(height: 20)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { gesture in
                            let ratio = max(0, min(1, gesture.location.x / width))
                            var updated = range.lowerBound + ratio * span

                            let snap = span * 0.022
                            if abs(updated - defaultValue) < snap {
                                updated = defaultValue
                                if !snappedAtDefault {
                                    UISelectionFeedbackGenerator().selectionChanged()
                                    snappedAtDefault = true
                                }
                            } else {
                                snappedAtDefault = false
                            }

                            value = updated
                            onChange()
                        }
                )
            }
            .frame(height: 20)
        }
    }
}

// MARK: - Interactive LR-Style Tone Curve Editor

private struct ToneCurveEditorView: View {
    @Binding var channel: ToneCurveChannel
    let allCurves: ToneCurveParameters
    let activeChannelType: CurveChannelType
    let onChange: () -> Void

    @State private var activePointIndex: Int?

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height

            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color(white: 0.04))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .stroke(Color.white.opacity(0.12), lineWidth: 0.5)
                    )

                Path { path in
                    for i in 1..<4 {
                        let gx = w * CGFloat(i) / 4.0
                        path.move(to: CGPoint(x: gx, y: 0))
                        path.addLine(to: CGPoint(x: gx, y: h))
                        let gy = h * CGFloat(i) / 4.0
                        path.move(to: CGPoint(x: 0, y: gy))
                        path.addLine(to: CGPoint(x: w, y: gy))
                    }
                    path.move(to: CGPoint(x: 0, y: h))
                    path.addLine(to: CGPoint(x: w, y: 0))
                }
                .stroke(Color.white.opacity(0.1), style: StrokeStyle(lineWidth: 0.75, dash: [3, 3]))

                if activeChannelType != .master && allCurves.master.isModified {
                    splinePath(for: allCurves.master, width: w, height: h)
                        .stroke(Color.white.opacity(0.22), lineWidth: 1)
                }
                if activeChannelType != .red && allCurves.red.isModified {
                    splinePath(for: allCurves.red, width: w, height: h)
                        .stroke(CurveChannelType.red.color.opacity(0.3), lineWidth: 1)
                }
                if activeChannelType != .green && allCurves.green.isModified {
                    splinePath(for: allCurves.green, width: w, height: h)
                        .stroke(CurveChannelType.green.color.opacity(0.3), lineWidth: 1)
                }
                if activeChannelType != .blue && allCurves.blue.isModified {
                    splinePath(for: allCurves.blue, width: w, height: h)
                        .stroke(CurveChannelType.blue.color.opacity(0.3), lineWidth: 1)
                }

                splinePath(for: channel, width: w, height: h)
                    .stroke(activeChannelType.color, style: StrokeStyle(lineWidth: 2, lineCap: .round))

                ForEach(channel.points.indices, id: \.self) { idx in
                    let pt = channel.points[idx]
                    let px = CGFloat(pt.x) * w
                    let py = (1.0 - CGFloat(pt.y)) * h
                    let isDragging = activePointIndex == idx

                    Circle()
                        .fill(isDragging ? activeChannelType.color : Color.black)
                        .frame(width: isDragging ? 14 : 11, height: isDragging ? 14 : 11)
                        .overlay(Circle().stroke(activeChannelType.color, lineWidth: 2))
                        .position(x: px, y: py)
                }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { gesture in
                        let nx = max(0.0, min(1.0, Double(gesture.location.x / max(1, w))))
                        let ny = max(0.0, min(1.0, 1.0 - Double(gesture.location.y / max(1, h))))

                        if activePointIndex == nil {
                            var bestIdx = 0
                            var bestDist = Double.greatestFiniteMagnitude
                            for (i, pt) in channel.points.enumerated() {
                                let d = hypot(pt.x - nx, pt.y - ny)
                                if d < bestDist {
                                    bestDist = d
                                    bestIdx = i
                                }
                            }
                            activePointIndex = bestIdx
                            UISelectionFeedbackGenerator().selectionChanged()
                        }

                        if let idx = activePointIndex, idx < channel.points.count {
                            if idx == 0 {
                                channel.points[idx].x = 0.0
                            } else if idx == channel.points.count - 1 {
                                channel.points[idx].x = 1.0
                            } else {
                                let minX = channel.points[idx - 1].x + 0.06
                                let maxX = channel.points[idx + 1].x - 0.06
                                channel.points[idx].x = max(minX, min(maxX, nx))
                            }
                            channel.points[idx].y = ny
                            onChange()
                        }
                    }
                    .onEnded { _ in
                        activePointIndex = nil
                    }
            )
            .onTapGesture(count: 2) {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                channel.reset()
                onChange()
            }
        }
    }

    private func splinePath(for curve: ToneCurveChannel, width: CGFloat, height: CGFloat) -> Path {
        let samples = curve.buildLUT(count: 65)
        return Path { path in
            for (i, yVal) in samples.enumerated() {
                let x = width * CGFloat(i) / CGFloat(samples.count - 1)
                let y = (1.0 - CGFloat(yVal)) * height
                if i == 0 {
                    path.move(to: CGPoint(x: x, y: y))
                } else {
                    path.addLine(to: CGPoint(x: x, y: y))
                }
            }
        }
    }
}

// MARK: - Interactive LR-Style HSV Color Wheel

private struct ColorWheelControl: View {
    @Binding var wheel: ColorWheelValue
    let onChange: () -> Void

    @State private var snappedCenter = false

    private let hueGradient = AngularGradient(
        gradient: Gradient(colors: [
            Color(hue: 0.0, saturation: 0.85, brightness: 0.95),
            Color(hue: 1.0 / 6.0, saturation: 0.85, brightness: 0.95),
            Color(hue: 2.0 / 6.0, saturation: 0.85, brightness: 0.95),
            Color(hue: 3.0 / 6.0, saturation: 0.85, brightness: 0.95),
            Color(hue: 4.0 / 6.0, saturation: 0.85, brightness: 0.95),
            Color(hue: 5.0 / 6.0, saturation: 0.85, brightness: 0.95),
            Color(hue: 1.0, saturation: 0.85, brightness: 0.95)
        ]),
        center: .center
    )

    var body: some View {
        GeometryReader { geo in
            let size = min(geo.size.width, geo.size.height)
            let radius = size * 0.5
            let center = CGPoint(x: geo.size.width * 0.5, y: geo.size.height * 0.5)

            let angleRad = wheel.hue * .pi / 180.0
            let thumbR = CGFloat(wheel.saturation) * (radius - 10)
            let thumbPos = CGPoint(
                x: center.x + cos(angleRad) * thumbR,
                y: center.y + sin(angleRad) * thumbR
            )

            ZStack {
                Circle()
                    .fill(hueGradient)
                    .opacity(0.32)

                Circle()
                    .fill(
                        RadialGradient(
                            colors: [Color(white: 0.14), Color.clear],
                            center: .center,
                            startRadius: 0,
                            endRadius: radius
                        )
                    )

                Circle()
                    .strokeBorder(hueGradient, lineWidth: 5)

                Circle()
                    .stroke(Color.white.opacity(0.12), lineWidth: 0.5)
                    .frame(width: size * 0.5, height: size * 0.5)

                Path { path in
                    path.move(to: CGPoint(x: center.x - 6, y: center.y))
                    path.addLine(to: CGPoint(x: center.x + 6, y: center.y))
                    path.move(to: CGPoint(x: center.x, y: center.y - 6))
                    path.addLine(to: CGPoint(x: center.x, y: center.y + 6))
                }
                .stroke(Color.white.opacity(0.35), lineWidth: 1)

                if wheel.saturation > 0.01 {
                    Path { path in
                        path.move(to: center)
                        path.addLine(to: thumbPos)
                    }
                    .stroke(Color.white.opacity(0.45), lineWidth: 1)
                }

                Circle()
                    .fill(
                        wheel.saturation > 0.01
                            ? Color(hue: wheel.hue / 360.0, saturation: max(0.35, wheel.saturation), brightness: 1.0)
                            : Color.white
                    )
                    .frame(width: 16, height: 16)
                    .overlay(Circle().stroke(Color.white, lineWidth: 2))
                    .shadow(color: .black.opacity(0.6), radius: 3)
                    .position(thumbPos)
            }
            .contentShape(Circle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { gesture in
                        let dx = gesture.location.x - center.x
                        let dy = gesture.location.y - center.y
                        let dist = hypot(dx, dy)
                        let maxR = max(1, radius - 10)
                        let normSat = min(1.0, Double(dist / maxR))

                        if normSat < 0.06 {
                            wheel.saturation = 0.0
                            if !snappedCenter {
                                UISelectionFeedbackGenerator().selectionChanged()
                                snappedCenter = true
                            }
                        } else {
                            snappedCenter = false
                            var deg = atan2(dy, dx) * 180.0 / .pi
                            if deg < 0 { deg += 360.0 }
                            wheel.hue = Double(deg)
                            wheel.saturation = normSat
                        }
                        onChange()
                    }
            )
            .onTapGesture(count: 2) {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                wheel.hue = 0
                wheel.saturation = 0
                onChange()
            }
        }
    }
}


// MARK: - Lightroom-Style Interactive Guided Upright Overlay (Draw 2–4 Reference Lines on Crooked Walls/Horizons)

private struct GuidedUprightOverlay: View {
    let imageSize: CGSize
    @Binding var guideLines: [GeometryGuideLine]
    @Binding var isDragging: Bool
    let onChange: () -> Void

    private enum ActiveDrag {
        case newLine(UUID)
        case startPoint(UUID)
        case endPoint(UUID)
    }

    @State private var activeDrag: ActiveDrag?

    private let verticalColor = Color(red: 0.25, green: 0.85, blue: 1.0)
    private let horizontalColor = Color(red: 0.98, green: 0.75, blue: 0.25)

    var body: some View {
        GeometryReader { geo in
            let rect = aspectFittedRect(container: geo.size, image: imageSize)

            ZStack {
                Color.clear.contentShape(Rectangle())

                // Render existing reference lines
                ForEach(guideLines) { line in
                    let p1 = CGPoint(
                        x: rect.minX + CGFloat(line.start.x) * rect.width,
                        y: rect.minY + CGFloat(line.start.y) * rect.height
                    )
                    let p2 = CGPoint(
                        x: rect.minX + CGFloat(line.end.x) * rect.width,
                        y: rect.minY + CGFloat(line.end.y) * rect.height
                    )
                    let lineColor = line.isVertical ? verticalColor : horizontalColor

                    Path { path in
                        path.move(to: p1)
                        path.addLine(to: p2)
                    }
                    .stroke(Color.black.opacity(0.6), style: StrokeStyle(lineWidth: 4.5, lineCap: .round))

                    Path { path in
                        path.move(to: p1)
                        path.addLine(to: p2)
                    }
                    .stroke(lineColor, style: StrokeStyle(lineWidth: 2.2, lineCap: .round))

                    // Orientation badge at midpoint
                    Text(line.isVertical ? L("垂直") : L("水平"))
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(lineColor, in: Capsule())
                        .position(x: (p1.x + p2.x) * 0.5, y: (p1.y + p2.y) * 0.5)
                        .allowsHitTesting(false)

                    // Crisp draggable endpoint rings (start & end)
                    Circle()
                        .fill(lineColor)
                        .frame(width: 14, height: 14)
                        .overlay(Circle().stroke(Color.white, lineWidth: 2.2))
                        .shadow(color: .black.opacity(0.65), radius: 3)
                        .position(p1)
                        .allowsHitTesting(false)

                    Circle()
                        .fill(lineColor)
                        .frame(width: 14, height: 14)
                        .overlay(Circle().stroke(Color.white, lineWidth: 2.2))
                        .shadow(color: .black.opacity(0.65), radius: 3)
                        .position(p2)
                        .allowsHitTesting(false)
                }
            }
            .gesture(
                DragGesture(minimumDistance: 2)
                    .onChanged { value in
                        let loc = value.location
                        let norm = NormalizedPoint(
                            x: Double(max(0.01, min(0.99, (loc.x - rect.minX) / max(1, rect.width)))),
                            y: Double(max(0.01, min(0.99, (loc.y - rect.minY) / max(1, rect.height))))
                        )

                        if activeDrag == nil {
                            // 1. Check if grabbing an existing line endpoint (36pt hit radius)
                            var matched: ActiveDrag?
                            var bestDist: CGFloat = 36
                            for line in guideLines {
                                let sp = CGPoint(
                                    x: rect.minX + CGFloat(line.start.x) * rect.width,
                                    y: rect.minY + CGFloat(line.start.y) * rect.height
                                )
                                let ep = CGPoint(
                                    x: rect.minX + CGFloat(line.end.x) * rect.width,
                                    y: rect.minY + CGFloat(line.end.y) * rect.height
                                )
                                let ds = hypot(value.startLocation.x - sp.x, value.startLocation.y - sp.y)
                                if ds < bestDist {
                                    bestDist = ds
                                    matched = .startPoint(line.id)
                                }
                                let de = hypot(value.startLocation.x - ep.x, value.startLocation.y - ep.y)
                                if de < bestDist {
                                    bestDist = de
                                    matched = .endPoint(line.id)
                                }
                            }

                            if let matched {
                                activeDrag = matched
                                isDragging = true
                                onChange()
                            } else if guideLines.count < 4 {
                                let startNorm = NormalizedPoint(
                                    x: Double(max(0.01, min(0.99, (value.startLocation.x - rect.minX) / max(1, rect.width)))),
                                    y: Double(max(0.01, min(0.99, (value.startLocation.y - rect.minY) / max(1, rect.height))))
                                )
                                let newLine = GeometryGuideLine(start: startNorm, end: norm)
                                guideLines.append(newLine)
                                activeDrag = .newLine(newLine.id)
                                isDragging = true
                                onChange()
                            }
                        }

                        guard let drag = activeDrag else { return }
                        switch drag {
                        case .newLine(let id), .endPoint(let id):
                            if let idx = guideLines.firstIndex(where: { $0.id == id }) {
                                guideLines[idx].end = norm
                            }
                        case .startPoint(let id):
                            if let idx = guideLines.firstIndex(where: { $0.id == id }) {
                                guideLines[idx].start = norm
                            }
                        }
                    }
                    .onEnded { _ in
                        // Drop tiny accidental tap lines
                        if case .newLine(let id) = activeDrag,
                           let idx = guideLines.firstIndex(where: { $0.id == id }) {
                            let l = guideLines[idx]
                            if hypot(l.end.x - l.start.x, l.end.y - l.start.y) < 0.04 {
                                guideLines.remove(at: idx)
                            } else if guideLines.count >= 2 {
                                UINotificationFeedbackGenerator().notificationOccurred(.success)
                            }
                        }
                        activeDrag = nil
                        isDragging = false
                        onChange()
                    }
            )
        }
    }
}
