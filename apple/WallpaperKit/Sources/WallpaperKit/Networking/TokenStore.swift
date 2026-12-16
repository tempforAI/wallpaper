import Foundation
import Security

public struct AuthTokens: Codable, Equatable, Sendable {
    public var accessToken: String
    public var refreshToken: String
    public var expiresAt: Date

    public init(accessToken: String, refreshToken: String, expiresAt: Date) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.expiresAt = expiresAt
    }

    public init(_ response: AuthResponse, now: Date = Date()) {
        self.init(
            accessToken: response.accessToken,
            refreshToken: response.refreshToken,
            expiresAt: now.addingTimeInterval(TimeInterval(max(response.expiresIn, 0)))
        )
    }
}

public protocol TokenStore: AnyObject, Sendable {
    func load() -> AuthTokens?
    func save(_ tokens: AuthTokens?)
}

public final class InMemoryTokenStore: TokenStore, @unchecked Sendable {
    private let lock = NSLock()
    private var tokens: AuthTokens?

    public init(tokens: AuthTokens? = nil) {
        self.tokens = tokens
    }

    public func load() -> AuthTokens? {
        lock.sync { tokens }
    }

    public func save(_ tokens: AuthTokens?) {
        lock.sync { self.tokens = tokens }
    }
}

/// Persists tokens as a generic password in the Keychain, with an in-memory cache.
public final class KeychainTokenStore: TokenStore, @unchecked Sendable {
    public static let defaultService = "com.tempforai.wallpaper.tokens"

    private let service: String
    private let account: String
    private let lock = NSLock()
    private var cache: AuthTokens?
    private var loaded = false

    public init(service: String = KeychainTokenStore.defaultService, account: String) {
        self.service = service
        self.account = account
    }

    public func load() -> AuthTokens? {
        lock.sync {
            if !loaded {
                loaded = true
                if let data = Keychain.read(service: service, account: account) {
                    cache = try? JSONDecoder().decode(AuthTokens.self, from: data)
                }
            }
            return cache
        }
    }

    public func save(_ tokens: AuthTokens?) {
        lock.sync {
            cache = tokens
            loaded = true
            if let tokens, let data = try? JSONEncoder().encode(tokens) {
                Keychain.write(data, service: service, account: account)
            } else {
                Keychain.delete(service: service, account: account)
            }
        }
    }
}

enum Keychain {
    static func read(service: String, account: String) -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess else { return nil }
        return result as? Data
    }

    @discardableResult
    static func write(_ data: Data, service: String, account: String) -> Bool {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock,
        ]
        let updateStatus = SecItemUpdate(base as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecSuccess { return true }
        guard updateStatus == errSecItemNotFound else { return false }
        var insert = base
        for (key, value) in attributes { insert[key] = value }
        return SecItemAdd(insert as CFDictionary, nil) == errSecSuccess
    }

    static func delete(service: String, account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        _ = SecItemDelete(query as CFDictionary)
    }
}

/// Callbacks from the networking layer to the session layer. Thread-safe.
public final class AuthEvents: @unchecked Sendable {
    private let lock = NSLock()
    private var sessionExpiredHandler: (@Sendable () -> Void)?
    private var userUpdatedHandler: (@Sendable (Me) -> Void)?

    public init() {}

    /// Called when the refresh token was rejected and the user is signed out.
    public var onSessionExpired: (@Sendable () -> Void)? {
        get { lock.sync { sessionExpiredHandler } }
        set { lock.sync { sessionExpiredHandler = newValue } }
    }

    /// Called when a token refresh returned a fresh `Me`.
    public var onUserUpdated: (@Sendable (Me) -> Void)? {
        get { lock.sync { userUpdatedHandler } }
        set { lock.sync { userUpdatedHandler = newValue } }
    }

    func sessionExpired() {
        onSessionExpired?()
    }

    func userUpdated(_ me: Me) {
        onUserUpdated?(me)
    }
}
