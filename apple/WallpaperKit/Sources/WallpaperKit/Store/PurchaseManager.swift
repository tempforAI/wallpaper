import Combine
import Foundation
import StoreKit

public enum PurchaseOutcome: Equatable, Sendable {
    case purchased
    case cancelled
    /// Waiting for approval (Ask to Buy, SCA). Delivered later via `Transaction.updates`.
    case pending
}

public enum PurchaseError: Error, LocalizedError {
    case notSignedIn
    case productUnavailable
    case notForSale
    case unverified

    public var errorDescription: String? {
        switch self {
        case .notSignedIn: return String(localized: "请先登录再购买")
        case .productUnavailable: return String(localized: "暂时无法获取商品信息，请稍后再试")
        case .notForSale: return String(localized: "该壁纸暂不支持购买")
        case .unverified: return String(localized: "交易校验失败，请联系客服")
        }
    }
}

/// StoreKit 2 purchases, verified by the backend.
///
/// Flow: buy with `appAccountToken = user.id` → send `jwsRepresentation` to
/// `POST /v1/purchases/apple` → `finish()` the transaction only after the
/// backend accepted it. Unfinished transactions are retried on launch and
/// from `Transaction.updates`. In demo mode (or when the server enables
/// mock purchases and StoreKit has no product) purchases go to the mock endpoint.
@MainActor
public final class PurchaseManager: ObservableObject {
    @Published public private(set) var catalog: StoreProducts?
    @Published public private(set) var storeKitProducts: [String: Product] = [:]
    @Published public private(set) var isLoading = false
    @Published public private(set) var isPurchasing = false
    @Published public var errorMessage: String?

    private var service: any WallpaperService
    private weak var session: SessionStore?
    private var updatesTask: Task<Void, Never>?
    private let defaults: UserDefaults
    private static let pendingKey = "wallpaper.pending_tier_purchases"

    public init(service: any WallpaperService, session: SessionStore, defaults: UserDefaults = .standard) {
        self.service = service
        self.session = session
        self.defaults = defaults
    }

    public func attach(service: any WallpaperService) {
        self.service = service
        catalog = nil
        storeKitProducts = [:]
    }

    /// Starts listening to `Transaction.updates` and processes unfinished transactions.
    public func start() {
        guard updatesTask == nil else { return }
        updatesTask = Task { [weak self] in
            for await result in Transaction.updates {
                guard let self else { return }
                await self.handle(result)
            }
        }
        Task { [weak self] in
            await self?.processUnfinished()
        }
    }

    public func loadProducts() async {
        isLoading = true
        defer { isLoading = false }
        do {
            let catalog = try await service.storeProducts()
            self.catalog = catalog
            guard !service.isMock else { return }
            let ids = catalog.allAppleProductIds
            guard !ids.isEmpty else { return }
            let products = try await Product.products(for: ids)
            var byID: [String: Product] = [:]
            for product in products { byID[product.id] = product }
            storeKitProducts = byID
        } catch {
            if !ErrorText.isCancellation(error) {
                errorMessage = ErrorText.message(for: error)
            }
        }
    }

    // MARK: - Display

    public func displayPrice(appleProductId: String?, amountCents: Int, currency: String) -> String {
        if let appleProductId, let product = storeKitProducts[appleProductId] {
            return product.displayPrice
        }
        return Formatters.price(cents: amountCents, currency: currency)
    }

    public func displayPrice(for membership: MembershipProduct) -> String {
        displayPrice(appleProductId: membership.appleProductId, amountCents: membership.amountCents, currency: membership.currency)
    }

    public func displayPrice(for wallpaper: Wallpaper) -> String? {
        guard let price = wallpaper.price else { return nil }
        return displayPrice(appleProductId: price.appleProductId, amountCents: price.amountCents, currency: price.currency)
    }

    // MARK: - Purchasing

    public func purchase(membership: MembershipProduct) async throws -> PurchaseOutcome {
        try await purchase(appleProductId: membership.appleProductId, wallpaperId: nil)
    }

