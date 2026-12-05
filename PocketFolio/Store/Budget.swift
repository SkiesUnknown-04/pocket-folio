import Foundation
import SwiftData

/// Settings kept in UserDefaults (read here, edited with @AppStorage in Settings).
enum Prefs {
    static let startDayKey = "monthStartDay"
    static let bufferWarnKey = "bufferWarnPercent"
    static let faceIDKey = "faceIDLock"
    static let seededKey = "seededPlan"
    static let remindRenewalsKey = "remindRenewals"
    static let bankAlertsKey = "bankAlerts"
    static let writtenReviewKey = "writtenReview"
    static let balanceReminderKey = "balanceReminder"
    static let leaveOutNamesKey = "claudeLeaveOutNames"
    static let todayPocketKey = "todayPocket"
    static let sortAllKey = "sortAllMyself"
    static let lastMoneyCheckKey = "lastMoneyCheck"
    /// "simple" (left to pay and the account), "detailed" (every number) or "calm" (one step at a time).
    /// A new key, so the simple look is what everyone starts on.
    static let monthStyleKey = "monthLook"
    static let showDoneKey = "monthShowDone"
    static let showSplitKey = "monthShowSplit"
    /// Sections folded on the detailed Month screen (ids, comma separated).
    static let foldedKey = "monthFolded"
    static let doneOpenKey = "monthDoneOpen"
    /// The big number on the detailed Month screen: 0 left to spend, 1 still to send, 2 no job yet.
    static let bigNumberKey = "monthBigNumber"

    /// The day each budget month starts on (1–28).
    static var startDay: Int {
        let value = UserDefaults.standard.integer(forKey: startDayKey)
        return (1...28).contains(value) ? value : 25
    }

    static var bufferWarnPercent: Double {
        let value = UserDefaults.standard.double(forKey: bufferWarnKey)
        return value > 0 ? value : 5
    }
}

enum PocketStore {
    static let container: ModelContainer = {
        let schema = Schema([
            PlanItem.self, IncomeSource.self, BudgetMonth.self, MonthItem.self,
            MonthIncome.self, Expense.self, MerchantRule.self, SubscriptionItem.self, BalanceCheck.self,
            BufferEntry.self, Slip.self, RecoveryPlan.self, WishItem.self, ActivityEntry.self, Move.self
        ])
        let config = ModelConfiguration(schema: schema, cloudKitDatabase: .none)
        do {
            return try ModelContainer(for: schema, configurations: [config])
        } catch {
            fatalError("Couldn't open the budget store: \(error)")
        }
    }()
}

