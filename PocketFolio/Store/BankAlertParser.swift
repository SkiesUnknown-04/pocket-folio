import Foundation

/// Reads Emirates NBD style alerts. Only the amount, the store and the time are kept;
/// the alert text itself is thrown away.
///
/// Wording it understands, for example:
///   Purchase of AED 10.00 with Credit Card ending x at NOOR SHAMS AL MADINAH, SHARJAH. Avl Cr. Limit is AED …
///   AED 1,500.00 has been debited from your account x for loan installment. The available balance is AED …
///   Funds Transfer of AED 100.38 has been done using Credit Card ending xxxx at PAYSEND. Your current Cr.limit is AED …
///   Salary of AED 10,000.00 has been credited into your account x. …            (marks income received)
///   Transaction of USD 34.65 on your Card x at ENVATO ELEMENTS was declined …   (skipped)
enum BankAlertParser {
    struct Payment {
        let amount: Double      // in AED
        let merchant: String
        let note: String
        /// The card's last 4 digits, when the alert shows them. Used only to find its pocket.
        var card: String = ""
    }

    /// The UAE dirham is pegged to the US dollar at this rate. Banks add a fee, so a USD amount is a close estimate.
    static let usdToAED = 3.6725

    private static let currencies: Set<String> = [
        "AED", "USD", "EUR", "GBP", "SAR", "QAR", "KWD", "BHD", "OMR", "INR", "PKR", "EGP",
        "MYR", "GEL", "JPY", "CNY", "TRY", "CAD", "AUD", "CHF", "SGD", "THB", "IDR"
    ]

    /// Not a payment that went through.
    private static let skipWords = [
        "declined", "insufficient", "unsuccessful", "was not successful", "failed",
        "otp", "one time password", "one-time password", "verification code", "reversal", "reversed", "refund"
    ]

    /// Wording every bank payment alert has. A chat message that happens to mention "AED" doesn't.
    private static let bankWords = [
        "purchase", "debited", "card ending", "funds transfer", "withdraw", "avl", "available balance",
        "cr. limit", "cr.limit", "credit limit", "has been used"
    ]

    static func parse(_ raw: String) -> Payment? {
        let text = clean(raw)
        let lower = text.lowercased()
        if skipWords.contains(where: { lower.contains($0) }) { return nil }
        guard bankWords.contains(where: { lower.contains($0) }) else { return nil }
        // Money coming in is never spending.
        if lower.contains("credited") && !lower.contains("debited") { return nil }
        guard let money = firstMoney(in: text) else { return nil }

        var amount = money.amount
        var note = ""
        if money.currency == "USD" {
            amount = (money.amount * usdToAED * 100).rounded() / 100
            note = "USD \(Money.plain(money.amount)) at \(usdToAED); the bank may add a fee"
        } else if money.currency != "AED" {
            // Other currencies come in later from the statement, already in AED.
            return nil
        }
        return Payment(amount: amount, merchant: merchantName(in: text) ?? "", note: note,
                       card: cardEnding(in: text) ?? "")
    }

    /// "Salary of AED 10,000.00 has been credited…" → 10000
    static func salary(in raw: String) -> Double? {
        let text = clean(raw)
        let lower = text.lowercased()
        guard lower.contains("salary"), lower.contains("credited"),
              let money = firstMoney(in: text), money.currency == "AED" else { return nil }
        return money.amount
    }

    // MARK: Helpers

    private static func clean(_ raw: String) -> String {
        raw.replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\u{00A0}", with: " ")
            .replacingOccurrences(of: "Dhs.", with: "AED", options: .caseInsensitive)
            .replacingOccurrences(of: "Dhs ", with: "AED ", options: .caseInsensitive)
    }

    /// The first "AED 52.00" (or other currency) in the text: the payment, before any balance or limit.
    static func firstMoney(in text: String) -> (currency: String, amount: Double)? {
        let pattern = #"\b([A-Z]{3})\s?([0-9][0-9,]*(?:\.[0-9]{1,2})?)\b"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let matches = regex.matches(in: text, range: NSRange(text.startIndex..., in: text))
        for match in matches {
            guard let codeRange = Range(match.range(at: 1), in: text),
                  let numberRange = Range(match.range(at: 2), in: text) else { continue }
            let code = String(text[codeRange])
            guard currencies.contains(code),
                  let value = Double(text[numberRange].replacingOccurrences(of: ",", with: "")),
                  value > 0 else { continue }
            return (code, value)
        }
        return nil
    }

    /// "Credit Card ending 1234" → "1234". Nil when the alert hides the digits.
    static func cardEnding(in text: String) -> String? {
        let pattern = #"\b(?:card|account)\b[^0-9]{0,24}?\d*?(\d{4})\b"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[range])
    }

    /// The text after " at " up to the next comma or full stop; otherwise what it was "for".
    static func merchantName(in text: String) -> String? {
        let atPattern = #"\bat\s+(.+?)(?=\s*,|\.\s|\.$|\s+on\s+\d|\s+was\b|\s+[Aa]vl\b|\s+[Yy]our\b|$)"#
        let forPattern = #"\bfor\s+(.+?)(?=\s*,|\.\s|\.$|$)"#
        for pattern in [atPattern, forPattern] {
            guard let regex = try? NSRegularExpression(pattern: pattern),
                  let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
                  let range = Range(match.range(at: 1), in: text) else { continue }
            let name = text[range].trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
            if !name.isEmpty { return tidy(String(name.prefix(60))) }
        }
        return nil
    }

    /// "NOOR SHAMS AL MADINAH" → "Noor Shams Al Madinah"; "loan installment" → "Loan installment".
    static func tidy(_ name: String) -> String {
        if name == name.uppercased() { return name.capitalized }
        return name.prefix(1).uppercased() + name.dropFirst()
    }
}
