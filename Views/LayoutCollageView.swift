import Photos
import PhotosUI
import SwiftUI
import UIKit

enum CollageTemplate: String, CaseIterable, Identifiable {
    case leftOneRightThree = "1:3"
    case leftOneRightTwo = "1:2"
    case threeRows = "三橫格"
    case twoRows = "二橫格"
    case topOneBottomTwo = "1+2"

    var id: String { rawValue }

    var localizedTitle: String {
        L(rawValue)
    }

    var slotCount: Int {
        switch self {
        case .twoRows: return 2
        case .threeRows, .topOneBottomTwo, .leftOneRightTwo: return 3
        case .leftOneRightThree: return 4
        }
    }

    /// Normalized frames in 0...1 canvas coordinates (top-left origin).
    func normalizedFrames(spacing: CGFloat) -> [CGRect] {
        let s = spacing
        switch self {
        case .leftOneRightThree:
            let leftW: CGFloat = 0.50
            let rightX = leftW + s
            let rightW = 1.0 - rightX
            let rowH = (1.0 - s * 2) / 3.0
            return [
                CGRect(x: 0, y: 0, width: leftW, height: 1),
                CGRect(x: rightX, y: 0, width: rightW, height: rowH),
                CGRect(x: rightX, y: rowH + s, width: rightW, height: rowH),
                CGRect(x: rightX, y: (rowH + s) * 2, width: rightW, height: rowH)
            ]
        case .leftOneRightTwo:
            let leftW: CGFloat = 0.50
            let rightX = leftW + s
            let rightW = 1.0 - rightX
            let halfH = (1.0 - s) / 2.0
            return [
                CGRect(x: 0, y: 0, width: leftW, height: 1),
                CGRect(x: rightX, y: 0, width: rightW, height: halfH),
                CGRect(x: rightX, y: halfH + s, width: rightW, height: halfH)
            ]
        case .threeRows:
            let h = (1.0 - s * 2) / 3.0
            return [
                CGRect(x: 0, y: 0, width: 1, height: h),
                CGRect(x: 0, y: h + s, width: 1, height: h),
                CGRect(x: 0, y: (h + s) * 2, width: 1, height: h)
            ]
        case .twoRows:
            let h = (1.0 - s) / 2.0
            return [
                CGRect(x: 0, y: 0, width: 1, height: h),
                CGRect(x: 0, y: h + s, width: 1, height: h)
            ]
        case .topOneBottomTwo:
            let topH: CGFloat = 0.54
            let botY = topH + s
            let botH = 1.0 - botY
            let halfW = (1.0 - s) / 2.0
            return [
                CGRect(x: 0, y: 0, width: 1, height: topH),
                CGRect(x: 0, y: botY, width: halfW, height: botH),
                CGRect(x: halfW + s, y: botY, width: halfW, height: botH)
            ]
        }
    }
}

enum CollageAspectRatio: String, CaseIterable, Identifiable {
    case square = "1:1"
    case portrait4x5 = "4:5"
    case story9x16 = "9:16"

    var id: String { rawValue }

    var ratio: CGFloat {
        switch self {
        case .square: return 1.0
        case .portrait4x5: return 4.0 / 5.0
        case .story9x16: return 9.0 / 16.0
        }
    }

    var exportSize: CGSize {
        switch self {
        case .square: return CGSize(width: 2160, height: 2160)
        case .portrait4x5: return CGSize(width: 1728, height: 2160)
        case .story9x16: return CGSize(width: 1080, height: 1920)
        }
    }
}

enum CollageBorderStyle: String, CaseIterable, Identifiable {
    case seamless = "無縫"
    case dark = "細黑框"
    case white = "細白框"

    var id: String { rawValue }
    var localizedTitle: String { L(rawValue) }

    var backgroundColor: UIColor {
        switch self {
        case .seamless, .dark: return .black
        case .white: return .white
        }
    }

    var swiftUIColor: Color {
        switch self {
        case .seamless, .dark: return .black
        case .white: return .white
        }
    }

    var normalizedSpacing: CGFloat {
        switch self {
        case .seamless: return 0.0
        case .dark, .white: return 0.012
        }
    }

    var outerInsetFraction: CGFloat {
        switch self {
        case .seamless: return 0.0
        case .dark, .white: return 0.018
        }
    }
}

struct LayoutCollageView: View {
    @Environment(\.dismiss) private var dismiss

