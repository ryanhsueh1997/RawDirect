import StoreKit
import SwiftUI

struct PaywallView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var store = StoreManager.shared
    @State private var selectedPlan: PlanOption = .lifetime

    private enum PlanOption {
        case lifetime
        case annual
        case monthly
    }

    private let accentOrange = Color(red: 0.98, green: 0.54, blue: 0.20)
    private let bgTop = Color(red: 0.08, green: 0.08, blue: 0.095)
    private let bgBottom = Color(red: 0.03, green: 0.03, blue: 0.04)

    private var lifetimePriceText: String {
        store.lifetimeProduct?.displayPrice ?? L("NT$1,490")
    }

    private var annualPriceText: String {
        store.annualProduct?.displayPrice ?? L("NT$590")
    }

    private var monthlyPriceText: String {
        store.monthlyProduct?.displayPrice ?? L("NT$90")
    }

    private var selectedProduct: Product? {
        switch selectedPlan {
        case .lifetime: return store.lifetimeProduct
        case .annual: return store.annualProduct
        case .monthly: return store.monthlyProduct
        }
    }

    private var ctaTitle: String {
        if store.isPro {
            return L("已解鎖 RawDirect Pro")
        }
        switch selectedPlan {
        case .annual:
            return L("開始 7 天免費試用")
        case .monthly:
            return LF("月付訂閱・%@", monthlyPriceText)
        case .lifetime:
            return LF("一次買斷・%@", lifetimePriceText)
        }
    }

    var body: some View {
        ZStack {
            LinearGradient(colors: [bgTop, bgBottom], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()

            VStack(spacing: 0) {
                // Top Close Bar
                HStack {
                    Spacer()
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(.white.opacity(0.65))
                            .frame(width: 30, height: 30)
                            .background(.white.opacity(0.1), in: Circle())
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 14)

                ScrollView(showsIndicators: false) {
                    VStack(spacing: 22) {
                        // Brand Emblem & Headline
                        VStack(spacing: 12) {
                            Image("BrandLogo")
                                .resizable()
                                .scaledToFit()
                                .frame(width: 64, height: 64)
                                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                                        .stroke(Color.white.opacity(0.16), lineWidth: 0.7)
                                )
                                .shadow(color: accentOrange.opacity(0.22), radius: 18, y: 6)

                            HStack(spacing: 6) {
                                Text("RawDirect")
                                    .font(.system(size: 26, weight: .bold))
                                    .tracking(-0.4)
                                    .foregroundStyle(.white)
                                Text("PRO")
                                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                                    .foregroundStyle(.black)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3)
                                    .background(accentOrange, in: Capsule())
                            }

                            // Quota Status Pill
                            if store.isPro {
                                statusBadge(text: L("已擁有完整 Pro 權限"), isAccent: true)
                            } else if store.remainingFreeExports > 0 {
                                statusBadge(
                                    text: LF("剩餘 %d 次免費原畫質匯出", store.remainingFreeExports),
                                    isAccent: false
                                )
                            } else {
                                statusBadge(
                                    text: L("15 次免費匯出已用完，升級解鎖無限匯出"),
                                    isAccent: true
                                )
                            }
                        }
                        .padding(.top, 4)

                        // Plain-Language Value Pillars (Zero Jargon!)
                        VStack(alignment: .leading, spacing: 14) {
                            featureRow(
                                icon: "arrow.up.forward.square",
                                title: L("無限張數原畫質匯出"),
                                subtitle: L("免費體驗 15 張，升級後旅遊一次出片幾十張也沒有限制")
                            )
                            featureRow(
                                icon: "square.stack.3d.up",
                                title: L("多圖層遮色片無限出片"),
                                subtitle: L("最多 8 層 AI 主體、漸層、筆刷與每層獨立 8 色單色微調")
                            )
                            featureRow(
                                icon: "sparkles",
                                title: L("純淨無落款 EXIF 相框與進階調色"),
                                subtitle: L("解鎖三款 EXIF 相框去落款、色調曲線、三區色輪與參考線幾何校正")
                            )
                            featureRow(
                                icon: "checkmark.shield",
                                title: L("免註冊帳號・永久綁定 Apple ID"),
                                subtitle: L("純淨無廣告、不綁雲端，換新 iPhone 也能一鍵回復購買")
                            )
                        }
                        .padding(18)
                        .background(
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .fill(Color.white.opacity(0.05))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                                        .stroke(Color.white.opacity(0.08), lineWidth: 0.6)
                                )
                        )

                        // Plan Selection Cards
                        VStack(spacing: 10) {
                            planCard(
                                option: .lifetime,
                                title: L("一次買斷"),
                                subtitle: L("終身解鎖所有功能，告別訂閱月費"),
                                price: lifetimePriceText,
                                periodSuffix: nil,
                                badge: L("最推薦")
                            )

                            planCard(
                                option: .annual,
                                title: L("年度方案"),
                                subtitle: L("前 7 天免費試用，隨時可於系統設定取消"),
                                price: annualPriceText,
                                periodSuffix: L("/ 年"),
                                badge: L("7 天免費試用")
                            )

                            planCard(
                                option: .monthly,
                                title: L("月付方案"),
                                subtitle: L("低門檻彈性訂閱，隨時可於系統設定取消"),
                                price: monthlyPriceText,
                                periodSuffix: L("/ 月"),
                                badge: L("彈性月付")
                            )
                        }

                        // Primary CTA Button
                        Button {
                            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                            Task {
                                if let product = selectedProduct {
                                    let ok = await store.purchase(product)
                                    if ok {
                                        UINotificationFeedbackGenerator().notificationOccurred(.success)
                                        dismiss()
                                    }
                                } else {
                                    await store.loadProducts()
                                    if let product = selectedProduct {
                                        let ok = await store.purchase(product)
                                        if ok {
                                            UINotificationFeedbackGenerator().notificationOccurred(.success)
                                            dismiss()
                                        }
                                    } else {
                                        store.statusMessage = L("商品尚未於 App Store Connect 上架，上架設定完成後即可直接付款解鎖。")
                                    }
                                }
                            }
                        } label: {
                            HStack(spacing: 8) {
                                if store.isPurchasing {
                                    ProgressView()
                                        .tint(.black)
                                        .scaleEffect(0.85)
                                }
                                Text(ctaTitle)
                                    .font(.system(size: 16, weight: .bold))
                            }
                            .foregroundStyle(.black)
                            .frame(maxWidth: .infinity)
                            .frame(height: 52)
                            .background(Color.white, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                        }
                        .disabled(store.isPurchasing || store.isPro)
                        .opacity(store.isPro ? 0.6 : 1.0)

                        if let msg = store.statusMessage {
                            Text(msg)
                                .font(.system(size: 12))
                                .foregroundStyle(accentOrange)
                                .multilineTextAlignment(.center)
                        }

                        // Auto-Renewal Subscription Disclosure (App Store Review Guideline 3.1.2)
                        Text(L("年度方案 7 天免費試用結束後將透過 Apple ID 自動續訂，若需取消請於到期前至少 24 小時至系統「設定 > Apple ID > 訂閱項目」關閉自動續訂。"))
                            .font(.system(size: 11))
                            .foregroundStyle(.white.opacity(0.4))
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 6)

                        // Restore & Legal Footer (Required by App Store Review)
                        HStack(spacing: 16) {
                            Button(L("恢復購買")) {
                                Task {
                                    let restored = await store.restorePurchases()
                                    if restored {
                                        UINotificationFeedbackGenerator().notificationOccurred(.success)
                                        dismiss()
                                    }
                                }
                            }
                            .disabled(store.isPurchasing)

                            Text("·")
                                .foregroundStyle(.white.opacity(0.25))

                            Link(L("使用條款"), destination: URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!)

                            Text("·")
                                .foregroundStyle(.white.opacity(0.25))

                            Link(L("隱私權政策"), destination: URL(string: "https://unrivaled-jelly-1cbda9.netlify.app/")!)
                        }
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white.opacity(0.5))
                        .padding(.bottom, 16)
                    }
                    .padding(.horizontal, 20)
                }
            }
        }
        .preferredColorScheme(.dark)
        .task {
            if store.monthlyProduct == nil || store.annualProduct == nil || store.lifetimeProduct == nil {
                await store.loadProducts()
            }
        }
    }

    private func statusBadge(text: String, isAccent: Bool) -> some View {
        Text(text)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(isAccent ? accentOrange : .white.opacity(0.75))
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(
                (isAccent ? accentOrange.opacity(0.14) : Color.white.opacity(0.08)),
                in: Capsule()
            )
            .overlay(
                Capsule()
                    .stroke(isAccent ? accentOrange.opacity(0.35) : Color.white.opacity(0.1), lineWidth: 0.5)
            )
    }

    private func featureRow(icon: String, title: String, subtitle: String) -> some View {
        HStack(alignment: .top, spacing: 13) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(accentOrange)
                .frame(width: 24, height: 24)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                Text(subtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.5))
            }
        }
    }

    private func planCard(
        option: PlanOption,
        title: String,
        subtitle: String,
        price: String,
        periodSuffix: String?,
        badge: String
    ) -> some View {
        let isSelected = selectedPlan == option
        return Button {
            UISelectionFeedbackGenerator().selectionChanged()
            withAnimation(.easeInOut(duration: 0.16)) {
                selectedPlan = option
            }
        } label: {
            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .stroke(isSelected ? accentOrange : Color.white.opacity(0.3), lineWidth: 1.8)
                        .frame(width: 20, height: 20)
                    if isSelected {
                        Circle()
                            .fill(accentOrange)
                            .frame(width: 10, height: 10)
                    }
                }

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(title)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.white)

                        Text(badge)
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(option == .lifetime ? .black : accentOrange)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(
                                option == .lifetime ? accentOrange : accentOrange.opacity(0.16),
                                in: Capsule()
                            )
                    }

                    Text(subtitle)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.white.opacity(0.5))
                }

                Spacer(minLength: 6)

                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text(price)
                        .font(.system(size: 17, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                    if let periodSuffix {
                        Text(periodSuffix)
                            .font(.system(size: 11))
                            .foregroundStyle(.white.opacity(0.5))
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(isSelected ? Color.white.opacity(0.09) : Color.white.opacity(0.04))
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .stroke(
                                isSelected ? accentOrange.opacity(0.75) : Color.white.opacity(0.1),
                                lineWidth: isSelected ? 1.4 : 0.6
                            )
                    )
            )
        }
        .buttonStyle(.plain)
    }
}
