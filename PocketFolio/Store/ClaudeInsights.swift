import Foundation

/// The month written out as a short prompt for Claude.
/// Only item types and amounts go in: never store names, card details, balances or alert text,
/// and with "Leave out names" on, people's names are taken off items ("Sarah’s Allowance" → "Allowance").
/// Built once here so the Claude app (now) and the Claude API (later) send exactly the same thing.
enum ClaudeInsights {
    static func displayName(_ name: String, leaveOutNames: Bool) -> String {
        guard leaveOutNames else { return name }
        for separator in ["’s ", "'s "] {
            if let range = name.range(of: separator) {
                let rest = String(name[range.upperBound...]).trimmingCharacters(in: .whitespaces)
                if !rest.isEmpty { return rest.prefix(1).uppercased() + rest.dropFirst() }
            }
        }
        return name
    }

    static func prompt(month: BudgetMonth, months: [BudgetMonth], subscriptions: [SubscriptionItem],
                       leaveOutNames: Bool) -> String {
        let t = MonthTotals(month)
        var used: [String: Int] = [:]
        func label(_ item: MonthItem) -> String {
            let base = displayName(item.name, leaveOutNames: leaveOutNames)
            guard leaveOutNames else { return base }
            let count = (used[base] ?? 0) + 1
            used[base] = count
            return count == 1 ? base : "\(base) \(count)"
        }

        var lines: [String] = []
        lines.append("I keep a monthly family budget in AED. Below is \(Budget.title(for: month)) (\(Budget.rangeText(for: month))).")
        lines.append("Give me 3 short, practical insights: what went well, what to watch, and one change for next month. Use only these numbers.")
        lines.append("")
        lines.append("Income planned: \(Money.aed(t.income)) (received so far: \(Money.aed(t.incomeReceived)))")
        lines.append("Planned to go out: \(Money.aed(t.planned)). Out so far: \(Money.aed(t.spent)). Buffer in the plan: \(Money.aed(t.buffer)).")

        for group in ItemGroup.allCases {
            let items = month.items(in: group).filter { !($0.planItemID == nil && $0.name == "Untracked") }
            guard !items.isEmpty else { continue }
            lines.append("")
            lines.append("\(group.title): \(Money.aed(t.spentByGroup[group] ?? 0)) out of \(Money.aed(t.plannedByGroup[group] ?? 0)) planned")
            for item in items {
                switch item.kind.role {
                case .bill, .transfer:
                    lines.append("- \(label(item)): \(Money.aed(item.planned)) planned, \(item.isDone ? "paid \(Money.aed(item.spent))" : "not paid yet")")
                case .savings:
                    lines.append("- \(label(item)) (savings): \(Money.aed(item.planned)) planned, \(item.isDone ? "moved" : "not moved yet")")
                default:
                    lines.append("- \(label(item)): \(Money.aed(item.spent)) spent of \(Money.aed(item.planned))")
                }
            }
        }

        let untracked = BalanceEngine.untracked(in: month)
        if untracked > 0.5 {
            lines.append("")
            lines.append("Untracked (found by checking the bank balance): \(Money.aed(untracked))")
        }

        let active = subscriptions.filter(\.isActive)
        if !active.isEmpty {
            let monthly = active.reduce(0) { $0 + $1.monthlyCost }
            lines.append("Subscriptions: \(active.count) active, \(Money.aed(monthly)) a month in total")
        }

        let earlier = months.filter { $0.startDate < month.startDate }.sorted { $0.startDate > $1.startDate }.prefix(3)
        if !earlier.isEmpty {
            let history = earlier.reversed().map { m -> String in
                let mt = MonthTotals(m)
                return "\(Budget.shortTitle(for: m)): \(Money.aed(mt.spent)) out of \(Money.aed(mt.planned)) planned"
            }
            lines.append("")
            lines.append("Earlier months: " + history.joined(separator: "; "))
        }
        return lines.joined(separator: "\n")
    }
}
