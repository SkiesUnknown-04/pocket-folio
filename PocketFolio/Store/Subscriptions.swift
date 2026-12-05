import Foundation
import SwiftData
import UserNotifications

enum Subscriptions {
    /// The plan item subscriptions are paid from: the first one named Cyber or Subscriptions.
    static func isSubscriptionsName(_ name: String) -> Bool {
        name.localizedCaseInsensitiveContains("cyber") || name.localizedCaseInsensitiveContains("subscription")
    }

    static func planItem(in plan: [PlanItem]) -> PlanItem? {
        plan.first { isSubscriptionsName($0.name) }
    }

    // MARK: Where it's paid from

    /// The Cyber pocket in a month.
    static func cyberItem(in month: BudgetMonth) -> MonthItem? {
        let items = month.sortedItems
        return items.first { $0.kind.isPocket && isSubscriptionsName($0.name) } ?? items.first { isSubscriptionsName($0.name) }
    }

    /// The pocket or limit a subscription's payments go to: its own choice, otherwise Cyber.
    static func monthItem(for sub: SubscriptionItem, in month: BudgetMonth) -> MonthItem? {
        if let id = sub.payFromID, let hit = (month.items ?? []).first(where: { $0.planItemID == id }) { return hit }
        return cyberItem(in: month)
    }

    // MARK: Dates

    static func daysUntil(_ sub: SubscriptionItem, now: Date = Date()) -> Int {
        let cal = Budget.calendar
        return cal.dateComponents([.day], from: cal.startOfDay(for: now), to: cal.startOfDay(for: sub.nextRenewal)).day ?? 0
    }

    /// Due today or earlier, and not dealt with yet.
    static func isDue(_ sub: SubscriptionItem, now: Date = Date()) -> Bool {
        sub.isActive && daysUntil(sub, now: now) <= 0
    }

    /// Renewing within a week and not decided yet: keep it or cancel it?
    static func needsDecision(_ sub: SubscriptionItem, now: Date = Date()) -> Bool {
        let days = daysUntil(sub, now: now)
        return sub.isActive && sub.failedAt == nil && days >= 1 && days <= 7 && sub.keptFor != sub.nextRenewal
    }

    /// Moves the renewal on to the next one after today.
    static func advance(_ sub: SubscriptionItem, now: Date = Date()) {
        let cal = Budget.calendar
        let today = cal.startOfDay(for: now)
        var next = sub.nextRenewal
        var steps = 0
        repeat {
            next = cal.date(byAdding: sub.cycle.component, value: sub.cycle.step, to: next)
                ?? next.addingTimeInterval(30 * 86_400)
            steps += 1
        } while next <= today && steps < 600
        sub.nextRenewal = next
    }

    /// Kept for backups made before renewals waited to be marked: moves passed dates on.
    static func rollForward(_ subscriptions: [SubscriptionItem], now: Date = Date()) {
        let today = Budget.calendar.startOfDay(for: now)
        for sub in subscriptions where sub.nextRenewal < today { advance(sub, now: now) }
    }

    // MARK: Paid, skipped, cancelled

    /// Marks this renewal paid. The money comes out of its pocket (which can go below zero:
    /// that's what needs paying back). Pass the bank's own payment to use it instead of adding one.
    @discardableResult
    static func markPaid(_ sub: SubscriptionItem, amount: Double? = nil, linking expense: Expense? = nil,
                         context: ModelContext) -> [UndoStep] {
        var steps: [UndoStep] = [.restoreSubscription(SubSnapshot(sub))]
        let paid = amount ?? sub.price
        let now = Date()
        let month = Budget.month(containing: expense?.date ?? now, in: context) ?? Budget.ensureCurrentMonth(context)
        let item = monthItem(for: sub, in: month)
        if let expense {
            if expense.item == nil, let item { expense.item = item }
            sub.lastExpenseUID = nil
        } else {
            let added = Expense(amount: paid, merchant: sub.name, note: "Subscription", date: now, source: "manual")
            context.insert(added)
            added.item = item
            sub.lastExpenseUID = added.uid
            steps.append(.deleteExpense(added.uid))
        }
        sub.lastPaidAt = expense?.date ?? now
        sub.lastPaidAmount = paid
        sub.failedAt = nil
        sub.keptFor = nil
        advance(sub, now: now)
        return steps
    }

    /// Not paying this time (a free month, paused): just moves on to the next renewal.
    static func skip(_ sub: SubscriptionItem) -> [UndoStep] {
        let steps: [UndoStep] = [.restoreSubscription(SubSnapshot(sub))]
        sub.failedAt = nil
        sub.keptFor = nil
        advance(sub)
        return steps
    }

    static func setActive(_ sub: SubscriptionItem, _ active: Bool) -> [UndoStep] {
        let steps: [UndoStep] = [.restoreSubscription(SubSnapshot(sub))]
        sub.isActive = active
        sub.cancelledAt = active ? nil : Date()
        sub.failedAt = nil
        if active, daysUntil(sub) < 0 { advance(sub) }
        return steps
    }

    static func keep(_ sub: SubscriptionItem) -> [UndoStep] {
        let steps: [UndoStep] = [.restoreSubscription(SubSnapshot(sub))]
        sub.keptFor = sub.nextRenewal
        return steps
    }

    static func setFailed(_ sub: SubscriptionItem, _ failed: Bool) -> [UndoStep] {
        let steps: [UndoStep] = [.restoreSubscription(SubSnapshot(sub))]
        sub.failedAt = failed ? Date() : nil
        return steps
    }

