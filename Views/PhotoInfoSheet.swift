import SwiftUI

struct PhotoInfoSheet: View {
    let item: RAWPhotoItem
    let metadata: PhotoMetadata
    let decodeMode: DecodeSourceMode
    let histogram: RGBHistogramData

    @Environment(\.dismiss) private var dismiss

    private let accentGold = Color(red: 0.96, green: 0.68, blue: 0.22)
    private let bgColor = Color(red: 0.06, green: 0.06, blue: 0.07)
    private let cardBg = Color(red: 0.12, green: 0.12, blue: 0.14)

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    // 1. Live RGB Histogram Card
                    histogramSection

                    // 2. 4 Exposure Pillar Cards
                    exposurePillarsSection

                    // 3. Camera, Lens & File Details
                    detailsSection
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 24)
            }
            .background(bgColor.ignoresSafeArea())
            .navigationTitle("相片資訊")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") {
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .foregroundStyle(accentGold)
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    // MARK: - Live RGB Histogram

    private var histogramSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("即時 RGB 直方圖")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.75))
                Spacer()
                Text(decodeMode.badgeText)
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundStyle(decodeMode == .embeddedPreview ? Color.cyan : accentGold)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(
                        (decodeMode == .embeddedPreview ? Color.cyan : accentGold).opacity(0.16),
                        in: Capsule()
                    )
            }

            RGBHistogramView(data: histogram)
                .frame(height: 96)
        }
        .padding(14)
        .background(cardBg, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    // MARK: - 4 Exposure Pillars (Focal Length / Aperture / Shutter / ISO)

    private var exposurePillarsSection: some View {
        HStack(spacing: 8) {
            exposureCard(label: "焦段", value: metadata.formattedFocalLength)
            exposureCard(label: "光圈", value: metadata.formattedAperture)
            exposureCard(label: "快門", value: metadata.formattedShutter)
            exposureCard(label: "ISO", value: metadata.formattedISO)
        }
    }

    private func exposureCard(label: String, value: String) -> some View {
        VStack(spacing: 5) {
            Text(L(label))
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.white.opacity(0.5))
            Text(value)
                .font(.system(size: 14, weight: .bold, design: .monospaced))
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .background(cardBg, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    // MARK: - Detailed EXIF & File Info

    private var detailsSection: some View {
        VStack(spacing: 0) {
            infoRow(icon: "camera.fill", title: "相機機身", value: metadata.formattedCamera)
            divider
            infoRow(icon: "camera.aperture", title: "鏡頭型號", value: metadata.lensModel ?? "—")
            divider
            infoRow(icon: "aspectratio", title: "原始解析度", value: metadata.formattedResolution)
            if let ev = metadata.formattedExposureBias {
                divider
                infoRow(icon: "plusminus", title: "曝光補償", value: ev)
            }
            divider
            infoRow(icon: "doc.text", title: "檔案名稱", value: item.fileName)
            divider
            infoRow(icon: "internaldrive", title: "檔案大小", value: item.formattedFileSize)
            if let captureDate = metadata.captureDate {
                divider
                infoRow(icon: "calendar", title: "拍攝時間", value: captureDate)
            }
            if let profile = metadata.colorProfile {
                divider
                infoRow(icon: "paintpalette", title: "色彩描述檔", value: profile)
            }
        }
        .background(cardBg, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var divider: some View {
        Rectangle()
            .fill(.white.opacity(0.06))
            .frame(height: 0.5)
            .padding(.leading, 44)
    }

    private func infoRow(icon: String, title: String, value: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 13))
                .foregroundStyle(accentGold)
                .frame(width: 20)

            Text(L(title))
                .font(.system(size: 13))
                .foregroundStyle(.white.opacity(0.6))

            Spacer(minLength: 10)

            Text(value)
                .font(.system(size: 13, weight: .medium, design: .monospaced))
                .foregroundStyle(.white)
                .multilineTextAlignment(.trailing)
                .lineLimit(2)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }
}

// MARK: - Layered RGB Histogram View

struct RGBHistogramView: View {
    let data: RGBHistogramData

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height

            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.black.opacity(0.65))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .stroke(Color.white.opacity(0.08), lineWidth: 0.5)
                    )

                // Vertical zone grid lines (Blacks / Shadows / Midtones / Highlights / Whites)
                Path { path in
                    for i in 1..<4 {
                        let gx = w * CGFloat(i) / 4.0
                        path.move(to: CGPoint(x: gx, y: 0))
                        path.addLine(to: CGPoint(x: gx, y: h))
                    }
                }
                .stroke(Color.white.opacity(0.08), style: StrokeStyle(lineWidth: 0.5, dash: [2, 2]))

                if !data.red.isEmpty {
                    channelFillPath(values: data.red, width: w, height: h)
                        .fill(Color(red: 1.0, green: 0.25, blue: 0.25).opacity(0.42))
                        .blendMode(.plusLighter)

                    channelFillPath(values: data.green, width: w, height: h)
                        .fill(Color(red: 0.25, green: 0.95, blue: 0.35).opacity(0.42))
                        .blendMode(.plusLighter)

                    channelFillPath(values: data.blue, width: w, height: h)
                        .fill(Color(red: 0.25, green: 0.55, blue: 1.0).opacity(0.48))
                        .blendMode(.plusLighter)

                    channelStrokePath(values: data.luma, width: w, height: h)
                        .stroke(Color.white.opacity(0.55), lineWidth: 1)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
    }

    private func channelFillPath(values: [Float], width: CGFloat, height: CGFloat) -> Path {
        Path { path in
            guard values.count > 1 else { return }
            path.move(to: CGPoint(x: 0, y: height))
            for (i, v) in values.enumerated() {
                let x = width * CGFloat(i) / CGFloat(values.count - 1)
                let y = height * (1.0 - CGFloat(min(1.0, max(0.0, v))) * 0.92)
                path.addLine(to: CGPoint(x: x, y: y))
            }
            path.addLine(to: CGPoint(x: width, y: height))
            path.closeSubpath()
        }
    }

    private func channelStrokePath(values: [Float], width: CGFloat, height: CGFloat) -> Path {
        Path { path in
            guard values.count > 1 else { return }
            for (i, v) in values.enumerated() {
                let x = width * CGFloat(i) / CGFloat(values.count - 1)
                let y = height * (1.0 - CGFloat(min(1.0, max(0.0, v))) * 0.92)
                if i == 0 {
                    path.move(to: CGPoint(x: x, y: y))
                } else {
                    path.addLine(to: CGPoint(x: x, y: y))
                }
            }
        }
    }
}
