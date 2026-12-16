import Foundation

public enum Formatters {
    /// `600, "CNY"` → `¥6.00` (locale aware).
    public static func price(cents: Int, currency: String) -> String {
        let amount = Decimal(cents) / Decimal(100)
        return amount.formatted(.currency(code: currency.isEmpty ? "CNY" : currency))
    }

    /// Compact counts in Chinese style: 9999 → "9999", 12_300 → "1.2万".
    public static func count(_ value: Int) -> String {
        if value >= 100_000_000 {
            return String(format: "%.1f亿", Double(value) / 100_000_000).replacingOccurrences(of: ".0", with: "")
        }
        if value >= 10_000 {
            return String(format: "%.1f万", Double(value) / 10_000).replacingOccurrences(of: ".0", with: "")
        }
        return String(value)
    }

    public static func relative(_ date: Date, now: Date = Date()) -> String {
        date.formatted(.relative(presentation: .named))
    }

    public static func day(_ date: Date) -> String {
        date.formatted(date: .abbreviated, time: .omitted)
    }

    public static func duration(milliseconds: Int?) -> String? {
        guard let milliseconds, milliseconds > 0 else { return nil }
        let seconds = Double(milliseconds) / 1000
        return String(format: "%.1fs", seconds)
    }

    /// Normalises a mainland China mobile number to E.164. Numbers already in
    /// E.164 (`+...`) are kept. Returns `nil` when it cannot be a phone number.
    public static func e164Phone(_ input: String) -> String? {
        let cleaned = input.filter { $0.isNumber || $0 == "+" }
        if cleaned.hasPrefix("+") {
            let digits = cleaned.dropFirst()
            guard digits.count >= 7, digits.count <= 15, digits.allSatisfy(\.isNumber) else { return nil }
            return cleaned
        }
        if cleaned.count == 11, cleaned.hasPrefix("1") {
            return "+86" + cleaned
        }
        if cleaned.hasPrefix("86"), cleaned.count == 13 {
            return "+" + cleaned
        }
        return nil
    }

    public static func isValidEmail(_ input: String) -> Bool {
        let trimmed = input.trimmingCharacters(in: .whitespaces)
        guard let at = trimmed.firstIndex(of: "@") else { return false }
        let local = trimmed[..<at]
        let domain = trimmed[trimmed.index(after: at)...]
        return !local.isEmpty && domain.contains(".") && !domain.hasPrefix(".") && !domain.hasSuffix(".") && !trimmed.contains(" ")
    }
}