    @State private var selectedTemplate: CollageTemplate = .leftOneRightThree
    @State private var aspectRatio: CollageAspectRatio = .square
    @State private var borderStyle: CollageBorderStyle = .seamless
    @State private var slotImages: [Int: UIImage] = [:]
    @State private var slotOffsets: [Int: CGSize] = [:]
    @State private var activePickerSlot: Int = 0
    @State private var isShowingPhotoPicker = false
    @State private var pickerItem: PhotosPickerItem?
    @State private var isExporting = false
    @State private var toastMessage: String?

    private let accentOrange = Color(red: 0.98, green: 0.54, blue: 0.20)

    private var isComplete: Bool {
        (0..<selectedTemplate.slotCount).allSatisfy { slotImages[$0] != nil }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Color(red: 0.04, green: 0.04, blue: 0.05).ignoresSafeArea()

                VStack(spacing: 14) {
                    // Live Interactive Preview Canvas (1:1 / 4:5 / 9:16)
                    GeometryReader { geo in
                        let maxH = geo.size.height
                        let maxW = geo.size.width
                        let aspect: CGFloat = aspectRatio.ratio
                        let canvasW = min(maxW, maxH * aspect)
                        let canvasH = canvasW / aspect

                        collageCanvas(width: canvasW, height: canvasH)
                            .frame(width: canvasW, height: canvasH)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .stroke(Color.white.opacity(0.14), lineWidth: 0.7)
                            )
                            .position(x: geo.size.width / 2, y: geo.size.height / 2)
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 4)

                    // Template Picker
                    VStack(spacing: 10) {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(CollageTemplate.allCases) { tpl in
                                    let isSelected = tpl == selectedTemplate
                                    Button {
                                        UISelectionFeedbackGenerator().selectionChanged()
                                        withAnimation(.easeInOut(duration: 0.16)) {
                                            selectedTemplate = tpl
                                            switch tpl {
                                            case .leftOneRightThree, .leftOneRightTwo:
                                                aspectRatio = .square
                                            case .threeRows, .twoRows:
                                                aspectRatio = .story9x16
                                            case .topOneBottomTwo:
                                                aspectRatio = .portrait4x5
                                            }
                                        }
                                    } label: {
                                        HStack(spacing: 6) {
                                            templateMiniIcon(tpl, selected: isSelected)
                                            Text(tpl.localizedTitle)
                                                .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                                        }
                                        .foregroundStyle(isSelected ? .black : .white.opacity(0.8))
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 7)
                                        .background(
                                            isSelected ? Color.white : Color.white.opacity(0.09),
                                            in: Capsule()
                                        )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.horizontal, 16)
                        }

                        // Aspect Ratio + Border Style Picker
                        HStack(spacing: 8) {
                            ForEach(CollageAspectRatio.allCases) { ratio in
                                let isSelected = ratio == aspectRatio
                                Button {
                                    UISelectionFeedbackGenerator().selectionChanged()
                                    withAnimation(.easeInOut(duration: 0.16)) {
                                        aspectRatio = ratio
                                    }
                                } label: {
                                    Text(ratio.rawValue)
                                        .font(.system(size: 11.5, weight: isSelected ? .bold : .medium, design: .monospaced))
                                        .foregroundStyle(isSelected ? .black : .white.opacity(0.75))
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 6)
                                        .background(
                                            isSelected ? Color.white : Color.white.opacity(0.08),
                                            in: Capsule()
                                        )
                                }
                                .buttonStyle(.plain)
                            }

                            Spacer(minLength: 4)

                            ForEach(CollageBorderStyle.allCases) { style in
                                let isSelected = style == borderStyle
                                Button {
                                    UISelectionFeedbackGenerator().selectionChanged()
                                    borderStyle = style
                                } label: {
                                    Text(style.localizedTitle)
                                        .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                                        .foregroundStyle(isSelected ? .black : .white.opacity(0.72))
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 6)
                                        .background(
                                            isSelected ? accentOrange : Color.white.opacity(0.08),
                                            in: Capsule()
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 16)

                        // Save CTA
                        Button {
                            exportCollage()
                        } label: {
                            HStack(spacing: 8) {
                                if isExporting {
                                    ProgressView()
                                        .tint(.black)
                                        .scaleEffect(0.85)
                                } else {
                                    Image(systemName: "square.and.arrow.down")
                                        .font(.system(size: 14, weight: .bold))
                                }
                                Text(L("儲存至相簿"))
                                    .font(.system(size: 15, weight: .bold))
                            }
                            .foregroundStyle(.black)
                            .frame(maxWidth: .infinity)
                            .frame(height: 48)
                            .background(
                                isComplete ? Color.white : Color.white.opacity(0.28),
                                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                            )
                        }
                        .disabled(!isComplete || isExporting)
                        .padding(.horizontal, 16)
                        .padding(.bottom, 8)
                    }
                }

