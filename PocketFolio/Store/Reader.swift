import Foundation
import UIKit
import Vision
#if canImport(FoundationModels)
import FoundationModels
#endif

/// What could be read from a pasted message, a screenshot or a photo of a receipt.
struct ReadResult {
    var name: String?
    var amount: Double?
    var date: Date?
    var cycle: BillingCycle?
    var nextRenewal: Date?
    var note: String = ""
    /// Something to check before saving, like a payment the bank shows as cancelled.
    var warning: String = ""

    var isEmpty: Bool { name == nil && amount == nil && date == nil && cycle == nil && nextRenewal == nil }

    /// Fills in what this one doesn't have from another.
    func merged(with other: ReadResult) -> ReadResult {
        var out = self
        if out.name == nil { out.name = other.name }
        if out.amount == nil { out.amount = other.amount }
        if out.date == nil { out.date = other.date }
        if out.cycle == nil { out.cycle = other.cycle }
        if out.nextRenewal == nil { out.nextRenewal = other.nextRenewal }
        if out.note.isEmpty { out.note = other.note }
        return out
    }
}

/// Reads bank messages, invoices and receipts on the iPhone. Nothing is sent anywhere.
enum Reader {
    // MARK: Photos

    /// The text in a photo or screenshot, read on the iPhone.
    static func text(in image: UIImage) async -> String {
        guard let cgImage = image.cgImage else { return "" }
        let orientation = cgOrientation(image.imageOrientation)
        return await Task.detached(priority: .userInitiated) { () -> String in
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            request.automaticallyDetectsLanguage = true
            let handler = VNImageRequestHandler(cgImage: cgImage, orientation: orientation, options: [:])
            do {
                try handler.perform([request])
            } catch {
                return ""
            }
            let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
            return lines.joined(separator: "\n")
        }.value
    }

    private static func cgOrientation(_ orientation: UIImage.Orientation) -> CGImagePropertyOrientation {
        switch orientation {
        case .up: return .up
        case .down: return .down
        case .left: return .left
        case .right: return .right
        case .upMirrored: return .upMirrored
        case .downMirrored: return .downMirrored
        case .leftMirrored: return .leftMirrored
        case .rightMirrored: return .rightMirrored
        @unknown default: return .up
        }
    }

    // MARK: Reading