    public func purchase(wallpaper: Wallpaper) async throws -> PurchaseOutcome {
        guard wallpaper.access == .paid, let price = wallpaper.price else { throw PurchaseError.notForSale }
        let resolvedId = price.appleProductId
            ?? catalog?.tiers.first(where: { $0.id == price.tier })?.appleProductId
        guard let productId = resolvedId else { throw PurchaseError.notForSale }
        return try await purchase(appleProductId: productId, wallpaperId: wallpaper.id)
    }

    /// `AppStore.sync()` then re-submits current entitlements to the backend.
    public func restore() async throws {
        guard session?.isLoggedIn == true else { throw PurchaseError.notSignedIn }
        if service.isMock {
            await session?.refresh()
            return
        }
        try await AppStore.sync()
        for await result in Transaction.currentEntitlements {
            guard case .verified(let transaction) = result, transaction.productType == .autoRenewable else { continue }
            _ = try? await service.submitApplePurchase(signedTransaction: result.jwsRepresentation, wallpaperId: nil)
        }
        await processUnfinished()
        await session?.refresh()
    }

    private func purchase(appleProductId: String, wallpaperId: String?) async throws -> PurchaseOutcome {
        guard let user = session?.user else { throw PurchaseError.notSignedIn }
        isPurchasing = true
        defer { isPurchasing = false }

        let useMock = service.isMock || (storeKitProducts[appleProductId] == nil && catalog?.mockEnabled == true)
        if useMock {
            let result = try await service.submitMockPurchase(productId: appleProductId, wallpaperId: wallpaperId)
            session?.apply(me: result.me)
            return .purchased
        }

        var candidate = storeKitProducts[appleProductId]
        if candidate == nil {
            candidate = try await Product.products(for: [appleProductId]).first
            if let fetched = candidate { storeKitProducts[appleProductId] = fetched }
        }
        guard let product = candidate else { throw PurchaseError.productUnavailable }

        var options: Set<Product.PurchaseOption> = []
        if let token = UUID(uuidString: user.id) {
            options.insert(.appAccountToken(token))
        }
        if let wallpaperId {
            rememberPending(productId: appleProductId, wallpaperId: wallpaperId)
        }

        let result = try await product.purchase(options: options)
        switch result {
        case .success(let verification):
            try await deliver(verification, wallpaperId: wallpaperId)
            return .purchased
        case .userCancelled:
            forgetPending(productId: appleProductId)
            return .cancelled
        case .pending:
            return .pending
        @unknown default:
            return .cancelled
        }
    }

    /// Sends the signed transaction to the backend, then finishes it.
    private func deliver(_ verification: VerificationResult<Transaction>, wallpaperId: String?) async throws {
        guard case .verified(let transaction) = verification else {
            throw PurchaseError.unverified
        }
        let result = try await service.submitApplePurchase(signedTransaction: verification.jwsRepresentation, wallpaperId: wallpaperId)
        await transaction.finish()
        forgetPending(productId: transaction.productID)
        session?.apply(me: result.me)
    }

    private func handle(_ verification: VerificationResult<Transaction>) async {
        guard !service.isMock, session?.isLoggedIn == true else { return }
        guard case .verified(let transaction) = verification else { return }
        let wallpaperId = transaction.productType == .consumable ? pendingWallpaper(for: transaction.productID) : nil
        do {
            try await deliver(verification, wallpaperId: wallpaperId)
        } catch {
            // Left unfinished; retried on next launch or update.
        }
    }

    private func processUnfinished() async {
        guard !service.isMock, session?.isLoggedIn == true else { return }
        for await result in Transaction.unfinished {
            await handle(result)
        }
    }

    // MARK: - Pending tier purchases (Ask to Buy)

    private var pending: [String: String] {
        get { defaults.dictionary(forKey: Self.pendingKey) as? [String: String] ?? [:] }
        set { defaults.set(newValue, forKey: Self.pendingKey) }
    }

    private func rememberPending(productId: String, wallpaperId: String) {
        pending[productId] = wallpaperId
    }

    private func forgetPending(productId: String) {
        pending[productId] = nil
    }

    private func pendingWallpaper(for productId: String) -> String? {
        pending[productId]
    }
}