/// Month logic: periods, creating months from the plan, sorting payments.
enum Budget {
    static var calendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .current
        return cal
    }

    // MARK: Periods

    /// The first day of the budget month that contains `date`.
    static func periodStart(containing date: Date, startDay: Int) -> Date {
        let cal = calendar
        let day = cal.component(.day, from: date)
        var comps = cal.dateComponents([.year, .month], from: date)
        comps.day = startDay
        guard var start = cal.date(from: comps) else { return cal.startOfDay(for: date) }
        if day < startDay {
            start = cal.date(byAdding: .month, value: -1, to: start) ?? start
        }
        return cal.startOfDay(for: start)
    }

    static func periodEnd(from start: Date) -> Date {
        calendar.date(byAdding: .month, value: 1, to: start) ?? start.addingTimeInterval(30 * 86_400)
    }

    /// Named after the calendar month most of its days fall in ("December 2026").
    static func title(for month: BudgetMonth) -> String {
        let middle = month.startDate.addingTimeInterval(15 * 86_400)
        return middle.formatted(.dateTime.month(.wide).year())
    }

    static func shortTitle(for month: BudgetMonth) -> String {
        let middle = month.startDate.addingTimeInterval(15 * 86_400)
        return middle.formatted(.dateTime.month(.abbreviated))
    }

    /// "25 Nov – 24 Dec"
    static func rangeText(for month: BudgetMonth) -> String {
        let last = month.endDate.addingTimeInterval(-1)
        let style = Date.FormatStyle.dateTime.day().month(.abbreviated)
        return "\(month.startDate.formatted(style)) – \(last.formatted(style))"
    }

    /// "Day 5 of 30", or nil when the month isn't the current one.
    static func dayText(for month: BudgetMonth, now: Date = Date()) -> String? {
        guard month.startDate <= now, now < month.endDate else { return nil }
        let cal = calendar
        let total = cal.dateComponents([.day], from: month.startDate, to: month.endDate).day ?? 30
        let today = (cal.dateComponents([.day], from: month.startDate, to: now).day ?? 0) + 1
        return "Day \(today) of \(total)"
    }

    // MARK: First launch

    /// Puts the budget's items in the plan, all at zero, the first time the app opens.
    static func seedIfNeeded(_ context: ModelContext) {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: Prefs.seededKey) else { return }
        let existing = (try? context.fetchCount(FetchDescriptor<PlanItem>())) ?? 0
        if existing == 0 {
            let items: [(String, ItemGroup, ItemKind)] = [
                ("Rent", .fixed, .bill),
                ("Internet & Phone", .fixed, .bill),
                ("Sarah’s Allowance", .fixed, .bill),
                ("Sarah’s Phone", .fixed, .bill),
                ("Loan Installment", .fixed, .bill),
                ("Abdo’s People", .fixed, .bill),
                ("Sro’s People", .fixed, .bill),
                ("Car Rent", .fixed, .bill),
                ("Car Costs (Fuel/Salik/Park/Fines)", .separate, .limit),
                ("Utility Bill", .fixed, .bill),
                ("Daily (to manager)", .fixed, .transfer),
                ("Cyber (subscriptions)", .pockets, .pocket),
                ("Future (Plus Saver) + Kids EarlySaver", .pockets, .savings),
                ("Outing / Lifestyle", .pockets, .pocket),
                ("Health", .separate, .limit),
                ("Judo class + fuel", .separate, .limit)
            ]
            for (index, entry) in items.enumerated() {
                let item = PlanItem(name: entry.0, group: entry.1, kind: entry.2, amount: 0, order: index)
                if entry.0.hasPrefix("Outing") { item.leftoverRaw = "buffer" }
                context.insert(item)
            }
        }
        let incomeCount = (try? context.fetchCount(FetchDescriptor<IncomeSource>())) ?? 0
        if incomeCount == 0 {
            context.insert(IncomeSource(name: "Main income", amount: 0, expectedDay: 25, order: 0))
            context.insert(IncomeSource(name: "Second income", amount: 0, expectedDay: 2, order: 1))
        }
        try? context.save()
        defaults.set(true, forKey: Prefs.seededKey)
    }

    /// Older versions had Spending, Tracked and Budget items. Turns them into pockets, transfers and limits:
    /// Daily becomes a send-and-done transfer, Outing a pocket, the rest of the budgets limits.
    /// Only touches items that still have an old kind, so it's safe to run every time the app opens.
    static func convertOldKinds(_ context: ModelContext) {
        func converted(_ kind: ItemKind, name: String) -> ItemKind? {
            switch kind {
            case .spending:
                return name.localizedCaseInsensitiveContains("daily") ? .transfer : .pocket
            case .budget, .tracked:
                if name == "Untracked" { return .limit }
                return name.localizedCaseInsensitiveContains("outing") ? .pocket : .limit
            default:
                return nil
            }
        }
        var changed = false
        for plan in planItems(context) {
            guard let kind = converted(plan.kind, name: plan.name) else { continue }
            plan.kind = kind
            if kind == .pocket && plan.name.localizedCaseInsensitiveContains("outing") {
                plan.leftoverRaw = "buffer"
            }
            changed = true
        }
        for month in allMonths(context) {
            for item in month.items ?? [] {
                guard let kind = converted(item.kind, name: item.name) else { continue }
                item.kind = kind
                changed = true
            }
        }
        if changed { try? context.save() }
    }

    // MARK: Months

    static func allMonths(_ context: ModelContext) -> [BudgetMonth] {
        let descriptor = FetchDescriptor<BudgetMonth>(sortBy: [SortDescriptor(\.startDate, order: .reverse)])
        return (try? context.fetch(descriptor)) ?? []
    }

    static func month(containing date: Date, in context: ModelContext) -> BudgetMonth? {
        allMonths(context).first { $0.startDate <= date && date < $0.endDate }
    }

    /// The month for today, created from the plan if it doesn't exist yet.
    @discardableResult
    static func ensureCurrentMonth(_ context: ModelContext, now: Date = Date()) -> BudgetMonth {
        if let month = month(containing: now, in: context) { return month }
        var start = periodStart(containing: now, startDay: Prefs.startDay)
        let end = periodEnd(from: start)
        // After the start day changes, begin where the last month ended so months never overlap.
        if let latest = allMonths(context).max(by: { $0.endDate < $1.endDate }),
           latest.endDate > start, latest.endDate <= now {
            start = latest.endDate
        }
        return makeMonth(start: start, end: max(end, now.addingTimeInterval(86_400)), context: context)
    }

    static func planItems(_ context: ModelContext) -> [PlanItem] {
        let descriptor = FetchDescriptor<PlanItem>(sortBy: [SortDescriptor(\.order)])
        return (try? context.fetch(descriptor)) ?? []
    }

    static func incomeSources(_ context: ModelContext) -> [IncomeSource] {
        let descriptor = FetchDescriptor<IncomeSource>(sortBy: [SortDescriptor(\.order)])
        return (try? context.fetch(descriptor)) ?? []
    }

    static func makeMonth(start: Date, end: Date, context: ModelContext) -> BudgetMonth {
        let month = BudgetMonth(startDate: start, endDate: end)
        context.insert(month)
        for plan in planItems(context) {
            let item = MonthItem(name: plan.name, group: plan.group, kind: plan.kind,
                                 planned: plan.amount, order: plan.order, planItemID: plan.uid)
            item.payFrom = plan.payFrom
            context.insert(item)
            item.month = month
        }
        for source in incomeSources(context) {
            let income = MonthIncome(name: source.name, amount: source.amount,
                                     expectedDay: source.expectedDay, order: source.order)
            context.insert(income)
            income.month = month
        }
        // A back-on-track plan and the thing being saved for are built into each new month.
        Recovery.applyActive(to: month, context: context)
        Wishes.apply(to: month, context: context)
        try? context.save()
        return month
    }

    /// Copies the plan's amounts into a month that already exists. Logged payments stay.
    static func applyPlan(to month: BudgetMonth, context: ModelContext) {
        let plan = planItems(context)
        let current = month.sortedItems
        for p in plan {
            if let item = current.first(where: { $0.planItemID == p.uid }) {
                item.name = p.name
                item.group = p.group
                item.kind = p.kind
                item.planned = max(p.amount - item.planCut, 0)
                item.order = p.order
                item.payFrom = p.payFrom
            } else {
                let item = MonthItem(name: p.name, group: p.group, kind: p.kind,
                                     planned: p.amount, order: p.order, planItemID: p.uid)
                item.payFrom = p.payFrom
                context.insert(item)
                item.month = month
            }
        }
        let planIDs = Set(plan.map(\.uid))
        for item in current where !item.isSystem && !planIDs.contains(item.planItemID ?? UUID()) && (item.expenses ?? []).isEmpty {
            context.delete(item)
        }
        let sources = incomeSources(context)
        let incomes = month.sortedIncomes
        for source in sources {
            if let income = incomes.first(where: { $0.name == source.name }) {
                income.amount = source.amount
                income.expectedDay = source.expectedDay
                income.order = source.order
            } else {
                let income = MonthIncome(name: source.name, amount: source.amount,
                                         expectedDay: source.expectedDay, order: source.order)
                context.insert(income)
                income.month = month
            }
        }
        try? context.save()
    }

    // MARK: Payments and merchant rules

    static func merchantKey(_ merchant: String) -> String {
        merchant.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// The item a merchant rule points to in this month, if there's a rule.
    static func ruleItem(for merchant: String, in month: BudgetMonth, context: ModelContext) -> MonthItem? {
        let key = merchantKey(merchant)
        guard !key.isEmpty else { return nil }
        let rules = (try? context.fetch(FetchDescriptor<MerchantRule>())) ?? []
        guard let rule = rules.first(where: { $0.merchantKey == key }) else { return nil }
        let items = month.sortedItems
        if let id = rule.planItemID, let match = items.first(where: { $0.planItemID == id }) {
            return match
        }
        return items.first { $0.name == rule.itemName }
    }

    /// The pocket a card belongs to ("1234" or a Wallet card name), in this month.
    static func cardItem(for card: String, in month: BudgetMonth, context: ModelContext) -> MonthItem? {
        let key = card.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !key.isEmpty else { return nil }
        guard let plan = planItems(context).first(where: {
            let match = $0.cardMatch.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return !match.isEmpty && match == key
        }) else { return nil }
        return month.sortedItems.first { $0.planItemID == plan.uid }
    }

    static func remember(merchant: String, item: MonthItem, context: ModelContext) {
        let key = merchantKey(merchant)
        guard !key.isEmpty else { return }
        let rules = (try? context.fetch(FetchDescriptor<MerchantRule>())) ?? []
        if let rule = rules.first(where: { $0.merchantKey == key }) {
            rule.planItemID = item.planItemID
            rule.itemName = item.name
            rule.merchantName = merchant
        } else {
            context.insert(MerchantRule(merchantName: merchant, planItemID: item.planItemID, itemName: item.name))
        }
    }

    /// A payment already logged for the same amount close to the same time
    /// (the same purchase arriving from Apple Pay and from a bank alert, for example).
    static func likelyDuplicate(amount: Double, date: Date, within seconds: TimeInterval,
                                context: ModelContext) -> Expense? {
        let all = (try? context.fetch(FetchDescriptor<Expense>())) ?? []
        return all.first { abs($0.amount - abs(amount)) < 0.01 && abs($0.date.timeIntervalSince(date)) <= seconds }
    }

    /// Adds a payment (from Apple Pay, a bank alert or a statement) and sorts it if a merchant rule matches.
    /// Returns nil when it was skipped as a duplicate.
    @discardableResult
    static func logPayment(amount: Double, merchant: String, card: String, date: Date,
                           source: String, context: ModelContext,
                           duplicateWindow: TimeInterval? = nil, note: String = "") -> Expense? {
        seedIfNeeded(context)
        guard abs(amount) > 0 else { return nil }
        if let window = duplicateWindow,
           let existing = likelyDuplicate(amount: amount, date: date, within: window, context: context) {
            // Apple Pay may have logged it first without the card's digits. The bank alert has them,
            // so the payment can still go to its pocket.
            let digits = card.trimmingCharacters(in: .whitespacesAndNewlines)
            if !digits.isEmpty, existing.item == nil, existing.card != digits {
                existing.card = digits
                if !UserDefaults.standard.bool(forKey: Prefs.sortAllKey),
                   let found = self.month(containing: existing.date, in: context),
                   let item = cardItem(for: digits, in: found, context: context) {
                    existing.item = item
                    if item.kind.isOneOff { Bills.markPaid(item, on: existing.date) }
                }
                try? context.save()
            }
            return nil
        }
        // Only sort into a month that exists; older payments wait unsorted instead of creating past months.
        let currentStart = periodStart(containing: Date(), startDay: Prefs.startDay)
        let month = self.month(containing: date, in: context)
            ?? (date >= currentStart ? ensureCurrentMonth(context) : nil)
        let expense = Expense(amount: abs(amount), merchant: merchant.trimmingCharacters(in: .whitespacesAndNewlines),
                              note: note, date: date, source: source, card: card)
        context.insert(expense)
        let sortMyself = UserDefaults.standard.bool(forKey: Prefs.sortAllKey)
        if let month, !sortMyself,
           let item = cardItem(for: card, in: month, context: context)
                ?? ruleItem(for: merchant, in: month, context: context) {
            expense.item = item
            // A bill or savings transfer that's been paid is done.
            if item.kind.isOneOff { Bills.markPaid(item, on: date) }
        }
        // A renewal that shows up from the bank ticks its subscription as paid.
        Subscriptions.autoMark(expense, context: context)
        try? context.save()
        return expense
    }

    /// A salary alert: ticks the matching income in that month as received.
    static func markIncomeReceived(amount: Double, date: Date, context: ModelContext) {
        seedIfNeeded(context)
        let month = self.month(containing: date, in: context) ?? ensureCurrentMonth(context)
        let waiting = month.sortedIncomes.filter { !$0.received }
        guard !waiting.isEmpty else { return }
        let day = calendar.component(.day, from: date)
        func distance(_ expected: Int) -> Int {
            let gap = abs(expected - day)
            return min(gap, 31 - gap)
        }
        // Same amount first, otherwise the income expected closest to today.
        let pick = waiting.first { $0.amount > 0 && abs($0.amount - amount) < 1 }
            ?? waiting.min { distance($0.expectedDay) < distance($1.expectedDay) }
        if let pick {
            pick.received = true
            pick.receivedAt = date
            if pick.amount == 0 { pick.amount = amount }
        }
        try? context.save()
    }
}