                if let toast = toastMessage {
                    VStack {
                        Spacer()
                        HStack(spacing: 8) {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(Color(red: 0.30, green: 0.86, blue: 0.48))
                            Text(toast)
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(.white)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(.ultraThinMaterial, in: Capsule())
                        .padding(.bottom, 84)
                    }
                    .transition(.opacity)
                }
            }
            .navigationTitle(L("排版"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(L("關閉")) {
                        dismiss()
                    }
                    .foregroundStyle(.white.opacity(0.85))
                }
            }
            .photosPicker(
                isPresented: $isShowingPhotoPicker,
                selection: $pickerItem,
                matching: .images
            )
            .onChange(of: pickerItem) { _, newItem in
                guard let newItem else { return }
                let targetSlot = activePickerSlot
                Task {
                    if let data = try? await newItem.loadTransferable(type: Data.self),
                       let img = UIImage(data: data) {
                        await MainActor.run {
                            slotImages[targetSlot] = img
                            slotOffsets[targetSlot] = .zero
                        }
                    }
                    await MainActor.run {
                        pickerItem = nil
                    }
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    @ViewBuilder
    private func collageCanvas(width: CGFloat, height: CGFloat) -> some View {
        let inset = width * borderStyle.outerInsetFraction
        let innerW = max(1, width - inset * 2)
        let innerH = max(1, height - inset * 2)
        let frames = selectedTemplate.normalizedFrames(spacing: borderStyle.normalizedSpacing)

        ZStack(alignment: .topLeading) {
            borderStyle.swiftUIColor

            ForEach(0..<frames.count, id: \.self) { idx in
                let f = frames[idx]
                let slotW = f.width * innerW
                let slotH = f.height * innerH
                let slotX = inset + f.minX * innerW
                let slotY = inset + f.minY * innerH

                CollageSlotCell(
                    image: slotImages[idx],
                    offset: Binding(
                        get: { slotOffsets[idx] ?? .zero },
                        set: { slotOffsets[idx] = $0 }
                    ),
                    slotSize: CGSize(width: slotW, height: slotH),
                    onTapPick: {
                        activePickerSlot = idx
                        isShowingPhotoPicker = true
                    }
                )
                .frame(width: slotW, height: slotH)
                .offset(x: slotX, y: slotY)
            }
        }
    }

    private func templateMiniIcon(_ tpl: CollageTemplate, selected: Bool) -> some View {
        let stroke = selected ? Color.black.opacity(0.75) : Color.white.opacity(0.7)
        return ZStack {
            RoundedRectangle(cornerRadius: 2.5)
                .stroke(stroke, lineWidth: 1)
                .frame(width: 12, height: 18)
            switch tpl {
            case .threeRows:
                VStack(spacing: 4) {
                    Rectangle().fill(stroke).frame(width: 10, height: 0.8)
                    Rectangle().fill(stroke).frame(width: 10, height: 0.8)
                }
            case .twoRows:
                Rectangle().fill(stroke).frame(width: 10, height: 0.8)
            case .topOneBottomTwo:
                VStack(spacing: 0) {
                    Spacer()
                    Rectangle().fill(stroke).frame(width: 10, height: 0.8)
                    Rectangle().fill(stroke).frame(width: 0.8, height: 7)
                }
                .frame(height: 16)
            case .leftOneRightThree:
                HStack(spacing: 0) {
                    Spacer()
                    Rectangle().fill(stroke).frame(width: 0.8, height: 16)
                    VStack(spacing: 4) {
                        Rectangle().fill(stroke).frame(width: 5, height: 0.8)
                        Rectangle().fill(stroke).frame(width: 5, height: 0.8)
                    }
                }
                .frame(width: 10)
            case .leftOneRightTwo:
                HStack(spacing: 0) {
                    Spacer()
                    Rectangle().fill(stroke).frame(width: 0.8, height: 16)
                    Rectangle().fill(stroke).frame(width: 5, height: 0.8)
                }
                .frame(width: 10)
            }
        }
    }

    private func exportCollage() {
        guard isComplete, !isExporting else { return }
        isExporting = true
        let template = selectedTemplate
        let ratioChoice = aspectRatio
        let style = borderStyle
        let images = slotImages
        let offsets = slotOffsets

        Task {
            let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            guard status == .authorized || status == .limited else {
                isExporting = false
                return
            }

            let outSize = ratioChoice.exportSize
            let outW: CGFloat = outSize.width
            let outH: CGFloat = outSize.height
            let previewRefW: CGFloat = 340

            let jpegData: Data? = await Task.detached(priority: .userInitiated) {
                let format = UIGraphicsImageRendererFormat()
                format.scale = 1.0
                format.opaque = true
                let renderer = UIGraphicsImageRenderer(size: CGSize(width: outW, height: outH), format: format)
                let img = renderer.image { ctx in
                    style.backgroundColor.setFill()
                    ctx.fill(CGRect(x: 0, y: 0, width: outW, height: outH))

                    let inset = outW * style.outerInsetFraction
                    let innerW = outW - inset * 2
                    let innerH = outH - inset * 2
                    let frames = template.normalizedFrames(spacing: style.normalizedSpacing)

                    for (idx, f) in frames.enumerated() {
                        guard let photo = images[idx] else { continue }
                        let rect = CGRect(
                            x: inset + f.minX * innerW,
                            y: inset + f.minY * innerH,
                            width: f.width * innerW,
                            height: f.height * innerH
                        )
                        ctx.cgContext.saveGState()
                        ctx.cgContext.clip(to: rect)

                        let imgSize = photo.size
                        let scale = max(rect.width / max(1, imgSize.width), rect.height / max(1, imgSize.height))
                        let drawW = imgSize.width * scale
                        let drawH = imgSize.height * scale
                        let off = offsets[idx] ?? .zero
                        let ratio = outW / previewRefW
                        let maxShiftX = max(0, (drawW - rect.width) / 2)
                        let maxShiftY = max(0, (drawH - rect.height) / 2)
                        let shiftX = max(-maxShiftX, min(maxShiftX, off.width * ratio))
                        let shiftY = max(-maxShiftY, min(maxShiftY, off.height * ratio))

                        let drawRect = CGRect(
                            x: rect.midX - drawW / 2 + shiftX,
                            y: rect.midY - drawH / 2 + shiftY,
                            width: drawW,
                            height: drawH
                        )
                        photo.draw(in: drawRect)
                        ctx.cgContext.restoreGState()
                    }
                }
                return img.jpegData(compressionQuality: 0.94)
            }.value

            if let jpegData {
                var createdID: String?
                try? await PHPhotoLibrary.shared().performChanges {
                    let req = PHAssetCreationRequest.forAsset()
                    req.addResource(with: .photo, data: jpegData, options: nil)
                    createdID = req.placeholderForCreatedAsset?.localIdentifier
                }
                RecentExportsStore.shared.recordExport(
                    fromJPEGData: jpegData,
                    originalFileName: "RawDirect_Layout.jpg",
                    assetLocalIdentifier: createdID
                )
                PhotoLibraryManager.shared.reloadPhotos()
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                withAnimation {
                    toastMessage = L("已儲存 9:16 排版至相簿")
                }
                try? await Task.sleep(for: .seconds(2.2))
                withAnimation { toastMessage = nil }
            }
            isExporting = false
        }
    }
}

private struct CollageSlotCell: View {
    let image: UIImage?
    @Binding var offset: CGSize
    let slotSize: CGSize
    let onTapPick: () -> Void

    @State private var dragStart: CGSize = .zero

    var body: some View {
        ZStack {
            Color(white: 0.12)

            if let image {
                let scale = max(
                    slotSize.width / max(1, image.size.width),
                    slotSize.height / max(1, image.size.height)
                )
                let drawW = image.size.width * scale
                let drawH = image.size.height * scale
                let maxX = max(0, (drawW - slotSize.width) / 2)
                let maxY = max(0, (drawH - slotSize.height) / 2)

                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: slotSize.width, height: slotSize.height)
                    .offset(
                        x: max(-maxX, min(maxX, offset.width)),
                        y: max(-maxY, min(maxY, offset.height))
                    )
                    .gesture(
                        DragGesture()
                            .onChanged { val in
                                offset = CGSize(
                                    width: max(-maxX, min(maxX, dragStart.width + val.translation.width)),
                                    height: max(-maxY, min(maxY, dragStart.height + val.translation.height))
                                )
                            }
                            .onEnded { _ in
                                dragStart = offset
                            }
                    )
                    .onTapGesture {
                        onTapPick()
                    }
            } else {
                Button(action: onTapPick) {
                    VStack(spacing: 6) {
                        Image(systemName: "plus.circle.fill")
                            .font(.system(size: 24))
                            .foregroundStyle(.white.opacity(0.45))
                        Text(L("選擇照片"))
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.white.opacity(0.45))
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .buttonStyle(.plain)
            }
        }
        .clipped()
        .contentShape(Rectangle())
    }
}
