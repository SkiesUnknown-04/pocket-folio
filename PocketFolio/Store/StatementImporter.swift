import Foundation
import SwiftData

/// Reads payments out of a bank statement saved as CSV (or tab-separated text).
///
/// Built around the Emirates NBD account statement layout:
///   Date | Details | Description | Amount | Currency | Balance | Debit/Credit | Status
/// with a few lines above the header. Other layouts with a date column and either a
/// debit column or an amount column (with a Debit/Credit column or signed amounts) work too.
enum StatementImporter {
    struct Row: Identifiable {
        let id = UUID()
        let date: Date
        let description: String
        let amount: Double
        var note: String = ""
        var isDuplicate = false
        var include = true
    }

    struct Result {
        var rows: [Row] = []
        var skippedCredits = 0
        var skippedFailed = 0
        var skippedCardBills = 0
        var skippedForeign = 0
    }

    enum Failure: Error {
        case noHeader
        case noRows
    }

    static func parse(_ text: String) throws -> Result {
        let table = csvRows(text)
        guard !table.isEmpty else { throw Failure.noRows }

        // The header is the first row that names a date column and an amount or debit column.
        guard let headerIndex = table.prefix(40).firstIndex(where: { row in
            let cells = row.map { $0.lowercased() }
            return cells.contains { $0.contains("date") }
                && cells.contains { $0.contains("amount") || $0.contains("debit") || $0.contains("withdraw") }
        }) else { throw Failure.noHeader }

        let header = table[headerIndex].map { $0.lowercased().trimmingCharacters(in: .whitespaces) }
        func column(_ test: (String) -> Bool) -> Int? { header.firstIndex(where: test) }

        let dateColumn = column { $0.contains("transaction date") || $0.contains("txn date") || $0.contains("posting date") }
            ?? column { $0.contains("date") && !$0.contains("value") }
            ?? column { $0.contains("date") }
        // A Debit/Credit (or Dr/Cr, Type) column says which way the money went.
        let typeColumn = column { ($0.contains("debit") && $0.contains("credit")) || $0 == "dr/cr" || $0 == "cr/dr" || $0 == "type" }
        let debitColumn = column { ($0.contains("debit") || $0.contains("withdraw") || $0.contains("money out")) && !$0.contains("credit") }
        let amountColumn = column { $0.contains("amount") && !$0.contains("balance") }
        let statusColumn = column { $0.contains("status") }
        let currencyColumn = column { $0.contains("currency") || $0 == "ccy" }
        // Where the store or person is named, best first.
        let nameColumns = ["merchant", "details", "beneficiary", "narration", "description", "particulars", "remarks"]
            .compactMap { word in column { $0.contains(word) } }

        guard let dateColumn, debitColumn != nil || amountColumn != nil else { throw Failure.noHeader }

        var result = Result()
        var signed: [Row] = []

        for cells in table.dropFirst(headerIndex + 1) {
            func cell(_ index: Int?) -> String {
                guard let index, index < cells.count else { return "" }
                return cells[index].trimmingCharacters(in: .whitespacesAndNewlines)
            }
            guard let date = parseDate(cell(dateColumn)) else { continue }

            let status = cell(statusColumn).lowercased()
            if ["fail", "declin", "reject", "revers", "cancel"].contains(where: { status.contains($0) }) {
                result.skippedFailed += 1
                continue
            }

            let allText = cells.joined(separator: " ").lowercased()
            // Paying the credit card bill from the account: the card's purchases are already counted.
            if allText.contains("cc no") || allText.contains("credit card payment") || allText.contains("card payment") {
                result.skippedCardBills += 1
                continue
            }

            var value: Double
            if let debitColumn {
                guard let v = parseAmount(cell(debitColumn)), abs(v) > 0 else { continue }
                value = abs(v)
            } else {
                guard let v = parseAmount(cell(amountColumn)), v != 0 else { continue }
                value = v
            }

            var note = ""
            let currency = cell(currencyColumn).uppercased()
            if !currency.isEmpty && currency != "AED" {
                if currency == "USD" {
                    note = "USD \(Money.plain(abs(value))) at \(BankAlertParser.usdToAED)"
                    value = (value * BankAlertParser.usdToAED * 100).rounded() / 100
                } else {
                    result.skippedForeign += 1
                    continue
                }
            }

            let name = nameColumns.lazy.map { cleanName(cell($0)) }.first { !$0.isEmpty } ?? ""

            if debitColumn == nil, typeColumn != nil {
                let type = cell(typeColumn).lowercased()
                if type.contains("credit") || type == "cr" {
                    result.skippedCredits += 1
                    continue
                }
                guard type.contains("debit") || type == "dr" else { continue }
                result.rows.append(Row(date: date, description: name, amount: abs(value), note: note))
            } else if debitColumn != nil {
                result.rows.append(Row(date: date, description: name, amount: abs(value), note: note))
            } else {
                signed.append(Row(date: date, description: name, amount: value, note: note))
            }
        }

        // One signed amount column: spending is the negative side when there is one.
        if !signed.isEmpty {
            let hasNegatives = signed.contains { $0.amount < 0 }
            for row in signed {
                if hasNegatives && row.amount > 0 {
                    result.skippedCredits += 1
                } else {
                    result.rows.append(Row(date: row.date, description: row.description, amount: abs(row.amount), note: row.note))
                }
            }
        }

        guard !result.rows.isEmpty else { throw Failure.noRows }
        result.rows.sort { $0.date > $1.date }
        return result
    }