/// Totals for one month.
struct MonthTotals {
    var income: Double = 0
    var incomeReceived: Double = 0
    var planned: Double = 0
    var spent: Double = 0
    var flexiblePlanned: Double = 0
    var flexibleSpent: Double = 0
    var leftovers: Double = 0
    var savingsPlanned: Double = 0
    var savingsMoved: Double = 0
    var plannedByGroup: [ItemGroup: Double] = [:]
    var spentByGroup: [ItemGroup: Double] = [:]
    var carryIn: Double = 0
    var movedToSavings: Double = 0

    init(_ month: BudgetMonth) {
        carryIn = month.carryIn
        movedToSavings = month.movedToSavings
        for income in month.incomes ?? [] {
            self.income += income.amount
            if income.received { incomeReceived += income.amount }
        }
        for item in month.items ?? [] {
            planned += item.planned
            spent += item.outflow
            plannedByGroup[item.group, default: 0] += item.planned
            spentByGroup[item.group, default: 0] += item.outflow
            if item.kind.isFlexible {
                flexiblePlanned += item.planned
                flexibleSpent += item.spent
                leftovers += max(item.left, 0)
            }
            if item.kind == .savings {
                savingsPlanned += item.planned
                if item.isDone { savingsMoved += item.spent }
            }
        }
    }

