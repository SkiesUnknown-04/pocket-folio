import Foundation
import SwiftData
import UserNotifications

/// What should be in the bank since the starting point, from what the app has tracked.
struct BalanceComparison {
    let baseline: BalanceCheck
    var incomeReceived: Double = 0
    var billsPaid: Double = 0
    var spendingLogged: Double = 0
    var movedToSavings: Double = 0

    var expected: Double {
        baseline.net + incomeReceived - billsPaid - spendingLogged - movedToSavings
    }
}

enum BalanceEngine {
    /// Within this many dirhams counts as matching.
    static let tolerance: Double = 5

    static func allChecks(_ context: ModelContext) -> [BalanceCheck] {
        let descriptor = FetchDescriptor<BalanceCheck>(sortBy: [SortDescriptor(\.date, order: .reverse)])
        return (try? context.fetch(descriptor)) ?? []
    }

    static func latestBaseline(_ context: ModelContext, excluding id: UUID? = nil) -> BalanceCheck? {
        allChecks(context).first { $0.isBaseline && $0.uid != id }
    }

    /// Everything tracked between the starting point and `until`.
    static func compare(since baseline: BalanceCheck, until: Date, context: ModelContext) -> BalanceComparison {
        var result = BalanceComparison(baseline: baseline)
        let start = baseline.date
        func inRange(_ date: Date?) -> Bool {
            guard let date else { return false }
            return date > start && date <= until
        }

        for month in Budget.allMonths(context) {
            for income in month.incomes ?? [] where income.received && inRange(income.receivedAt) {
                result.incomeReceived += income.amount
            }
            // Bills and savings ticked without a payment logged count at their planned amount.
            // Money sent to a pocket leaves the current account at its planned amount.
            // Part of a pocket's money sent early (a split) left the account when it was sent.
            for item in month.items ?? [] where item.kind.isPocket && item.sentPart > 0.004 && inRange(item.sentPartAt) {
                result.billsPaid += min(item.sentPart, item.planned)
            }
            for item in month.items ?? [] where item.isDone && inRange(item.paidAt) {
                if item.kind.isPocket {
                    result.billsPaid += max(item.planned - item.sentPart, 0)
                } else if item.kind.isOneOff && item.logged == 0 {
                    if item.kind == .savings {
                        result.movedToSavings += item.planned
                    } else {
                        result.billsPaid += item.planned
                    }
                }
            }
        }

        let expenses = (try? context.fetch(FetchDescriptor<Expense>())) ?? []
        for expense in expenses where inRange(expense.date) {
            guard let kind = expense.item?.kind else {
                result.spendingLogged += expense.amount
                continue
            }
            // Pocket spending comes out of the pocket's own account, not this one.
            if kind.isPocket { continue }
            switch kind.role {
            case .bill, .transfer: result.billsPaid += expense.amount
            case .savings: result.movedToSavings += expense.amount
            default: result.spendingLogged += expense.amount
            }
        }
        return result
    }

    /// The month's "Untracked" item, made the first time it's needed.
    static func untrackedItem(in month: BudgetMonth, context: ModelContext) -> MonthItem {
        if let item = month.sortedItems.first(where: { $0.planItemID == nil && $0.name == "Untracked" }) {
            return item
        }
        let item = MonthItem(name: "Untracked", group: .separate, kind: .limit, planned: 0, order: 10_000, planItemID: nil)
        context.insert(item)
        item.month = month
        return item
    }

    /// Money that went out without being logged, as one payment in "Untracked".
    /// Dated just before the check so the next check doesn't count it again.
    static func logUntracked(_ amount: Double, before date: Date, context: ModelContext) {
        guard amount > 0.004 else { return }
        let month = Budget.ensureCurrentMonth(context)
        let expense = Expense(amount: amount, merchant: "Untracked", note: "From a balance check",
                              date: date.addingTimeInterval(-1), source: "untracked")
        context.insert(expense)
        expense.item = untrackedItem(in: month, context: context)
        try? context.save()
    }

    /// Spreads the gap across items; whatever is left goes to Untracked.
    static func logSplit(_ parts: [(MonthItem, Double)], total: Double, before date: Date, context: ModelContext) {
        var assigned = 0.0
        for (item, amount) in parts where amount > 0.004 {
            let expense = Expense(amount: amount, merchant: "Balance check", note: "Split from a balance check",
                                  date: date.addingTimeInterval(-1), source: "balanceCheck")
            context.insert(expense)
            expense.item = item
            assigned += amount
        }
        logUntracked(total - assigned, before: date, context: context)
        try? context.save()
    }

    /// Untracked spending recorded in a month.
    static func untracked(in month: BudgetMonth) -> Double {
        month.sortedItems.first { $0.planItemID == nil && $0.name == "Untracked" }?.logged ?? 0
    }
}

/// The Sunday money check, every Sunday at 10:00.
enum BalanceReminder {
    static let id = "balance-weekly"

    static func set(_ enabled: Bool) {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [id])
        guard enabled else { return }
        var when = DateComponents()
        when.weekday = 1
        when.hour = 10
        when.minute = 0
        let content = UNMutableNotificationContent()
        content.title = "Sunday money check"
        content.body = "About 3 minutes: sort a few payments and check your pockets."
        content.sound = .default
        center.add(UNNotificationRequest(identifier: id, content: content,
                                         trigger: UNCalendarNotificationTrigger(dateMatching: when, repeats: true)))
    }
}

/// Money that's genuinely free: what's in the bank now, plus income still to come this month,
/// minus everything this month still needs (unpaid bills, savings not moved, what's left in budgets).
struct SafeToSpend {
    let check: BalanceCheck
    let sinceCheck: BalanceComparison
    var incomeExpected: Double = 0
    var billsDue: Double = 0
    var savingsDue: Double = 0
    var budgetsLeft: Double = 0

    /// The latest check, moved on by everything tracked since.
    var bankNow: Double { sinceCheck.expected }
    var paidSinceCheck: Double { sinceCheck.billsPaid + sinceCheck.spendingLogged + sinceCheck.movedToSavings }
    var stillDue: Double { billsDue + savingsDue + budgetsLeft }
    var amount: Double { bankNow + incomeExpected - stillDue }

    static func compute(month: BudgetMonth, latest: BalanceCheck, context: ModelContext, now: Date = Date()) -> SafeToSpend {
        var result = SafeToSpend(check: latest,
                                 sinceCheck: BalanceEngine.compare(since: latest, until: now, context: context))
        for item in month.items ?? [] {
            // Left out this month: nothing is still due for it.
            if item.skipped && !item.isDone && item.kind.isSent { continue }
            switch item.kind.role {
            case .bill, .transfer:
                if !item.isDone { result.billsDue += max(item.planned - item.logged, 0) }
            case .savings:
                if !item.isDone { result.savingsDue += max(item.planned - item.logged, 0) }
            case .pocket:
                result.billsDue += item.toSend
            default:
                result.budgetsLeft += max(item.planned - item.spent, 0)
            }
        }
        for income in month.incomes ?? [] where !income.received {
            result.incomeExpected += income.amount
        }
        return result
    }
}
