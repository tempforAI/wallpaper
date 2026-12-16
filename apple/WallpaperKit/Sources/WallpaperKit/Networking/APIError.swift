import Foundation

/// Error codes documented in `docs/api.md`.
public enum APIErrorCode {
    public static let badRequest = "bad_request"
    public static let unauthorized = "unauthorized"
    public static let forbidden = "forbidden"
    public static let notFound = "not_found"
    public static let conflict = "conflict"
    public static let rateLimited = "rate_limited"
    public static let paymentRequired = "payment_required"
    public static let invalidCode = "invalid_code"
    public static let internalError = "internal"
}

public enum APIError: Error, Equatable, Sendable {
    /// The server answered with a non-2xx status.
    case http(status: Int, code: String, message: String)
    /// The request never got an HTTP answer (offline, DNS, TLS, timeout, ...).
    case network(code: Int, message: String)
    /// The server answered 2xx but the body did not match the contract.
    case decoding(message: String)
    case invalidURL
    case invalidResponse

    public static func unauthorized(_ message: String = "") -> APIError {
        .http(status: 401, code: APIErrorCode.unauthorized, message: message)
    }

    public var status: Int? {
        if case let .http(status, _, _) = self { return status }
        return nil
    }

    public var code: String? {
        if case let .http(_, code, _) = self { return code }
        return nil
    }

    public var serverMessage: String? {
        if case let .http(_, _, message) = self, !message.isEmpty { return message }
        return nil
    }

    public var isUnauthorized: Bool {
        status == 401 || code == APIErrorCode.unauthorized
    }

    public var isPaymentRequired: Bool {
        status == 402 || code == APIErrorCode.paymentRequired
    }

    /// Maps an HTTP status to a code when the server did not send the error envelope.
    static func defaultCode(for status: Int) -> String {
        switch status {
        case 400: return APIErrorCode.badRequest
        case 401: return APIErrorCode.unauthorized
        case 402: return APIErrorCode.paymentRequired
        case 403: return APIErrorCode.forbidden
        case 404: return APIErrorCode.notFound
        case 409: return APIErrorCode.conflict
        case 429: return APIErrorCode.rateLimited
        case 500...599: return APIErrorCode.internalError
        default: return APIErrorCode.badRequest
        }
    }
}

extension APIError: LocalizedError {
    /// A Chinese, user-facing description. Known codes get a fixed message;
    /// unknown codes fall back to the server's message.
    public var errorDescription: String? {
        switch self {
        case let .http(status, code, message):
            switch code {
            case APIErrorCode.unauthorized: return String(localized: "登录已失效，请重新登录")
            case APIErrorCode.forbidden: return String(localized: "没有权限执行此操作")
            case APIErrorCode.notFound: return String(localized: "内容不存在或已被删除")
            case APIErrorCode.conflict: return message.isEmpty ? String(localized: "数据冲突，请刷新后重试") : message
            case APIErrorCode.rateLimited: return String(localized: "操作太频繁，请稍后再试")
            case APIErrorCode.paymentRequired: return String(localized: "需要购买或开通会员后才能下载")
            case APIErrorCode.invalidCode: return String(localized: "验证码错误或已过期")
            case APIErrorCode.internalError: return String(localized: "服务器开小差了，请稍后再试")
            default:
                if !message.isEmpty { return message }
                return String(localized: "请求失败（\(status)）")
            }
        case .network:
            return String(localized: "网络连接失败，请检查网络或服务器地址")
        case .decoding:
            return String(localized: "数据格式不正确，请升级应用或联系管理员")
        case .invalidURL:
            return String(localized: "服务器地址无效")
        case .invalidResponse:
            return String(localized: "服务器响应无效")
        }
    }
}

/// Converts any error into a Chinese message for alerts. Returns `nil` for
/// cancellations, which should never be shown to the user.
public enum ErrorText {
    public static func message(for error: Error) -> String? {
        if error is CancellationError { return nil }
        if let urlError = error as? URLError, urlError.code == .cancelled { return nil }
        if let apiError = error as? APIError { return apiError.errorDescription }
        if let localized = error as? LocalizedError, let description = localized.errorDescription {
            return description
        }
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain {
            return String(localized: "网络连接失败，请检查网络或服务器地址")
        }
        return String(localized: "操作失败，请稍后重试")
    }

    public static func isCancellation(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        if let urlError = error as? URLError, urlError.code == .cancelled { return true }
        return false
    }
}
