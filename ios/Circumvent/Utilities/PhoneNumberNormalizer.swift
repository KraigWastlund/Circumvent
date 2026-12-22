import Foundation

enum PhoneNumberNormalizer {
    static let defaultCountryCode = "1"

    /// Converts user input into E.164. Bare 10-digit numbers default to US `+1`.
    static func normalize(_ raw: String, defaultCountryCode: String = defaultCountryCode) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let hasPlus = trimmed.hasPrefix("+")
        let digits = trimmed.filter(\.isNumber)
        guard !digits.isEmpty else { return nil }

        let e164Digits: String
        if hasPlus {
            e164Digits = digits
        } else if digits.count == 10 {
            e164Digits = defaultCountryCode + digits
        } else if digits.count == 11, digits.hasPrefix(defaultCountryCode) {
            e164Digits = digits
        } else if digits.hasPrefix(defaultCountryCode), digits.count > 11 {
            e164Digits = digits
        } else {
            return nil
        }

        let candidate = "+\(e164Digits)"
        return isValidE164(candidate) ? candidate : nil
    }

    static func isValidE164(_ value: String) -> Bool {
        value.range(of: #"^\+[1-9][0-9]{6,14}$"#, options: .regularExpression) != nil
    }

    /// Friendly in-progress formatting. US numbers become `(555) 123-4567`.
    static func formatForDisplay(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("+") && !trimmed.hasPrefix("+1") {
            return "+" + trimmed.dropFirst().filter { $0.isNumber || $0 == " " }
        }

        let digits = raw.filter(\.isNumber)
        let national: String
        if digits.hasPrefix("1"), digits.count > 10 {
            national = String(digits.dropFirst())
        } else {
            national = digits
        }

        let limited = String(national.prefix(10))
        switch limited.count {
        case 0:
            return raw.hasPrefix("+") ? "+1 " : ""
        case 1...3:
            return limited
        case 4...6:
            let area = limited.prefix(3)
            let rest = limited.dropFirst(3)
            return "(\(area)) \(rest)"
        default:
            let area = limited.prefix(3)
            let mid = limited.dropFirst(3).prefix(3)
            let last = limited.dropFirst(6)
            return "(\(area)) \(mid)-\(last)"
        }
    }

    static func prettyE164(_ e164: String) -> String {
        guard e164.hasPrefix("+1"), e164.count == 12 else { return e164 }
        let digits = String(e164.dropFirst(2))
        return formatForDisplay(digits)
    }
}
