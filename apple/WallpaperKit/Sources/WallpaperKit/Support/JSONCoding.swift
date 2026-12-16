import Foundation

/// JSON coders configured for the backend contract (`docs/api.md`):
/// snake_case keys and RFC 3339 timestamps with or without fractional seconds.
public enum JSONCoding {
    public static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let string = try container.decode(String.self)
            if let date = RFC3339.parse(string) {
                return date
            }
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Invalid RFC 3339 timestamp: \(string)"
            )
        }
        return decoder
    }

    public static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(RFC3339.format(date))
        }
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }
}

/// Thread-safe RFC 3339 parsing. Go emits up to nine fractional digits
/// (`time.RFC3339Nano`); the fraction is normalised to milliseconds first.
public enum RFC3339 {
    private static let lock = NSLock()

    nonisolated(unsafe) private static let fractionalFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    nonisolated(unsafe) private static let plainFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    public static func parse(_ string: String) -> Date? {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let normalized = normalizeFraction(trimmed)
        return lock.sync {
            fractionalFormatter.date(from: normalized) ?? plainFormatter.date(from: normalized)
        }
    }

    public static func format(_ date: Date) -> String {
        lock.sync { plainFormatter.string(from: date) }
    }

    /// Rewrites `2026-12-16T00:00:00.123456789Z` to `2026-12-16T00:00:00.123Z`.
    static func normalizeFraction(_ string: String) -> String {
        guard let dot = string.firstIndex(of: ".") else { return string }
        let fractionStart = string.index(after: dot)
        var fractionEnd = fractionStart
        while fractionEnd < string.endIndex, let ascii = string[fractionEnd].asciiValue, ascii >= 48, ascii <= 57 {
            fractionEnd = string.index(after: fractionEnd)
        }
        let digits = string[fractionStart..<fractionEnd]
        guard !digits.isEmpty else { return string }
        var fraction = String(digits.prefix(3))
        while fraction.count < 3 { fraction.append("0") }
        return String(string[..<dot]) + "." + fraction + String(string[fractionEnd...])
    }
}

extension NSLock {
    @discardableResult
    func sync<T>(_ body: () throws -> T) rethrows -> T {
        lock()
        defer { unlock() }
        return try body()
    }
}

extension KeyedDecodingContainer {
    /// Decodes a value, falling back to `defaultValue` when the key is missing,
    /// null or malformed. Used for non-critical fields so that a single odd
    /// field from the server does not break a whole page of results.
    func lenient<T: Decodable>(_ type: T.Type, _ key: Key, default defaultValue: @autoclosure () -> T) -> T {
        if let value = try? decodeIfPresent(type, forKey: key) {
            return value
        }
        return defaultValue()
    }

    /// Decodes an optional value, treating malformed data as `nil`.
    func optional<T: Decodable>(_ type: T.Type, _ key: Key) -> T? {
        if let value = try? decodeIfPresent(type, forKey: key) {
            return value
        }
        return nil
    }
}
