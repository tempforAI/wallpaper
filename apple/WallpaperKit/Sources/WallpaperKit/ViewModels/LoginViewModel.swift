import Combine
import Foundation

/// Phone + SMS code (with resend countdown) and email login / registration.
@MainActor
public final class LoginViewModel: ObservableObject {
    public enum Method: String, CaseIterable, Identifiable, Sendable {
        case phone, email
        public var id: String { rawValue }
        public var title: String {
            switch self {
            case .phone: return String(localized: "手机号")
            case .email: return String(localized: "邮箱")
            }
        }
    }

    @Published public var method: Method = .phone
    @Published public var phone = ""
    @Published public var code = ""
    @Published public var email = ""
    @Published public var password = ""
    @Published public var displayName = ""
    @Published public var isRegistering = false
    @Published public private(set) var countdown = 0
    @Published public private(set) var isWorking = false
    @Published public private(set) var codeSent = false
    @Published public var errorMessage: String?

    private let session: SessionStore
    private var countdownTask: Task<Void, Never>?

    public init(session: SessionStore) {
        self.session = session
    }

    public var isDemo: Bool { session.service.isMock }

    public var canSendCode: Bool {
        countdown == 0 && !isWorking && Formatters.e164Phone(phone) != nil
    }

    public var canSubmit: Bool {
        guard !isWorking else { return false }
        switch method {
        case .phone:
            return Formatters.e164Phone(phone) != nil && code.count == 6 && code.allSatisfy(\.isNumber)
        case .email:
            let base = Formatters.isValidEmail(email) && password.count >= 8
            return isRegistering ? base && !displayName.trimmingCharacters(in: .whitespaces).isEmpty : base
        }
    }

    public func sendCode() async {
        guard let normalized = Formatters.e164Phone(phone) else {
            errorMessage = String(localized: "请输入正确的手机号")
            return
        }
        isWorking = true
        defer { isWorking = false }
        do {
            let retryAfter = try await session.sendPhoneCode(phone: normalized)
            codeSent = true
            startCountdown(seconds: retryAfter)
        } catch {
            errorMessage = ErrorText.message(for: error)
        }
    }

    /// Returns `true` once signed in.
    @discardableResult
    public func submit() async -> Bool {
        isWorking = true
        defer { isWorking = false }
        do {
            switch method {
            case .phone:
                guard let normalized = Formatters.e164Phone(phone) else {
                    errorMessage = String(localized: "请输入正确的手机号")
                    return false
                }
                try await session.verifyPhone(phone: normalized, code: code)
            case .email:
                guard Formatters.isValidEmail(email) else {
                    errorMessage = String(localized: "请输入有效的邮箱地址")
                    return false
                }
                guard password.count >= 8 else {
                    errorMessage = String(localized: "密码至少 8 位")
                    return false
                }
                if isRegistering {
                    try await session.registerEmail(email: email, password: password, displayName: displayName.trimmingCharacters(in: .whitespaces))
                } else {
                    try await session.loginEmail(email: email, password: password)
                }
            }
            return true
        } catch {
            errorMessage = ErrorText.message(for: error)
            return false
        }
    }

    public func loginWithApple(identityToken: String, displayName: String?) async -> Bool {
        isWorking = true
        defer { isWorking = false }
        do {
            try await session.loginApple(identityToken: identityToken, displayName: displayName)
            return true
        } catch {
            errorMessage = ErrorText.message(for: error)
            return false
        }
    }

    public func startCountdown(seconds: Int) {
        countdownTask?.cancel()
        countdown = max(seconds, 0)
        countdownTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard let self, !Task.isCancelled else { return }
                if self.countdown <= 1 {
                    self.countdown = 0
                    return
                }
                self.countdown -= 1
            }
        }
    }

    public func stopCountdown() {
        countdownTask?.cancel()
        countdownTask = nil
        countdown = 0
    }
}
