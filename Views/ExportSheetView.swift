import SwiftUI
import UIKit

struct ExportSheetView: View {
    let previewImage: UIImage
    let metadata: PhotoMetadata
    let isExporting: Bool
    let isPro: Bool
    @Binding var frameOptions: ExportFrameOptions
    let onUpgradeTap: () -> Void
    let onExport: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var framedPreview: UIImage?

    private let accentAmber = Color(red: 0.95, green: 0.72, blue: 0.30)
    private let ivoryWhite = Color(red: 0.96, green: 0.95, blue: 0.93)

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                // Live WYSIWYG Frame Preview Stage
                ZStack {
                    Color(red: 0.07, green: 0.07, blue: 0.08)
                        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))

                    Image(uiImage: framedPreview ?? previewImage)
                        .resizable()
                        .scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .shadow(color: .black.opacity(0.45), radius: 12, y: 6)
                        .padding(14)
                        .animation(.easeOut(duration: 0.16), value: frameOptions)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 310)
                .padding(.horizontal, 18)

                // 4 Frame Style Selector Pills
                VStack(alignment: .leading, spacing: 10) {
                    Text(L("EXIF 攝影相框"))
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.65))
                        .padding(.horizontal, 20)

                    HStack(spacing: 8) {
                        ForEach(ExportFrameStyle.allCases) { style in
                            let isSelected = frameOptions.style == style
                            Button {
                                UISelectionFeedbackGenerator().selectionChanged()
                                frameOptions.style = style
                            } label: {
                                VStack(spacing: 6) {
                                    Image(systemName: style.symbol)
                                        .font(.system(size: 16, weight: isSelected ? .semibold : .regular))
                                    Text(style.localizedTitle)
                                        .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                                        .lineLimit(1)
                                }
                                .foregroundStyle(isSelected ? .black : .white.opacity(0.8))
                                .frame(maxWidth: .infinity)
                                .frame(height: 60)
                                .background(
                                    isSelected ? ivoryWhite : Color.white.opacity(0.08),
                                    in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 18)
                }

                // Frame Detail Toggles & Free-Tier Frame Mark Upgrade Row (only shown when a frame is active)
                if frameOptions.style != .none {
                    HStack(spacing: 8) {
                        togglePill(
                            title: L("顯示鏡頭"),
                            icon: "camera.aperture",
                            isOn: $frameOptions.showLens
                        )
                        togglePill(
                            title: L("顯示日期"),
                            icon: "calendar",
                            isOn: $frameOptions.showDate
                        )

                        Spacer(minLength: 4)

                        if !isPro {
                            Button {
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                onUpgradeTap()
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "sparkles")
                                        .font(.system(size: 11, weight: .semibold))
                                    Text(L("去除浮水印"))
                                        .font(.system(size: 11.5, weight: .semibold))
                                }
                                .foregroundStyle(accentAmber)
                                .padding(.horizontal, 11)
                                .padding(.vertical, 7)
                                .background(accentAmber.opacity(0.15), in: Capsule())
                                .overlay(
                                    Capsule().stroke(accentAmber.opacity(0.45), lineWidth: 0.7)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 18)
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }

                Spacer(minLength: 4)

                // Primary Export CTA
                Button {
                    onExport()
                } label: {
                    HStack(spacing: 8) {
                        if isExporting {
                            ProgressView()
                                .tint(.black)
                                .controlSize(.small)
                            Text(L("正在合成全解析度成品…"))
                                .font(.system(size: 15, weight: .semibold))
                        } else {
                            Image(systemName: "square.and.arrow.down")
                                .font(.system(size: 15, weight: .semibold))
                            Text(L("儲存至相簿"))
                                .font(.system(size: 15.5, weight: .semibold))
                        }
                    }
                    .foregroundStyle(.black)
                    .frame(maxWidth: .infinity)
                    .frame(height: 50)
                    .background(ivoryWhite, in: Capsule())
                }
                .disabled(isExporting)
                .padding(.horizontal, 18)
                .padding(.bottom, 12)
            }
            .padding(.top, 8)
            .background(Color(red: 0.04, green: 0.04, blue: 0.05).ignoresSafeArea())
            .navigationTitle(L("匯出成品"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("取消")) {
                        dismiss()
                    }
                    .foregroundStyle(.white.opacity(0.8))
                    .disabled(isExporting)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Text("JPEG")
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .foregroundStyle(accentAmber)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(accentAmber.opacity(0.14), in: Capsule())
                }
            }
        }
        .preferredColorScheme(.dark)
        .task(id: "\(frameOptions)-\(isPro)") {
            await refreshPreview()
        }
    }

    private func togglePill(title: String, icon: String, isOn: Binding<Bool>) -> some View {
        Button {
            UISelectionFeedbackGenerator().selectionChanged()
            isOn.wrappedValue.toggle()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                Text(title)
                    .font(.system(size: 12, weight: .medium))
            }
            .foregroundStyle(isOn.wrappedValue ? .black : .white.opacity(0.75))
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(
                isOn.wrappedValue ? accentAmber : Color.white.opacity(0.08),
                in: Capsule()
            )
        }
        .buttonStyle(.plain)
    }

    private func refreshPreview() async {
        let base = previewImage
        let meta = metadata
        var opts = frameOptions
        opts.includeWatermark = !isPro && opts.style != .none
        if opts.style == .none {
            framedPreview = base
            return
        }
        let rendered = await Task.detached(priority: .userInitiated) {
            EXIFFrameRenderer.render(image: base, metadata: meta, options: opts)
        }.value
        framedPreview = rendered
    }
}
