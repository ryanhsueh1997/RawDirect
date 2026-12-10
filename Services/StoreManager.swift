import Foundation
import Security
import StoreKit

@MainActor
final class StoreManager: ObservableObject {
    static let shared = StoreManager()

    enum ProductID {
        static let monthly = "com.rawdirect.app.pro.monthly"
        static let annual = "com.rawdirect.app.pro.annual"
        static let lifetime = "com.rawdirect.app.pro.lifetime"
        static let all: [String] = [monthly, annual, lifetime]
    }

    static let freeExportLimit: Int = 15

    @Published private(set) var isPro: Bool = false
    @Published private(set) var monthlyProduct: Product?
    @Published private(set) var annualProduct: Product?
    @Published private(set) var lifetimeProduct: Product?
    @Published private(set) var isLoadingProducts: Bool = false
    @Published private(set) var isPurchasing: Bool = false
    @Published private(set) var freeExportsUsed: Int = 0
    @Published var statusMessage: String?

    private var transactionListener: Task<Void, Never>?
    private static let keychainService = "com.rawdirect.app.quota"
    private static let keychainAccount = "freeExportsUsed"
    private static let defaultsExportKey = "RawDirect.FreeExportsUsed"

    private init() {
        freeExportsUsed = Self.readPersistedExportCount()
        startTransactionListener()
        Task {
            await loadProducts()
            await refreshEntitlements()
        }
    }

    deinit {
        transactionListener?.cancel()
    }

    // MARK: - Quota Helpers

    var remainingFreeExports: Int {
        max(0, Self.freeExportLimit - freeExportsUsed)
    }

    var canExport: Bool {
        isPro || remainingFreeExports > 0
    }

    func recordSuccessfulExport() {
        guard !isPro else { return }
        let updated = min(Self.freeExportLimit + 1, freeExportsUsed + 1)
        freeExportsUsed = updated
        Self.writePersistedExportCount(updated)
    }

    // MARK: - StoreKit 2 Products & Entitlements

    func loadProducts() async {
        guard !isLoadingProducts else { return }
        isLoadingProducts = true
        defer { isLoadingProducts = false }

        do {
            let fetched = try await Product.products(for: ProductID.all)
            for product in fetched {
                switch product.id {
                case ProductID.monthly:
                    monthlyProduct = product
                case ProductID.annual:
                    annualProduct = product
                case ProductID.lifetime:
                    lifetimeProduct = product
                default:
                    break
                }
            }
        } catch {
            // Products may not exist in App Store Connect yet during local pre-release builds.
        }
    }

    func refreshEntitlements() async {
        var unlocked = false
        for await result in Transaction.currentEntitlements {
            if case .verified(let transaction) = result,
               ProductID.all.contains(transaction.productID),
               transaction.revocationDate == nil {
                if let exp = transaction.expirationDate, exp < Date() {
                    continue
                }
                unlocked = true
                break
            }
        }
        isPro = unlocked
    }

    func purchase(_ product: Product) async -> Bool {
        isPurchasing = true
        statusMessage = nil
        defer { isPurchasing = false }

        do {
            let result = try await product.purchase()
            switch result {
            case .success(let verification):
                switch verification {
                case .verified(let transaction):
                    await transaction.finish()
                    await refreshEntitlements()
                    return true
                case .unverified:
                    statusMessage = L("購買驗證失敗，請稍後再試。")
                    return false
                }
            case .userCancelled:
                return false
            case .pending:
                statusMessage = L("購買等待核准中，核准後將自動解鎖 Pro。")
                return false
            @unknown default:
                return false
            }
        } catch {
            statusMessage = LF("購買失敗：%@", error.localizedDescription)
            return false
        }
    }

    func restorePurchases() async -> Bool {
        isPurchasing = true
        statusMessage = nil
        defer { isPurchasing = false }

        do {
            try await AppStore.sync()
            await refreshEntitlements()
            if isPro {
                statusMessage = L("已成功恢復 RawDirect Pro 購買紀錄！")
                return true
            } else {
                statusMessage = L("未找到此 Apple ID 的 Pro 購買紀錄。")
                return false
            }
        } catch {
            statusMessage = LF("恢復購買失敗：%@", error.localizedDescription)
            return false
        }
    }

    private func startTransactionListener() {
        transactionListener = Task.detached(priority: .background) { [weak self] in
            for await result in Transaction.updates {
                if case .verified(let transaction) = result {
                    await transaction.finish()
                    await self?.refreshEntitlements()
                }
            }
        }
    }

    // MARK: - Keychain-Backed Export Counter (Persists Across Reinstall)

    private static func readPersistedExportCount() -> Int {
        let defaultsCount = UserDefaults.standard.integer(forKey: defaultsExportKey)
        let keychainCount = readKeychainInt() ?? 0
        let resolved = max(defaultsCount, keychainCount)
        if resolved > keychainCount {
            writeKeychainInt(resolved)
        }
        return resolved
    }

    private static func writePersistedExportCount(_ value: Int) {
        UserDefaults.standard.set(value, forKey: defaultsExportKey)
        writeKeychainInt(value)
    }

    private static func readKeychainInt() -> Int? {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: keychainService,
            kSecAttrAccount: keychainAccount,
            kSecReturnData: true,
            kSecMatchLimit: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess,
              let data = result as? Data,
              let str = String(data: data, encoding: .utf8),
              let intVal = Int(str) else {
            return nil
        }
        return intVal
    }

    private static func writeKeychainInt(_ value: Int) {
        guard let data = String(value).data(using: .utf8) else { return }
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: keychainService,
            kSecAttrAccount: keychainAccount
        ]
        let attributes: [CFString: Any] = [
            kSecValueData: data,
            kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]

        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var insertQuery = query
            insertQuery[kSecValueData] = data
            insertQuery[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            SecItemAdd(insertQuery as CFDictionary, nil)
        }
    }
}
