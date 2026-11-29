import Foundation

/// Reads the amount and store out of a bank's payment alert.
/// Only the amount, the store and the time are kept; the alert text itself is thrown away.
enum BankAlertParser {
    struct Payment {
        let amount: Double
        let merchant: String
    }

    /// Words that mean money came in or the message isn't a payment at all.
    private static let notSpending = [
        "credited", "deposit", "salary", "refund", "reversal", "reversed",
        "otp", "one time password", "one-time password", "verification code",
        "declined", "was not successful", "unsuccessful"
    ]

    private static let spendingWords = ["purchase", "debited", "spent", "payment", "paid", "transaction", "withdraw"]

    static func parse(_ raw: String) -> Payment? {
        let text = raw.replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\u{00A0}", with: " ")
        let lower = text.lowercased()
        let looksLikeSpending = spendingWords.contains { lower.contains($0) }
        if notSpending.contains(where: { lower.contains($0) }) && !looksLikeSpending { return nil }
        if lower.contains("otp") || lower.contains("verification code") || lower.contains("declined") { return nil }
        guard let amount = firstAmount(in: text) else { return nil }
        return Payment(amount: amount, merchant: merchantName(in: text) ?? "")
    }

    /// The first "AED 52.00" / "52.00 AED" in the text (usually the purchase, before any balance).
    static func firstAmount(in text: String) -> Double? {
        let patterns = [
            #"(?:AED|Dhs\.?|DH)\s*([0-9][0-9,]*(?:\.[0-9]{1,2})?)"#,
            #"([0-9][0-9,]*(?:\.[0-9]{1,2})?)\s*(?:AED|Dhs\.?)"#
        ]
        var best: (location: Int, value: Double)?
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { continue }
            let range = NSRange(text.startIndex..., in: text)
            guard let match = regex.firstMatch(in: text, options: [], range: range),
                  let numberRange = Range(match.range(at: 1), in: text),
                  let value = Double(text[numberRange].replacingOccurrences(of: ",", with: "")),
                  value > 0 else { continue }
            if best == nil || match.range.location < best!.location {
                best = (match.range.location, value)
            }
        }
        return best?.value
    }

    /// The text after " at " up to the next comma, full stop or "on <date>".
    static func merchantName(in text: String) -> String? {
        let pattern = #"\b(?:at|@)\s+(.+?)(?=\s*,|\.\s|\.$|\s+on\s+\d|\s+on\s+[A-Za-z]{3}\b|\s+[Aa]vl\b|\s+[Aa]vailable\b|\s+using\b|\s+with\b|\s+[Cc]ard\b|$)"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        guard let match = regex.firstMatch(in: text, options: [], range: range),
              let nameRange = Range(match.range(at: 1), in: text) else { return nil }
        let name = text[nameRange]
            .replacingOccurrences(of: "  ", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        guard !name.isEmpty else { return nil }
        return String(name.prefix(60))
    }
}
