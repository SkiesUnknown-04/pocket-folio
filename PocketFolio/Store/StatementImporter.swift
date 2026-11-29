import Foundation
import SwiftData

/// Reads payments out of a bank statement saved as CSV (or tab-separated text).
/// Works out the date, description and amount columns from the header row.
enum StatementImporter {
    struct Row: Identifiable {
        let id = UUID()
        let date: Date
        let description: String
        let amount: Double
        var isDuplicate = false
    }

    enum Failure: Error {
        case noHeader
        case noRows
    }

    static func parse(_ text: String) throws -> [Row] {
        let lines = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        guard !lines.isEmpty else { throw Failure.noRows }

        let delimiter = detectDelimiter(lines.prefix(15))
        let table = lines.map { split($0, by: delimiter) }

        // The header is the first row that names a date column and an amount column.
        guard let headerIndex = table.prefix(30).firstIndex(where: { row in
            let cells = row.map { $0.lowercased() }
            return cells.contains { $0.contains("date") }
                && cells.contains { $0.contains("amount") || $0.contains("debit") || $0.contains("withdraw") }
        }) else { throw Failure.noHeader }

        let header = table[headerIndex].map { $0.lowercased().trimmingCharacters(in: .whitespaces) }
        let dateColumn = header.firstIndex { $0.contains("transaction date") || $0.contains("txn date") || $0.contains("posting date") }
            ?? header.firstIndex { $0.contains("date") && !$0.contains("value") }
            ?? header.firstIndex { $0.contains("date") }
        let descriptionWords = ["description", "narration", "details", "particulars", "merchant", "remarks", "transaction"]
        let descriptionColumn = header.indices.first { index in
            index != dateColumn && descriptionWords.contains { header[index].contains($0) }
        }
        let debitColumn = header.firstIndex { $0.contains("debit") || $0.contains("withdraw") || $0.contains("money out") || $0.contains("paid out") }
        let amountColumn = header.firstIndex { $0.contains("amount") && !$0.contains("balance") }

        guard let dateColumn, debitColumn != nil || amountColumn != nil else { throw Failure.noHeader }

        var rows: [Row] = []
        var signed: [(Date, String, Double)] = []
        for cells in table.dropFirst(headerIndex + 1) {
            guard dateColumn < cells.count, let date = parseDate(cells[dateColumn]) else { continue }
            let description = descriptionColumn.flatMap { $0 < cells.count ? cells[$0] : nil }?
                .trimmingCharacters(in: .whitespaces) ?? ""
            if let debitColumn {
                guard debitColumn < cells.count, let value = parseAmount(cells[debitColumn]), abs(value) > 0 else { continue }
                rows.append(Row(date: date, description: description, amount: abs(value)))
            } else if let amountColumn, amountColumn < cells.count, let value = parseAmount(cells[amountColumn]), value != 0 {
                signed.append((date, description, value))
            }
        }

        // One amount column: spending is the negative side when there is one.
        if !signed.isEmpty {
            let hasNegatives = signed.contains { $0.2 < 0 }
            for (date, description, value) in signed where !hasNegatives || value < 0 {
                rows.append(Row(date: date, description: description, amount: abs(value)))
            }
        }

        guard !rows.isEmpty else { throw Failure.noRows }
        return rows.sorted { $0.date > $1.date }
    }

    /// Marks rows already in the app (same amount within a day).
    static func markDuplicates(_ rows: [Row], context: ModelContext) -> [Row] {
        rows.map { row in
            var copy = row
            copy.isDuplicate = Budget.likelyDuplicate(amount: row.amount, date: row.date, within: 36 * 3_600, context: context) != nil
            return copy
        }
    }

    static func importRows(_ rows: [Row], context: ModelContext) -> Int {
        var added = 0
        for row in rows where !row.isDuplicate {
            if Budget.logPayment(amount: row.amount, merchant: row.description, card: "", date: row.date,
                                 source: "statement", context: context) != nil {
                added += 1
            }
        }
        return added
    }

    // MARK: Helpers

    private static func detectDelimiter(_ lines: ArraySlice<String>) -> Character {
        let candidates: [Character] = [",", ";", "\t", "|"]
        return candidates.max { a, b in
            lines.reduce(0) { $0 + $1.filter { $0 == a }.count } < lines.reduce(0) { $0 + $1.filter { $0 == b }.count }
        } ?? ","
    }

    /// Splits one line, keeping delimiters inside quotes.
    private static func split(_ line: String, by delimiter: Character) -> [String] {
        var cells: [String] = []
        var current = ""
        var inQuotes = false
        var previous: Character?
        for ch in line {
            if ch == "\"" {
                if inQuotes && previous == "\"" {
                    current.append("\"")
                    previous = nil
                    continue
                }
                inQuotes.toggle()
            } else if ch == delimiter && !inQuotes {
                cells.append(current.trimmingCharacters(in: .whitespaces))
                current = ""
            } else {
                current.append(ch)
            }
            previous = ch
        }
        cells.append(current.trimmingCharacters(in: .whitespaces))
        return cells
    }

    private static let dateFormats = [
        "dd/MM/yyyy", "d/M/yyyy", "dd-MM-yyyy", "d-M-yyyy", "yyyy-MM-dd", "dd.MM.yyyy",
        "dd MMM yyyy", "d MMM yyyy", "dd-MMM-yyyy", "d-MMM-yyyy", "dd MMM yy", "dd-MMM-yy",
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
        // Drop a time part ("12/11/2026 14:05").
        var candidates = [trimmed]
        if let space = trimmed.firstIndex(of: " "), trimmed[space...].contains(":") {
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
        let upper = text.uppercased()
        if upper.hasSuffix("DR") { negative = true }
        if text.hasPrefix("-") || text.hasPrefix("−") { negative = true }
        let digits = text.filter { $0.isNumber || $0 == "." }
        guard !digits.isEmpty, let value = Double(digits) else { return nil }
        return negative ? -value : value
    }
}
