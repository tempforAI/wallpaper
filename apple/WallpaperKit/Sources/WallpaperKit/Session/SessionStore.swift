import Combine
import Foundation

/// The signed-in user and every way to sign in or out.
/// Tokens live in the Keychain (via the service's `TokenStore`); the last
/// known `Me` is cached in `UserDefaults` so the UI is right while offline.
@MainActor
public final class SessionStore: ObservableObject {
    @Published public private(set) var user: Me?
    @Published public private(set) var isRestoring = false

    public private(set) var service: any WallpaperService
    private let defaults: UserDefaults

    public init(service: any WallpaperService, defaults: UserDefaults = .standard) {
        self.service = service
        self.defaults = defaults
        bindEvents()
        if service.isAuthenticated {
            user = loadCachedUser()
        }
    }

    public var isLoggedIn: Bool { user != nil }
    public var isMember: Bool { user?.isMember ?? false }

    /// Switches to a new backend (e.g. after changing the server URL).
    public func attach(service: any WallpaperService) {
        self.service = service
        bindEvents()
        user = service.isAuthenticated ? loadCachedUser() : nil
    }

    /// Confirms stored tokens by fetching `/v1/me`.
    public func restore() async {
        guard service.isAuthenticated else {
            user = nil
            return
        }
        isRestoring = true
        defer { isRestoring = false }
        do {
            let me = try await service.me()
            apply(me: me)
        } catch let error as APIError where error.isUnauthorized {
            clearUser()
        } catch {
            // Offline or server trouble: keep the cached user.
        }
    }

    // MARK: - Sign in

    public func loginEmail(email: String, password: String) async throws {
        let response = try await service.loginEmail(email: email.trimmingCharacters(in: .whitespaces), password: password)
        apply(me: response.user)
    }

    public func registerEmail(email: String, password: String, displayName: String) async throws {
        let response = try await service.registerEmail(email: email.trimmingCharacters(in: .whitespaces), password: password, displayName: displayName)
        apply(me: response.user)
    }

    /// Returns the number of seconds before another code may be requested.
    public func sendPhoneCode(phone: String) async throws -> Int {
        let response = try await service.sendPhoneCode(phone: phone)
        return max(response.retryAfter, 1)
    }

    public func verifyPhone(phone: String, code: String) async throws {
        let response = try await service.verifyPhone(phone: phone, code: code)
        apply(me: response.user)
    }

    public func loginApple(identityToken: String, displayName: String?) async throws {
        let response = try await service.loginApple(identityToken: identityToken, displayName: displayName)
        apply(me: response.user)
    }

    // MARK: - Sign out

    public func logout() async {
        await service.logout()
        clearUser()
    }

    /// Deletes the account on the server (required by App Store review).
    public func deleteAccount() async throws {
        try await service.deleteAccount()
        await service.logout()
        clearUser()
    }

    // MARK: - Profile

    public func refresh() async {
        guard service.isAuthenticated else { return }
        if let me = try? await service.me() {
            apply(me: me)
        }
    }

    public func update(_ patch: MePatch) async throws {
        let me = try await service.updateMe(patch)
        apply(me: me)
    }

    public func apply(me: Me) {
        user = me
        if let data = try? JSONCoding.makeEncoder().encode(me) {
            defaults.set(data, forKey: cacheKey)
        }
    }

    // MARK: - Private

    private var cacheKey: String {
        if let url = service.serverURL {
            return "wallpaper.cached_me." + (url.host ?? url.absoluteString)
        }
        return "wallpaper.cached_me.demo"
    }

    private func loadCachedUser() -> Me? {
        guard let data = defaults.data(forKey: cacheKey) else { return nil }
        return try? JSONCoding.makeDecoder().decode(Me.self, from: data)
    }

    private func clearUser() {
        user = nil
        defaults.removeObject(forKey: cacheKey)
    }

    private func handleSessionExpired() {
        clearUser()
    }

    private func bindEvents() {
        service.authEvents.onSessionExpired = { [weak self] in
            Task { @MainActor [weak self] in
                self?.handleSessionExpired()
            }
        }
        service.authEvents.onUserUpdated = { [weak self] me in
            Task { @MainActor [weak self] in
                self?.apply(me: me)
            }
        }
    }
}