    /// Income (plus anything carried in) minus everything planned.
    var buffer: Double { income + carryIn - planned }
    var leftToSpend: Double { flexiblePlanned - flexibleSpent }
    /// Planned income minus everything planned to go out.
    var unplanned: Double { income - planned }
    /// What the month actually left: income received plus carry-in, minus everything that went out.
    var realLeftover: Double { incomeReceived + carryIn - spent - movedToSavings }
}

/// Marking bills paid (and undoing it).
enum Bills {
    static func markPaid(_ item: MonthItem, on date: Date = Date()) {
        item.isDone = true
        if item.paidAt == nil { item.paidAt = date }
    }

    /// Back to "to pay". Payments recorded by marking it paid are removed; ones from the bank stay.
    static func undo(_ item: MonthItem, context: ModelContext) {
        item.isDone = false
        item.paidAt = nil
        for expense in item.expenses ?? [] where expense.sourceRaw == "billPay" {
            context.delete(expense)
        }
        try? context.save()
    }

    /// Paid a specific amount (the sheet). Records it as a payment so a different amount counts.
    static func pay(_ item: MonthItem, amount: Double, from: String, date: Date, context: ModelContext) {
        for expense in item.expenses ?? [] where expense.sourceRaw == "billPay" {
            context.delete(expense)
        }
        let fromBank = item.loggedFromBank
        let extra = amount - fromBank
        if extra > 0.004 {
            let expense = Expense(amount: extra, merchant: item.name, note: "", date: date, source: "billPay", card: from)
            context.insert(expense)
            expense.item = item
        }
        item.isDone = true
        item.paidAt = date
        try? context.save()
    }
}
