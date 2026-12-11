import SwiftUI

struct PresetSheetView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var store = PresetStore.shared
    let currentParameters: EditParameters
    let onApply: (SavedPreset) -> Void

    @State private var isShowingSaveAlert = false
    @State private var newPresetName = ""

    private let accentOrange = Color(red: 0.98, green: 0.54, blue: 0.20)

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button {
                        newPresetName = ""
                        isShowingSaveAlert = true
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "plus.circle.fill")
                                .font(.system(size: 18))
                                .foregroundStyle(accentOrange)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(L("儲存目前調色為預設"))
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(.white)
                                Text(L("不含裁切與旋轉，套用至其他照片不影響構圖"))
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.white.opacity(0.45))
                            }
                        }
                        .padding(.vertical, 4)
                    }
                    .disabled(!currentParameters.isColorOrToneModified)
                    .opacity(currentParameters.isColorOrToneModified ? 1.0 : 0.45)
                }

                if !store.userPresets.isEmpty {
                    Section(L("我的預設")) {
                        ForEach(store.userPresets) { preset in
                            presetRow(preset)
                        }
                        .onDelete { offsets in
                            for idx in offsets {
                                store.deletePreset(store.userPresets[idx])
                            }
                        }
                    }
                }

                Section {
                    ForEach(store.smartAIPresets) { preset in
                        presetRow(preset)
                    }
                } header: {
                    HStack(spacing: 5) {
                        Image(systemName: "sparkles")
                            .foregroundStyle(accentOrange)
                        Text(L("AI 智慧分層濾鏡"))
                    }
                } footer: {
                    Text(L("一鍵自動偵測主體並建立「背景＋主體」雙層遮色片，套用後仍可在遮色片中微調。"))
                }

                Section(L("內建風格")) {
                    ForEach(store.builtInPresets) { preset in
                        presetRow(preset)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(Color(red: 0.06, green: 0.06, blue: 0.07))
            .navigationTitle(L("預設與風格"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(L("完成")) {
                        dismiss()
                    }
                    .foregroundStyle(.white)
                }
            }
            .alert(L("儲存為新預設"), isPresented: $isShowingSaveAlert) {
                TextField(L("例如：京都午後、人像清透"), text: $newPresetName)
                Button(L("儲存")) {
                    let trimmed = newPresetName.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else { return }
                    store.savePreset(name: trimmed, from: currentParameters)
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                }
                Button(L("取消"), role: .cancel) {}
            } message: {
                Text(L("輸入這組調色預設的名稱"))
            }
        }
        .preferredColorScheme(.dark)
    }

    private func presetRow(_ preset: SavedPreset) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            onApply(preset)
            dismiss()
        } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(preset.name)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.white)
                        if preset.isSmartAI {
                            Text("AI")
                                .font(.system(size: 10, weight: .bold, design: .monospaced))
                                .foregroundStyle(.black)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1.5)
                                .background(accentOrange, in: Capsule())
                        }
                    }
                    if let subtitle = preset.subtitle {
                        Text(subtitle)
                            .font(.system(size: 11.5))
                            .foregroundStyle(.white.opacity(0.5))
                            .lineLimit(2)
                    }
                }
                Spacer()
                Image(systemName: preset.isSmartAI ? "sparkles" : "wand.and.stars")
                    .font(.system(size: 13))
                    .foregroundStyle(preset.isSmartAI ? accentOrange : .white.opacity(0.4))
            }
            .padding(.vertical, 2)
        }
    }
}