    /// Marks rows already in the app (same amount within a day and a half) and leaves them out.
    static func markDuplicates(_ rows: [Row], context: ModelContext) -> [Row] {
        rows.map { row in
            var copy = row
            copy.isDuplicate = Budget.likelyDuplicate(amount: row.amount, date: row.date, within: 36 * 3_600, context: context) != nil
            copy.include = !copy.isDuplicate
            return copy
        }
    }

    static func importRows(_ rows: [Row], context: ModelContext) -> Int {
        var added = 0
        for row in rows where row.include {
            if Budget.logPayment(amount: row.amount, merchant: row.description, card: "", date: row.date,
                                 source: "statement", context: context, note: row.note) != nil {
                added += 1
            }
        }
        return added
    }

    // MARK: Helpers

    /// Drops reference numbers and masked card or account numbers, keeping the readable words.
    static func cleanName(_ raw: String) -> String {
        let pieces: [String] = raw.components(separatedBy: .whitespacesAndNewlines)
        let words: [String] = pieces.filter { word in
            let digits = word.filter { $0.isNumber }.count
            return !word.isEmpty && !word.contains("*") && digits < 5 && !(word.count >= 10 && digits >= 3)
        }
        let joined: String = words.joined(separator: " ")
            .trimmingCharacters(in: CharacterSet.punctuationCharacters.union(CharacterSet.whitespaces))
        return BankAlertParser.tidy(String(joined.prefix(60)))
    }

    /// Splits CSV text into rows, keeping delimiters and line breaks inside quotes.
    static func csvRows(_ text: String) -> [[String]] {
        let normalised = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        let sample = normalised.prefix(4_000)
        let candidates: [Character] = [",", ";", "\t", "|"]
        let delimiter: Character = candidates.max { a, b in
            sample.filter { $0 == a }.count < sample.filter { $0 == b }.count
        } ?? ","

        var rows: [[String]] = []
        var row: [String] = []
        var cell = ""
        var inQuotes = false
        var chars = Array(normalised)
        if chars.first == "\u{FEFF}" { chars.removeFirst() }
        var i = 0
        while i < chars.count {
            let ch = chars[i]
            if inQuotes {
                if ch == "\"" {
                    if i + 1 < chars.count && chars[i + 1] == "\"" {
                        cell.append("\"")
                        i += 1
                    } else {
                        inQuotes = false
                    }
                } else {
                    cell.append(ch)
                }
            } else if ch == "\"" {
                inQuotes = true
            } else if ch == delimiter {
                row.append(cell)
                cell = ""
            } else if ch == "\n" {
                row.append(cell)
                if row.contains(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) { rows.append(row) }
                row = []
                cell = ""
            } else {
                cell.append(ch)
            }
            i += 1
        }
        row.append(cell)
        if row.contains(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) { rows.append(row) }
        return rows
    }

    private static let dateFormats = [
        "dd MMM yyyy", "d MMM yyyy", "dd-MMM-yyyy", "d-MMM-yyyy", "dd MMM yy", "dd-MMM-yy",
        "dd/MM/yyyy", "d/M/yyyy", "dd-MM-yyyy", "d-M-yyyy", "yyyy-MM-dd", "dd.MM.yyyy",
        "dd/MM/yy", "d/M/yy", "MMM d, yyyy", "yyyy/MM/dd"
    ]

    private static let formatters: [DateFormatter] = dateFormats.map { format in
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        f.dateFormat = format
        f.isLenient = false
        return f
    }

    static func parseDate(_ raw: String) -> Date? {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        var candidates = [trimmed]
        // Drop a time part ("29 Nov 2026 14:05", "2026-11-29T14:05").
        if trimmed.contains(":"), let space = trimmed.lastIndex(of: " ") {
            candidates.append(String(trimmed[..<space]))
        }
        if trimmed.count > 10, trimmed.contains("T") {
            candidates.append(String(trimmed.prefix(10)))
        }
        for candidate in candidates {
            for formatter in formatters {
                if let date = formatter.date(from: candidate) { return date }
            }
        }
        return nil
    }

    static func parseAmount(_ raw: String) -> Double? {
        var text = raw.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return nil }
        var negative = false
        if text.hasPrefix("(") && text.hasSuffix(")") {
            negative = true
            text = String(text.dropFirst().dropLast())
        }
        if text.uppercased().hasSuffix("DR") { negative = true }
        if text.hasPrefix("-") || text.hasPrefix("−") { negative = true }
        let digits = text.filter { $0.isNumber || $0 == "." }
        guard !digits.isEmpty, let value = Double(digits) else { return nil }
        return negative ? -value : value
    }
}
