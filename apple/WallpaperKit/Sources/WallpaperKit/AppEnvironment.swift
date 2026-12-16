import Combine
import Foundation

/// What the membership / purchase sheet should show.
public struct PaywallContext: Identifiable, Hashable, Sendable {
    public let id = UUID()
    /// The locked wallpaper that triggered the paywall, if any.
    public var wallpaper: Wallpaper?

    public init(wallpaper: Wallpaper? = nil) {
        self.wallpaper = wallpaper
    }
}

/// App-wide dependency container shared by the macOS and iOS apps.
///
/// With no server URL configured the app runs on `MockWallpaperService`
/// ("演示数据" mode). Changing the URL swaps the service and bumps
/// `configurationID`, which the root view uses to rebuild its tree.
@MainActor
public final class AppEnvironment: ObservableObject {
    public static let serverURLKey = "wallpaper.server_url"

    @Published public private(set) var serverURL: URL?
    @Published public private(set) var service: any WallpaperService
    @Published public private(set) var configurationID = UUID()
    @Published public var isLoginPresented = false
    @Published public var paywall: PaywallContext?

    public let session: SessionStore
    public let purchases: PurchaseManager
    public let downloads: DownloadManager
    private let defaults: UserDefaults
    private var started = false

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let url = defaults.string(forKey: Self.serverURLKey).flatMap { APIClient.normalizedBaseURL(from: $0) }
        let service = Self.makeService(for: url)
        let session = SessionStore(service: service, defaults: defaults)
        self.serverURL = url
        self.service = service
        self.session = session
        self.purchases = PurchaseManager(service: service, session: session, defaults: defaults)
        self.downloads = DownloadManager(service: service)
    }

    public var isDemoMode: Bool { service.isMock }

    /// Restores the session and starts StoreKit listeners. Safe to call repeatedly.
    public func start() {
        guard !started else { return }
        started = true
        purchases.start()
        Task {
            await session.restore()
            await purchases.loadProducts()
        }
    }

    /// Validates and stores a new server URL. An empty string switches to demo mode.
    public func setServerURL(_ input: String) throws {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let url: URL?
        if trimmed.isEmpty {
            url = nil
        } else {
            guard let normalized = APIClient.normalizedBaseURL(from: trimmed) else {
                throw APIError.invalidURL
            }
            url = normalized
        }
        guard url != serverURL else { return }
        if let url {
            defaults.set(url.absoluteString, forKey: Self.serverURLKey)
        } else {
            defaults.removeObject(forKey: Self.serverURLKey)
        }
        let newService = Self.makeService(for: url)
        serverURL = url
        service = newService
        session.attach(service: newService)
        purchases.attach(service: newService)
        downloads.attach(service: newService)
        configurationID = UUID()
        Task {
            await session.restore()
            await purchases.loadProducts()
        }
    }

    /// Checks `GET /healthz` on a candidate URL without switching to it.
    public func testConnection(_ input: String) async throws {
        guard let url = APIClient.normalizedBaseURL(from: input) else { throw APIError.invalidURL }
        let probe = RemoteWallpaperService(client: APIClient(baseURL: url, tokenStore: InMemoryTokenStore()))
        try await probe.healthCheck()
    }

    /// Returns `true` when signed in; otherwise presents the login sheet.
    @discardableResult
    public func requireLogin() -> Bool {
        if session.isLoggedIn { return true }
        isLoginPresented = true
        return false
    }

    public func presentPaywall(for wallpaper: Wallpaper? = nil) {
        guard requireLogin() else { return }
        paywall = PaywallContext(wallpaper: wallpaper)
    }

    public static func makeService(for url: URL?) -> any WallpaperService {
        guard let url else {
            return MockWallpaperService(tokenStore: KeychainTokenStore(account: "demo"))
        }
        let account = (url.host ?? "server") + (url.port.map { ":\($0)" } ?? "")
        let client = APIClient(baseURL: url, tokenStore: KeychainTokenStore(account: account))
        return RemoteWallpaperService(client: client)
    }
}