    /// Apple Intelligence when the iPhone has it, then simple rules for anything it missed.
    static func read(_ raw: String, forSubscription: Bool) async -> ReadResult {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return ReadResult() }
        // The bank app's own details screen has a known layout: read it directly.
        if let screen = bankScreen(text, forSubscription: forSubscription) {
            return tidyUp(screen, forSubscription: forSubscription)
        }
        let rules = readWithRules(text, forSubscription: forSubscription)
        if let smart = await readWithModel(text, forSubscription: forSubscription) {
            return tidyUp(smart.merged(with: rules), forSubscription: forSubscription)
        }
        return tidyUp(rules, forSubscription: forSubscription)
    }

    /// Works out the next renewal from the payment date and the cycle when the text doesn't say.
    private static func tidyUp(_ result: ReadResult, forSubscription: Bool) -> ReadResult {
        var out = result
        if forSubscription {
            if out.cycle == nil { out.cycle = .monthly }
            if out.nextRenewal == nil, let paid = out.date, let cycle = out.cycle {
                var next = paid
                let cal = Budget.calendar
                let today = cal.startOfDay(for: Date())
                var steps = 0
                repeat {
                    next = cal.date(byAdding: cycle.component, value: cycle.step, to: next) ?? next.addingTimeInterval(30 * 86_400)
                    steps += 1
                } while next < today && steps < 600
                out.nextRenewal = next
            }
        }
        if let name = out.name {
            let cleaned = name.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
            out.name = cleaned.isEmpty ? nil : String(cleaned.prefix(60))
        }
        return out
    }

    // MARK: The bank app's "Transaction details" screen

    private static let screenLabels = ["card used", "card no", "initiation date", "posting date", "transaction date",
                                       "rejection reason", "reference number", "description", "main category",
                                       "sub category", "category", "merchant", "status"]
    private static let failedWords = ["cancelled", "canceled", "declined", "rejected", "failed", "reversed"]

    /// A screenshot of a payment's details in the bank app: the amount at the top, the service's name
    /// under the category, then rows like Initiation date, Description and Merchant.
    static func bankScreen(_ text: String, forSubscription: Bool) -> ReadResult? {
        let lower = text.lowercased()
        guard lower.contains("transaction details")
                || (lower.contains("initiation date") && (lower.contains("merchant") || lower.contains("description")))
        else { return nil }
        let lines = text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let lowerLines = lines.map { $0.lowercased() }
        func isLabel(_ line: String) -> Bool { screenLabels.contains { line.hasPrefix($0) } }

        // The top part: after the title, before the first row.
        let start = (lowerLines.firstIndex { $0.contains("transaction details") } ?? -1) + 1
        let end = lowerLines.indices.first { $0 >= start && isLabel(lowerLines[$0]) } ?? lines.count
        let top = start < end ? Array(lines[start..<end]) : []

        var result = ReadResult()

        // Amount: the big number at the top. The cents are printed smaller, so they may read as a separate piece.
        let dates = datesWithContext(in: text)
        let amountArea = top.filter { line in
            line.range(of: ":") == nil && line.range(of: #"\b(19|20)[0-9]{2}\b"#, options: .regularExpression) == nil
        }.joined(separator: " ")
        result.amount = screenAmount(in: amountArea)

        // Date: the initiation date (the same one is under the amount).
        let now = Date().addingTimeInterval(86_400)
        result.date = dates.first { $0.context.contains("initiation date") && $0.date <= now }?.date
            ?? dates.map(\.date).first { $0 <= now }

        // Name: the line under the category, checked against Merchant and Description.
        func value(after label: String) -> String? {
            for (index, line) in lowerLines.enumerated() where line.hasPrefix(label) {
                let rest = String(lines[index].dropFirst(label.count))
                    .trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: ":.")))
                if !rest.isEmpty { return rest }
                if index + 1 < lines.count, !isLabel(lowerLines[index + 1]) { return lines[index + 1] }
            }
            return nil
        }
        let merchant = value(after: "merchant")
        let description = value(after: "description")
        let candidates = top.filter { line in
            let low = line.lowercased()
            return line.count >= 2 && line.rangeOfCharacter(from: .letters) != nil
                && line.rangeOfCharacter(from: .decimalDigits) == nil
                && !failedWords.contains { low.contains($0) }
                && !["completed", "pending", "successful", "success"].contains(low)
        }
        let key = (merchant ?? description)?.lowercased().components(separatedBy: " ").first ?? ""
        if key.count >= 3, let match = candidates.last(where: { $0.lowercased().contains(key) }) {
            result.name = match
        } else if let description {
            // "ENVATO ELEMENTS US" → "Envato Elements"
            let trimmed = description.replacingOccurrences(of: #"\s(US|USA|AE|UAE|GB|UK|IE|NL|SG|IN|DE|FR|LU|SE)$"#,
                                                           with: "", options: .regularExpression)
            result.name = BankAlertParser.tidy(trimmed)
        } else if let merchant {
            result.name = BankAlertParser.tidy(merchant)
        } else {
            result.name = candidates.last
        }

        result.cycle = cycle(in: lower)

        if let word = failedWords.first(where: { lower.contains($0) }) {
            result.warning = forSubscription
                ? "The bank shows this payment as \(word), so check the price and the renewal date."
                : "The bank shows this payment as \(word), so no money left the account. Only save it if it went through."
        }
        return result.isEmpty ? nil : result
    }

    /// "131.30", "131 .30", "1,250.00", or a whole number when there are no cents.
    private static func screenAmount(in text: String) -> Double? {
        let withCents = #"([0-9][0-9,]*)\s?\.\s?([0-9]{2})(?![0-9])"#
        if let regex = try? NSRegularExpression(pattern: withCents),
           let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
           let whole = Range(match.range(at: 1), in: text), let cents = Range(match.range(at: 2), in: text),
           let value = Double(text[whole].replacingOccurrences(of: ",", with: "") + "." + text[cents]), value > 0 {
            return value
        }
        let plain = #"(?<![0-9.])([0-9][0-9,]*)(?![0-9.])"#
        if let regex = try? NSRegularExpression(pattern: plain),
           let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
           let range = Range(match.range(at: 1), in: text),
           let value = Double(text[range].replacingOccurrences(of: ",", with: "")), value > 0 {
            return value
        }
        return nil
    }

    // MARK: Rules

    private static let knownNames = [
        "Netflix", "Spotify", "Anghami", "Deezer", "YouTube", "Google One", "Google Play", "iCloud", "Apple Music",
        "Apple TV", "Apple One", "App Store", "Disney", "Shahid", "OSN", "StarzPlay", "Amazon Prime", "Prime Video",
        "Audible", "Kindle", "Adobe", "Canva", "Envato", "Figma", "Notion", "Dropbox", "Microsoft", "Xbox",
        "PlayStation", "Nintendo", "ChatGPT", "OpenAI", "Claude", "Anthropic", "Midjourney", "GitHub", "LinkedIn",
        "Duolingo", "Patreon", "Setapp", "CapCut", "Maxon", "Cinema 4D", "Envato Elements", "Motion Array",
        "Artlist", "Epidemic Sound", "Skillshare", "Domestika", "Calm", "Headspace", "Strava", "Talabat",
        "Careem", "Noon", "Deliveroo", "Etisalat", "e&", "du", "Virgin Mobile"
    ]

    private static let totalWords = ["grand total", "total due", "amount due", "total amount", "total paid",
                                     "amount paid", "you paid", "total", "amount", "charged", "paid", "price"]

    private static let notNames = ["tax invoice", "invoice", "receipt", "order", "bill to", "thank you", "welcome",
                                   "date", "time", "tel", "phone", "trn", "vat", "cashier", "table", "subtotal"]

    static func readWithRules(_ text: String, forSubscription: Bool) -> ReadResult {
        var result = ReadResult()
        let lower = text.lowercased()

        // A bank alert: the existing reader knows its wording.
        if let payment = BankAlertParser.parse(text) {
            result.amount = payment.amount
            result.note = payment.note
            if !payment.merchant.isEmpty { result.name = payment.merchant }
        }

        if result.amount == nil, let found = totalAmount(in: text) {
            result.amount = found.amount
            result.note = found.note
        }

        // A name the app recognises beats a guess.
        if let known = knownNames.first(where: { lower.contains($0.lowercased()) }) {
            result.name = known
        } else if result.name == nil {
            result.name = firstNameLine(in: text)
        }

        result.cycle = cycle(in: lower)

        let dates = datesWithContext(in: text)
        let renewWords = ["renew", "next billing", "next payment", "next charge", "billed on", "until", "expires", "valid till"]
        if forSubscription, let renewal = dates.first(where: { pair in renewWords.contains { pair.context.contains($0) } }) {
            result.nextRenewal = renewal.date
        }
        let now = Date().addingTimeInterval(86_400)
        result.date = dates.map(\.date).first { $0 <= now }
        return result
    }

    /// The amount next to "Total", "Amount due" and similar; otherwise the first amount with a currency.
    private static func totalAmount(in text: String) -> (amount: Double, note: String)? {
        let lines = text.components(separatedBy: .newlines)
        for word in totalWords {
            for (index, line) in lines.enumerated() where line.lowercased().contains(word) {
                if line.lowercased().contains("subtotal") && word == "total" { continue }
                let candidates = [line] + (index + 1 < lines.count ? [lines[index + 1]] : [])
                for candidate in candidates {
                    if let found = money(in: candidate) { return found }
                }
            }
        }
        return money(in: text)
    }

    /// "AED 52.00", "52.00 AED", "Dhs 52", "$9.99", "USD 34.65", or a plain "52.00".
    private static func money(in text: String) -> (amount: Double, note: String)? {
        let cleaned = text.replacingOccurrences(of: "Dhs.", with: "AED ", options: .caseInsensitive)
            .replacingOccurrences(of: "Dhs", with: "AED ", options: .caseInsensitive)
            .replacingOccurrences(of: "د.إ", with: "AED ")
            .replacingOccurrences(of: "$", with: "USD ")
        if let found = BankAlertParser.firstMoney(in: cleaned) {
            return convert(found.amount, currency: found.currency)
        }
        let after = #"([0-9][0-9,]*(?:\.[0-9]{1,2})?)\s?(AED|USD|EUR|GBP|SAR)\b"#
        if let regex = try? NSRegularExpression(pattern: after, options: [.caseInsensitive]),
           let match = regex.firstMatch(in: cleaned, range: NSRange(cleaned.startIndex..., in: cleaned)),
           let numberRange = Range(match.range(at: 1), in: cleaned),
           let codeRange = Range(match.range(at: 2), in: cleaned),
           let value = Double(cleaned[numberRange].replacingOccurrences(of: ",", with: "")) {
            return convert(value, currency: cleaned[codeRange].uppercased())
        }
        let plain = #"\b([0-9]{1,3}(?:,[0-9]{3})*\.[0-9]{2}|[0-9]+\.[0-9]{2})\b"#
        if let regex = try? NSRegularExpression(pattern: plain),
           let match = regex.firstMatch(in: cleaned, range: NSRange(cleaned.startIndex..., in: cleaned)),
           let range = Range(match.range(at: 1), in: cleaned),
           let value = Double(cleaned[range].replacingOccurrences(of: ",", with: "")), value > 0 {
            return (value, "")
        }
        return nil
    }

    private static func convert(_ amount: Double, currency: String) -> (amount: Double, note: String) {
        switch currency {
        case "AED": return (amount, "")
        case "USD":
            let aed = (amount * BankAlertParser.usdToAED * 100).rounded() / 100
            return (aed, "USD \(Money.plain(amount)) at \(BankAlertParser.usdToAED); the bank may add a fee")
        default:
            return (amount, "\(currency) \(Money.plain(amount)), check the AED amount on your statement")
        }
    }

    private static func cycle(in lower: String) -> BillingCycle? {
        if ["yearly", "annual", "per year", "/yr", "/year", "a year", "12 months", "1 year"].contains(where: { lower.contains($0) }) {
            return .yearly
        }
        if ["quarterly", "every 3 months", "3 months"].contains(where: { lower.contains($0) }) { return .quarterly }
        if ["weekly", "per week", "/week", "every week"].contains(where: { lower.contains($0) }) { return .weekly }
        if ["monthly", "per month", "/mo", "/month", "a month", "every month"].contains(where: { lower.contains($0) }) {
            return .monthly
        }
        return nil
    }

    /// The first line that looks like a shop or company name (receipts usually start with it).
    private static func firstNameLine(in text: String) -> String? {
        for line in text.components(separatedBy: .newlines).prefix(6) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            let lower = trimmed.lowercased()
            guard trimmed.count >= 3, trimmed.count <= 40,
                  trimmed.rangeOfCharacter(from: .letters) != nil,
                  !notNames.contains(where: { lower.hasPrefix($0) }),
                  money(in: trimmed) == nil else { continue }
            let digits = trimmed.filter(\.isNumber).count
            if digits > trimmed.count / 3 { continue }
            return BankAlertParser.tidy(trimmed)
        }
        return nil
    }

    /// Every date in the text with the words just before it.
    private static func datesWithContext(in text: String) -> [(date: Date, context: String)] {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue) else { return [] }
        let range = NSRange(text.startIndex..., in: text)
        return detector.matches(in: text, range: range).compactMap { match -> (date: Date, context: String)? in
            guard let date = match.date, let swiftRange = Range(match.range, in: text) else { return nil }
            let start = text.index(swiftRange.lowerBound, offsetBy: -40, limitedBy: text.startIndex) ?? text.startIndex
            return (date, text[start..<swiftRange.lowerBound].lowercased())
        }
    }

    // MARK: Apple Intelligence

    private static func readWithModel(_ text: String, forSubscription: Bool) async -> ReadResult? {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            guard case .available = SystemLanguageModel.default.availability else { return nil }
            let instructions = """
            You read a payment message, invoice or receipt and pull out its facts. \
            Use only what the text says; leave a field empty when the text doesn't say it. \
            The name is the shop, company or subscription, not the bank. The amount is the total paid.
            """
            let session = LanguageModelSession(instructions: instructions)
            do {
                let response = try await session.respond(to: String(text.prefix(4_000)), generating: ReadFields.self)
                let fields = response.content
                var out = ReadResult()
                let name = fields.name.trimmingCharacters(in: .whitespacesAndNewlines)
                if !name.isEmpty { out.name = name }
                let amount = Money.parse(fields.amount)
                if amount > 0 {
                    let currency = fields.currency.uppercased().trimmingCharacters(in: .whitespaces)
                    let converted = convert(amount, currency: currency.isEmpty ? "AED" : currency)
                    out.amount = converted.amount
                    out.note = converted.note
                }
                out.date = isoDate(fields.date)
                out.nextRenewal = forSubscription ? isoDate(fields.nextRenewal) : nil
                switch fields.cycle.lowercased() {
                case "weekly": out.cycle = .weekly
                case "monthly": out.cycle = .monthly
                case "quarterly": out.cycle = .quarterly
                case "yearly", "annual", "annually": out.cycle = .yearly
                default: break
                }
                return out
            } catch {
                return nil
            }
        }
        #endif
        return nil
    }

    private static func isoDate(_ text: String) -> Date? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 10 else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.date(from: String(trimmed.prefix(10)))
    }
}

#if canImport(FoundationModels)
@available(iOS 26.0, *)
@Generable
struct ReadFields {
    @Guide(description: "The shop, company or subscription name, or empty")
    var name: String
    @Guide(description: "The total amount paid, digits only like 52.00, or empty")
    var amount: String
    @Guide(description: "The currency code like AED or USD, or empty")
    var currency: String
    @Guide(description: "The date it was paid as YYYY-MM-DD, or empty")
    var date: String
    @Guide(description: "How often it is billed: weekly, monthly, quarterly, yearly, or empty")
    var cycle: String
    @Guide(description: "The next renewal or billing date as YYYY-MM-DD, or empty")
    var nextRenewal: String
}
#endif