    // MARK: Saving up for yearly ones

    /// What's counted as kept so far for a yearly or 3-monthly renewal: a month's share for each month since the last one.
    static func reserve(_ sub: SubscriptionItem, now: Date = Date()) -> Double {
        guard sub.isActive, sub.saveUpMonthly, sub.cycle == .yearly || sub.cycle == .quarterly else { return 0 }
        let start = sub.lastPaidAt ?? sub.createdAt
        let months = (Budget.calendar.dateComponents([.month], from: start, to: now).month ?? 0) + 1
        return min(sub.price, sub.monthlyCost * Double(max(months, 0)))
    }

    // MARK: Matching the bank's payments

    private static func letters(_ text: String) -> String {
        text.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    /// The active subscription a payment is for: the name fits and the amount is close.
    static func match(merchant: String, amount: Double, in subscriptions: [SubscriptionItem]) -> SubscriptionItem? {
        let shop = letters(merchant)
        guard shop.count >= 3 else { return nil }
        return subscriptions.first { sub in
            guard sub.isActive else { return false }
            let name = letters(sub.name)
            let firstWord = letters(sub.name.components(separatedBy: " ").first ?? "")
            let nameFits = (name.count >= 4 && (shop.contains(name) || name.contains(shop)))
                || (firstWord.count >= 5 && shop.contains(firstWord))
            return nameFits && abs(amount - sub.price) <= max(2, sub.price * 0.12)
        }
    }

    /// A payment from a bank alert, Apple Pay or a statement: when it's a renewal, its subscription is ticked as paid.
    static func autoMark(_ expense: Expense, context: ModelContext) {
        let all = (try? context.fetch(FetchDescriptor<SubscriptionItem>())) ?? []
        guard let sub = match(merchant: expense.merchant, amount: expense.amount, in: all) else { return }
        // Already marked by hand a few days either side: the bank's payment replaces the one "Paid" added.
        if let paidAt = sub.lastPaidAt, abs(paidAt.timeIntervalSince(expense.date)) < 5 * 86_400 {
            if let id = sub.lastExpenseUID {
                let old = (try? context.fetch(FetchDescriptor<Expense>())) ?? []
                if let manual = old.first(where: { $0.uid == id }) {
                    if expense.item == nil { expense.item = manual.item }
                    context.delete(manual)
                }
                sub.lastExpenseUID = nil
                sub.lastPaidAmount = expense.amount
            }
            return
        }
        guard abs(sub.nextRenewal.timeIntervalSince(expense.date)) <= 10 * 86_400 else { return }
        let steps = markPaid(sub, amount: expense.amount, linking: expense, context: context)
        History.record("\(sub.name) renewed, marked paid", icon: "checkmark.circle", steps: steps,
                       context: context, showBar: false)
    }

    /// Active subscriptions renewing within `days` days.
    static func upcoming(_ subscriptions: [SubscriptionItem], within days: Int, now: Date = Date()) -> [SubscriptionItem] {
        let cal = Budget.calendar
        let today = cal.startOfDay(for: now)
        guard let limit = cal.date(byAdding: .day, value: days + 1, to: today) else { return [] }
        return subscriptions
            .filter { $0.isActive && $0.nextRenewal >= today && $0.nextRenewal < limit }
            .sorted { $0.nextRenewal < $1.nextRenewal }
    }
}

/// Local notifications before each renewal, at 10:00.
enum RenewalReminders {
    private struct Entry {
        let id: String
        let name: String
        let price: Double
        let date: Date
        let decided: Bool
    }

    static func requestPermission(_ done: @escaping (Bool) -> Void) {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { granted, _ in
            DispatchQueue.main.async { done(granted) }
        }
    }

    /// Replaces every scheduled renewal reminder. Pass `enabled: false` to remove them all.
    /// Two for each renewal: "keep or cancel?" three days before, and a nudge the day before.
    static func reschedule(_ subscriptions: [SubscriptionItem], enabled: Bool) {
        let entries = subscriptions.filter(\.isActive).map {
            Entry(id: $0.uid.uuidString, name: $0.name, price: $0.price, date: $0.nextRenewal,
                  decided: $0.keptFor == $0.nextRenewal)
        }
        let center = UNUserNotificationCenter.current()
        center.getPendingNotificationRequests { requests in
            let old = requests.map(\.identifier).filter { $0.hasPrefix("renewal-") }
            center.removePendingNotificationRequests(withIdentifiers: old)
            guard enabled else { return }
            let cal = Budget.calendar
            for entry in entries {
                for daysBefore in [3, 1] {
                    if daysBefore == 3 && entry.decided { continue }
                    guard let day = cal.date(byAdding: .day, value: -daysBefore, to: entry.date) else { continue }
                    var comps = cal.dateComponents([.year, .month, .day], from: day)
                    comps.hour = 10
                    comps.minute = 0
                    guard let fire = cal.date(from: comps), fire > Date() else { continue }
                    let content = UNMutableNotificationContent()
                    if daysBefore == 3 {
                        content.title = "\(entry.name) renews in 3 days"
                        content.body = "\(Money.aed(entry.price)). Keep it or cancel it?"
                    } else {
                        content.title = "\(entry.name) renews tomorrow"
                        content.body = "\(Money.aed(entry.price)). Still using it?"
                    }
                    content.sound = .default
                    let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
                    center.add(UNNotificationRequest(identifier: "renewal-\(daysBefore)-\(entry.id)",
                                                     content: content, trigger: trigger))
                }
            }
        }
    }
}
