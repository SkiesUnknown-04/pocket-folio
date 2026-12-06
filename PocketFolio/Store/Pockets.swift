import Foundation
import SwiftData
import UserNotifications

// MARK: - Pockets

/// Pocket maths: how much is left, the pace, and the "today" amount.
enum Pockets {
    static func items(in month: BudgetMonth) -> [MonthItem] {
        month.sortedItems.filter { $0.kind.isPocket }
    }

    static func limits(in month: BudgetMonth) -> [MonthItem] {
        month.sortedItems.filter { $0.kind.role == .limit && !($0.planItemID == nil && $0.name == "Untracked" && $0.logged == 0) }
    }

    static func totalDays(in month: BudgetMonth) -> Int {
        max(Budget.calendar.dateComponents([.day], from: month.startDate, to: month.endDate).day ?? 30, 1)
    }

    /// Whole days left in the month, counting today.
    static func daysLeft(in month: BudgetMonth, now: Date = Date()) -> Int {
        let cal = Budget.calendar
        let today = cal.startOfDay(for: now)
        let days = cal.dateComponents([.day], from: today, to: month.endDate).day ?? 1
        return min(max(days, 1), totalDays(in: month))
    }

    /// Day of the month, starting at 1.
    static func dayNumber(in month: BudgetMonth, now: Date = Date()) -> Int {
        max(totalDays(in: month) - daysLeft(in: month, now: now) + 1, 1)
    }

    /// Where a pocket's bar should be today: the share of the month still to come.
    static func expectedShare(in month: BudgetMonth, now: Date = Date()) -> Double {
        if now < month.startDate { return 1 }
        if now >= month.endDate { return 0 }
        return Double(daysLeft(in: month, now: now)) / Double(totalDays(in: month))
    }

    /// How full the pocket is (0 to 1).
    static func share(of item: MonthItem) -> Double {
        let cap = item.cap
        guard cap > 0.004 else { return 0 }
        return min(max(item.pocketLeft / cap, 0), 1)
    }

    enum Pace {
        case notSent, steady, slowDown, empty

        var label: String {
            switch self {
            case .notSent: return "Not sent yet"
            case .steady: return "Steady"
            case .slowDown: return "Slow down a bit"
            case .empty: return "Needs a top-up"
            }
        }
    }

    static func pace(of item: MonthItem, in month: BudgetMonth, now: Date = Date()) -> Pace {
        if !item.isDone && !item.skipped && item.planned > 0.004 && item.sentPart <= 0.004
            && item.carriedIn + item.extraIn - item.logged <= 0.004 {
            return .notSent
        }
        if item.pocketLeft <= 0.004 && item.cap > 0.004 { return .empty }
        let expected = expectedShare(in: month, now: now)
        return share(of: item) + 0.08 < expected ? .slowDown : .steady
    }

    /// What can go each day for the rest of the month.
    static func perDay(_ item: MonthItem, in month: BudgetMonth, now: Date = Date()) -> Double {
        let value = max(item.pocketLeft, 0) / Double(daysLeft(in: month, now: now))
        return (value * 100).rounded(.down) / 100
    }

    /// The pocket whose daily amount the Month screen shows.
    static func todayPocket(in month: BudgetMonth) -> MonthItem? {
        let pockets = items(in: month)
        let saved = UserDefaults.standard.string(forKey: Prefs.todayPocketKey) ?? ""
        if let id = UUID(uuidString: saved), let match = pockets.first(where: { $0.planItemID == id }) {
            return match
        }
        return pockets.first { $0.name.localizedCaseInsensitiveContains("outing") } ?? pockets.first
    }

    /// Subscriptions due before the month ends, for the Cyber pocket.
    static func renewalsDue(in month: BudgetMonth, subscriptions: [SubscriptionItem], now: Date = Date()) -> Double {
        let today = Budget.calendar.startOfDay(for: now)
        return subscriptions
            .filter { $0.isActive && $0.nextRenewal < month.endDate }
            .reduce(0) { $0 + $1.price }
    }
}

// MARK: - Buffer

enum BufferLedger {
    static func entries(_ context: ModelContext) -> [BufferEntry] {
        let descriptor = FetchDescriptor<BufferEntry>(sortBy: [SortDescriptor(\.date, order: .reverse)])
        return (try? context.fetch(descriptor)) ?? []
    }

    /// Refills and set-asides marked sent on payday.
    static func sentItems(_ context: ModelContext) -> [MonthItem] {
        var out: [MonthItem] = []
        for month in Budget.allMonths(context) {
            for item in month.items ?? [] where item.isDone
                && (item.systemRole == Roles.refillBuffer || item.systemRole == Roles.purchase) {
                out.append(item)
            }
        }
        return out
    }

    static func balance(_ context: ModelContext) -> Double {
        entries(context).reduce(0) { $0 + $1.amount } + sentItems(context).reduce(0) { $0 + $1.planned }
    }

    /// Part of the buffer set aside for things to buy.
    static func setAside(_ context: ModelContext) -> Double {
        var total = 0.0
        for wish in Wishes.open(context) {
            total += Wishes.saved(wish, context: context)
        }
        return total
    }

    /// Bills and transfers planned each month.
    static func monthlyBills(_ context: ModelContext) -> Double {
        Budget.planItems(context).filter { $0.kind.isOneOff && $0.kind != .savings }.reduce(0) { $0 + $1.amount }
    }

    /// "1.4" months of bills the buffer could pay.
    static func monthsCovered(_ context: ModelContext) -> Double {
        let bills = monthlyBills(context)
        guard bills > 0 else { return 0 }
        return max(balance(context) - setAside(context), 0) / bills
    }

    static func monthsText(_ months: Double) -> String {
        let rounded = (months * 10).rounded() / 10
        if rounded == 1 { return "1 month" }
        return "\(rounded.formatted(.number.precision(.fractionLength(0...1)))) months"
    }
}

// MARK: - Payday

enum Payday {
    /// Everything that goes out on payday this month, in plan order.
    static func all(in month: BudgetMonth) -> [MonthItem] {
        month.sortedItems.filter { $0.kind.isSent && $0.planned > 0.004 && !($0.skipped && !$0.isDone) }
    }

    /// Left out this month.
    static func skipped(in month: BudgetMonth) -> [MonthItem] {
        month.sortedItems.filter { $0.kind.isSent && $0.planned > 0.004 && $0.skipped && !$0.isDone }
    }

    /// Optional: a month can pass without it (pockets, savings, back-on-track refills, money set aside to buy something).
    static func isOptional(_ item: MonthItem, plan: [PlanItem]) -> Bool {
        if item.isSystem { return true }
        if let id = item.planItemID, let planItem = plan.first(where: { $0.uid == id }) { return planItem.isOptional }
        return item.kind.isPocket || item.kind.role == .savings
    }

    /// Still to pay, send or move.
    static func pending(in month: BudgetMonth) -> [MonthItem] {
        all(in: month).filter { !$0.isDone }
    }

    /// The income an item is paid from (the first income if it isn't set).
    static func income(for item: MonthItem, in month: BudgetMonth) -> MonthIncome? {
        let incomes = month.sortedIncomes
        return incomes.first { !item.payFrom.isEmpty && $0.name == item.payFrom } ?? incomes.first
    }

    /// Pending items whose income has arrived.
    static func due(in month: BudgetMonth) -> [MonthItem] {
        pending(in: month).filter { income(for: $0, in: month)?.received ?? true }
    }

    /// All items (done or not) paid from incomes that have arrived.
    static func dueTotal(in month: BudgetMonth) -> [MonthItem] {
        all(in: month).filter { income(for: $0, in: month)?.received ?? true }
    }

    /// The next day an income that hasn't arrived is expected, from today.
    static func nextExpected(in month: BudgetMonth, now: Date = Date()) -> (income: MonthIncome, date: Date)? {
        let cal = Budget.calendar
        let today = cal.startOfDay(for: now)
        var best: (income: MonthIncome, date: Date)?
        for income in month.sortedIncomes where !income.received {
            var date: Date?
            var cursor = cal.startOfDay(for: month.startDate)
            while cursor < month.endDate {
                if cal.component(.day, from: cursor) == income.expectedDay { date = cursor; break }
                cursor = cal.date(byAdding: .day, value: 1, to: cursor) ?? month.endDate
            }
            let when = max(date ?? today, today)
            if let current = best, current.date <= when { continue }
            best = (income: income, date: when)
        }
        return best
    }

    static func minutes(for count: Int) -> Int { max(1, Int((Double(count) * 0.7).rounded())) }

    /// "Send to Cyber", "Pay Rent", "Move to savings".
    static func title(for item: MonthItem) -> String {
        switch item.systemRole {
        case Roles.refillBuffer: return "Back to the buffer"
        case Roles.refillSavings: return "Back to savings"
        case Roles.purchase: return "Set aside"
        default: break
        }
        switch item.kind.role {
        case .bill: return "Pay \(item.name)"
        case .savings: return "Move to \(item.name)"
        default: return "Send to \(item.name)"
        }
    }

    /// Marks it paid, sent or moved.
    static func markSent(_ item: MonthItem, context: ModelContext) {
        Bills.markPaid(item)
        try? context.save()
        if item.systemRole == Roles.refillBuffer || item.systemRole == Roles.refillSavings {
            Recovery.checkFinished(context)
        }
    }

    /// Notes a payday step so it can be undone.
    @discardableResult
    static func recordSent(_ item: MonthItem, context: ModelContext, showBar: Bool = true) -> ActivityEntry? {
        let title: String
        switch item.systemRole {
        case Roles.refillBuffer: title = "Sent \(Money.aed(item.planned)) back to the buffer"
        case Roles.refillSavings: title = "Sent \(Money.aed(item.planned)) back to savings"
        case Roles.purchase: title = "Set aside \(Money.aed(item.planned)) for \(item.name)"
        default:
            switch item.kind.role {
            case .bill: title = "Paid \(item.name)"
            case .savings: title = "Moved \(Money.aed(item.planned)) to \(item.name)"
            default: title = "Sent \(Money.aed(item.planned)) to \(item.name)"
            }
        }
        return History.record(title, icon: "checkmark.circle", steps: [.billUndo(item.uid)],
                              context: context, showBar: showBar)
    }

    /// A notification when the salary arrives: how many transfers it's time for.
    static func notifyArrived(incomeName: String, count: Int) {
        guard count > 0 else { return }
        let content = UNMutableNotificationContent()
        content.title = "\(incomeName) arrived"
        content.body = count == 1
            ? "1 transfer to make. Open Pocket Folio and do it in a minute."
            : "\(count) transfers to make. About \(minutes(for: count)) minutes, one at a time."
        content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 2, repeats: false)
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "payday-\(UUID().uuidString)",
                                                                     content: content, trigger: trigger))
    }
}

// MARK: - Month end

enum Sweep {
    struct Row: Identifiable {
        let id: UUID
        let item: MonthItem
        let amount: Double
        var toBuffer: Bool
    }

    /// Pockets with money left (or overspent) at the end of the month, with their usual choice.
    static func rows(for month: BudgetMonth, context: ModelContext) -> [Row] {
        let plan = Budget.planItems(context)
        return Pockets.items(in: month).compactMap { item in
            let left = item.pocketLeft
            guard abs(left) >= 0.5 else { return nil }
            let rule = plan.first { $0.uid == item.planItemID }
            return Row(id: item.uid, item: item, amount: left, toBuffer: rule?.leftoverToBuffer ?? false)
        }
    }

    /// Money from the current account that the month didn't use (negative when it came up short).
    static func unplanned(in month: BudgetMonth) -> Double {
        MonthTotals(month).realLeftover
    }

    static func next(after month: BudgetMonth, context: ModelContext) -> BudgetMonth {
        if let found = Budget.month(containing: month.endDate, in: context) { return found }
        return Budget.makeMonth(start: month.endDate, end: Budget.periodEnd(from: month.endDate), context: context)
    }

    /// Closes the month. Returns the steps that undo it.
    @discardableResult
    static func apply(_ month: BudgetMonth, rows: [Row], unplannedToBuffer: Bool, context: ModelContext) -> [UndoStep] {
        let nextMonth = Sweep.next(after: month, context: context)
        let name = Budget.shortTitle(for: month)
        let plan = Budget.planItems(context)
        var undo: [UndoStep] = [.setMonthClosed(month.uid, false)]
        // Pockets with nothing to move carry on into next month (so later fixes flow there).
        for item in Pockets.items(in: month) {
            item.sweptRaw = "keep"
            item.sweepEntryUID = nil
        }
        for row in rows {
            row.item.sweptRaw = row.toBuffer ? "buffer" : "keep"
            if row.toBuffer {
                let entry = BufferEntry(amount: row.amount, note: "Left in \(row.item.name), \(name)", kind: "sweep")
                context.insert(entry)
                row.item.sweepEntryUID = entry.uid
                undo.append(.deleteBufferEntry(entry.uid))
                if row.amount < 0 {
                    let slip = Slip(amount: -row.amount, source: "buffer", note: "\(row.item.name) went over in \(name)")
                    context.insert(slip)
                    entry.slipUID = slip.uid
                    undo.append(.deleteSlip(slip.uid))
                }
            } else if let nextItem = nextMonth.sortedItems.first(where: { $0.planItemID == row.item.planItemID && $0.kind.isPocket }) {
                undo.append(.setItemPlanned(nextItem.uid, nextItem.planned))
                undo.append(.addToItem(nextItem.uid, "carriedIn", -row.amount))
                nextItem.carriedIn += row.amount
                if let rule = plan.first(where: { $0.uid == row.item.planItemID }), rule.refillsToLimit, !nextItem.isDone {
                    nextItem.planned = max(rule.amount - nextItem.planCut - nextItem.carriedIn, 0)
                }
            }
        }
        let extra = unplanned(in: month)
        if abs(extra) >= 0.5 {
            if unplannedToBuffer {
                let entry = BufferEntry(amount: extra, note: "Not used in \(name)", kind: "sweep")
                context.insert(entry)
                undo.append(.deleteBufferEntry(entry.uid))
                if extra < 0 {
                    let slip = Slip(amount: -extra, source: "buffer", note: "\(name) came up short")
                    context.insert(slip)
                    entry.slipUID = slip.uid
                    undo.append(.deleteSlip(slip.uid))
                }
            } else {
                undo.append(.setMonthCarry(nextMonth.uid, nextMonth.carryIn, nextMonth.carryNote))
                nextMonth.carryIn += extra
                nextMonth.carryNote = "from \(Budget.title(for: month))"
            }
        }
        month.isClosed = true
        try? context.save()
        return undo
    }
}

// MARK: - Back on track

enum Recovery {
    static func slips(_ context: ModelContext) -> [Slip] {
        let descriptor = FetchDescriptor<Slip>(sortBy: [SortDescriptor(\.date, order: .reverse)])
        return (try? context.fetch(descriptor)) ?? []
    }

    /// Off-plan moments with no plan yet.
    static func uncovered(_ context: ModelContext) -> [Slip] {
        slips(context).filter { $0.planUID == nil && !$0.isDismissed }
    }

    static func plans(_ context: ModelContext) -> [RecoveryPlan] {
        let descriptor = FetchDescriptor<RecoveryPlan>(sortBy: [SortDescriptor(\.createdAt, order: .reverse)])
        return (try? context.fetch(descriptor)) ?? []
    }

    static func active(_ context: ModelContext) -> RecoveryPlan? {
        plans(context).first { $0.isActive }
    }

    static func cuts(_ plan: RecoveryPlan) -> [UUID: Double] {
        var out: [UUID: Double] = [:]
        for part in plan.cutsText.split(separator: ";") {
            let pieces = part.split(separator: "=")
            guard pieces.count == 2, let id = UUID(uuidString: String(pieces[0])),
                  let value = Double(pieces[1]), value > 0 else { continue }
            out[id] = value
        }
        return out
    }

    static func cutsText(_ cuts: [UUID: Double]) -> String {
        cuts.filter { $0.value > 0.004 }.map { "\($0.key.uuidString)=\($0.value)" }.joined(separator: ";")
    }

    static func monthly(_ plan: RecoveryPlan) -> Double {
        plan.total / Double(max(plan.months, 1))
    }

    static func refillItems(_ plan: RecoveryPlan, context: ModelContext) -> [MonthItem] {
        var out: [MonthItem] = []
        for month in Budget.allMonths(context) {
            for item in month.items ?? [] where item.linkUID == plan.uid
                && (item.systemRole == Roles.refillBuffer || item.systemRole == Roles.refillSavings) {
                out.append(item)
            }
        }
        return out
    }

    static func paid(_ plan: RecoveryPlan, context: ModelContext) -> Double {
        plan.extraPaid + refillItems(plan, context: context).filter(\.isDone).reduce(0) { $0 + $1.planned }
    }

    static func paidToBuffer(_ plan: RecoveryPlan, context: ModelContext) -> Double {
        refillItems(plan, context: context)
            .filter { $0.isDone && $0.systemRole == Roles.refillBuffer }
            .reduce(0) { $0 + $1.planned }
    }

    static func remaining(_ plan: RecoveryPlan, context: ModelContext) -> Double {
        max(plan.total - paid(plan, context: context), 0)
    }

    /// "Month 1 of 3".
    static func monthNumber(_ plan: RecoveryPlan, context: ModelContext) -> Int {
        let months = Set(refillItems(plan, context: context).compactMap { $0.month?.uid })
        return min(max(months.count, 1), max(plan.months, 1))
    }

    /// Makes the plan, covers the off-plan moments, and builds it into the current month
    /// (or the next one, if this month's payday is done).
    @discardableResult
    static func start(total: Double, months: Int, bufferPart: Double, bufferFirst: Bool,
                      cuts: [UUID: Double], unplannedPerMonth: Double,
                      context: ModelContext) -> (plan: RecoveryPlan, folded: UUID?, slips: [UUID]) {
        var amount = total
        var folded: UUID?
        // A plan already running is folded into the new one.
        if let old = active(context) {
            amount += remaining(old, context: context)
            stop(old, context: context)
            folded = old.uid
        }
        let plan = RecoveryPlan(total: amount, months: months)
        plan.bufferPart = min(bufferPart, amount)
        plan.bufferFirst = bufferFirst
        plan.cutsText = cutsText(cuts)
        plan.unplannedPerMonth = unplannedPerMonth
        context.insert(plan)
        let covered = uncovered(context)
        for slip in covered { slip.planUID = plan.uid }
        let month = Budget.ensureCurrentMonth(context)
        if !Payday.pending(in: month).filter({ !$0.isSystem }).isEmpty || month.sortedIncomes.allSatisfy({ !$0.received }) {
            apply(plan, to: month, context: context)
        }
        try? context.save()
        return (plan, folded, covered.map(\.uid))
    }

    static func applyActive(to month: BudgetMonth, context: ModelContext) {
        guard let plan = active(context) else { return }
        apply(plan, to: month, context: context)
    }

    /// Lowers the chosen items and adds the refill transfer(s) for this month.
    static func apply(_ plan: RecoveryPlan, to month: BudgetMonth, context: ModelContext) {
        guard plan.isActive else { return }
        guard !(month.items ?? []).contains(where: { $0.linkUID == plan.uid }) else { return }
        let left = remaining(plan, context: context)
        guard left > 0.5 else { return }
        for (id, cut) in cuts(plan) {
            if let item = month.sortedItems.first(where: { $0.planItemID == id && !$0.isDone }) {
                let taken = min(cut, item.planned)
                item.planCut = taken
                item.planned -= taken
            }
        }
        let amount = min(monthly(plan), left)
        let bufferOwed = max(plan.bufferPart - paidToBuffer(plan, context: context), 0)
        let savingsOwed = max(left - bufferOwed, 0)
        var toBuffer: Double
        var toSavings: Double
        if plan.bufferFirst {
            toBuffer = min(amount, bufferOwed)
            toSavings = min(amount - toBuffer, savingsOwed)
        } else {
            toSavings = min(amount, savingsOwed)
            toBuffer = min(amount - toSavings, bufferOwed)
        }
        if toBuffer + toSavings < amount - 0.5 { toBuffer += amount - toBuffer - toSavings }
        var order = 9_000
        for (role, value, name) in [(Roles.refillBuffer, toBuffer, "Back to the buffer"),
                                    (Roles.refillSavings, toSavings, "Back to savings")] where value > 0.5 {
            let item = MonthItem(name: name, group: .fixed, kind: .transfer,
                                 planned: (value * 100).rounded() / 100, order: order, planItemID: nil)
            item.systemRole = role
            item.linkUID = plan.uid
            context.insert(item)
            item.month = month
            order += 1
        }
        try? context.save()
    }

    /// Ends a plan: cuts in months not paid yet go back to normal, unsent refills are removed.
    static func stop(_ plan: RecoveryPlan, context: ModelContext) {
        plan.isActive = false
        for month in Budget.allMonths(context) where month.endDate > Date() {
            for item in month.items ?? [] {
                if item.linkUID == plan.uid && item.isSystem && !item.isDone {
                    context.delete(item)
                } else if item.planCut > 0, !item.isDone, cuts(plan)[item.planItemID ?? UUID()] != nil {
                    item.planned += item.planCut
                    item.planCut = 0
                }
            }
        }
        try? context.save()
    }

    static func checkFinished(_ context: ModelContext) {
        guard let plan = active(context) else { return }
        if remaining(plan, context: context) <= 0.5 {
            plan.isActive = false
            plan.finishedAt = Date()
            try? context.save()
        }
    }

    /// A suggested split of the monthly amount: money the plan doesn't use first,
    /// then the pockets and limits that are easiest to bend, up to half of each.
    static func suggest(monthly: Double, unplanned: Double, plan: [PlanItem],
                        subscriptionsMonthly: Double) -> (unplanned: Double, cuts: [UUID: Double]) {
        var need = monthly
        let fromUnplanned = min(max(unplanned, 0), need)
        need -= fromUnplanned
        var cuts: [UUID: Double] = [:]
        let flexible = plan.filter { $0.kind.isFlexible && $0.amount > 0 }
        let ordered = flexible.sorted { a, b in
            func rank(_ p: PlanItem) -> Int {
                if p.name.localizedCaseInsensitiveContains("outing") { return 0 }
                if p.kind.isPocket && !Subscriptions.isSubscriptionsName(p.name) { return 1 }
                if p.kind.role == .limit { return 2 }
                return 3
            }
            return rank(a) < rank(b)
        }
        for p in ordered where need > 0.5 {
            var room = p.amount * 0.5
            if Subscriptions.isSubscriptionsName(p.name) {
                room = max(p.amount - subscriptionsMonthly, 0)
            }
            let take = min((min(room, need) / 10).rounded(.up) * 10, room)
            guard take > 0.5 else { continue }
            cuts[p.uid] = take
            need -= take
        }
        return (fromUnplanned, cuts)
    }
}

// MARK: - Things to buy

enum Wishes {
    static func all(_ context: ModelContext) -> [WishItem] {
        let descriptor = FetchDescriptor<WishItem>(sortBy: [SortDescriptor(\.order)])
        return (try? context.fetch(descriptor)) ?? []
    }

    /// Not bought and not dropped.
    static func open(_ context: ModelContext) -> [WishItem] {
        all(context).filter { $0.boughtAt == nil && $0.droppedAt == nil }
    }

    static func isWaiting(_ wish: WishItem, now: Date = Date()) -> Bool {
        (wish.waitUntil ?? .distantPast) > now
    }

    /// A want whose 7 days are up and that hasn't been decided.
    static func needsDecision(_ wish: WishItem, now: Date = Date()) -> Bool {
        guard let until = wish.waitUntil else { return false }
        return until <= now
    }

    /// In the list, in order. The first one gets the money.
    static func queue(_ context: ModelContext) -> [WishItem] {
        open(context).filter { $0.waitUntil == nil }
    }

    static func waiting(_ context: ModelContext) -> [WishItem] {
        open(context).filter { $0.waitUntil != nil }
    }

    static func active(_ context: ModelContext) -> WishItem? {
        queue(context).first
    }

    static func setAsideItems(_ wish: WishItem, context: ModelContext) -> [MonthItem] {
        var out: [MonthItem] = []
        for month in Budget.allMonths(context) {
            for item in month.items ?? [] where item.linkUID == wish.uid && item.systemRole == Roles.purchase {
                out.append(item)
            }
        }
        return out
    }

    static func saved(_ wish: WishItem, context: ModelContext) -> Double {
        wish.extraSaved + setAsideItems(wish, context: context).filter(\.isDone).reduce(0) { $0 + $1.planned }
    }

    /// Needs before wants, then the earliest date, then the cheapest for a quick win.
    static func comesBefore(_ a: WishItem, _ b: WishItem) -> Bool {
        if a.isNeed != b.isNeed { return a.isNeed }
        switch (a.dueDate, b.dueDate) {
        case let (x?, y?) where x != y: return x < y
        case (_?, nil): return true
        case (nil, _?): return false
        default: return a.price < b.price
        }
    }

    /// Puts a wish into the list where the order rule says.
    static func place(_ wish: WishItem, context: ModelContext) {
        var list = queue(context).filter { $0.uid != wish.uid }
        let index = list.firstIndex { comesBefore(wish, $0) } ?? list.count
        list.insert(wish, at: index)
        for (i, item) in list.enumerated() { item.order = i }
        try? context.save()
    }

    static func move(_ wish: WishItem, by offset: Int, context: ModelContext) {
        var list = queue(context)
        guard let index = list.firstIndex(where: { $0.uid == wish.uid }) else { return }
        let target = min(max(index + offset, 0), list.count - 1)
        list.remove(at: index)
        list.insert(wish, at: target)
        for (i, item) in list.enumerated() { item.order = i }
        try? context.save()
    }

    /// Adds "Set aside" for the thing at the top of the list to a month's payday.
    static func apply(to month: BudgetMonth, context: ModelContext) {
        guard let wish = active(context) else { return }
        guard !(month.items ?? []).contains(where: { $0.linkUID == wish.uid && $0.systemRole == Roles.purchase }) else { return }
        let left = wish.price - saved(wish, context: context)
        let amount = min(wish.monthly, left)
        guard amount > 0.5 else { return }
        let item = MonthItem(name: wish.name, group: .fixed, kind: .transfer,
                             planned: (amount * 100).rounded() / 100, order: 9_100, planItemID: nil)
        item.systemRole = Roles.purchase
        item.linkUID = wish.uid
        context.insert(item)
        item.month = month
        try? context.save()
    }

    /// The current month gets the set-aside if its payday isn't finished.
    static func refreshCurrentMonth(_ context: ModelContext) {
        let month = Budget.ensureCurrentMonth(context)
        // Drop unsent set-asides for things that are no longer at the top.
        let activeID = active(context)?.uid
        for item in month.items ?? [] where item.systemRole == Roles.purchase && !item.isDone && item.linkUID != activeID {
            context.delete(item)
        }
        apply(to: month, context: context)
        try? context.save()
    }

    /// A monthly amount that gets it by its date, or in about three months.
    static func suggestedMonthly(price: Double, due: Date?, now: Date = Date()) -> Double {
        var months = 3
        if let due {
            let count = Budget.calendar.dateComponents([.month], from: now, to: due).month ?? 0
            months = max(count, 1)
        }
        return (price / Double(months) / 10).rounded(.up) * 10
    }

    static func readyDate(remaining: Double, monthly: Double, now: Date = Date()) -> Date? {
        guard monthly > 0.5 else { return nil }
        let months = Int((remaining / monthly).rounded(.up))
        return Budget.calendar.date(byAdding: .month, value: max(months, 0), to: now)
    }

    /// Bought with the money set aside (in the buffer account). Returns the buffer entry it made.
    @discardableResult
    static func markBought(_ wish: WishItem, context: ModelContext) -> UUID? {
        let amount = saved(wish, context: context)
        var entryID: UUID?
        if amount > 0.004 {
            let entry = BufferEntry(amount: -amount, note: "Bought \(wish.name)", kind: "bought")
            entry.wishUID = wish.uid
            context.insert(entry)
            entryID = entry.uid
        }
        wish.boughtAt = Date()
        for item in setAsideItems(wish, context: context) where !item.isDone {
            context.delete(item)
        }
        try? context.save()
        refreshCurrentMonth(context)
        return entryID
    }

    /// Bought straight away from the buffer: a back-on-track plan wins it back.
    /// Returns the buffer entry and the off-plan note it made.
    @discardableResult
    static func buyNowFromBuffer(_ wish: WishItem, context: ModelContext) -> (entry: UUID, slip: UUID) {
        let entry = BufferEntry(amount: -wish.price, note: "Bought \(wish.name)", kind: "purchase")
        let slip = Slip(amount: wish.price, source: "buffer", note: "Bought \(wish.name)")
        entry.slipUID = slip.uid
        entry.wishUID = wish.uid
        context.insert(entry)
        context.insert(slip)
        wish.boughtAt = Date()
        try? context.save()
        return (entry.uid, slip.uid)
    }

    static func drop(_ wish: WishItem, context: ModelContext) {
        // Anything already set aside stays in the buffer as free money.
        wish.droppedAt = Date()
        for item in setAsideItems(wish, context: context) where !item.isDone {
            context.delete(item)
        }
        cancelReminder(wish)
        try? context.save()
        refreshCurrentMonth(context)
    }

    /// "Still want it?" after the 7 days.
    static func keep(_ wish: WishItem, context: ModelContext) {
        wish.waitUntil = nil
        cancelReminder(wish)
        place(wish, context: context)
        refreshCurrentMonth(context)
    }

    static func remind(_ wish: WishItem) {
        guard let until = wish.waitUntil else { return }
        var comps = Budget.calendar.dateComponents([.year, .month, .day], from: until)
        comps.hour = 10
        comps.minute = 0
        let content = UNMutableNotificationContent()
        content.title = "Still want \(wish.name)?"
        content.body = "It’s been a week. Add it to your list, or let it go."
        content.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(
            identifier: "wish-\(wish.uid.uuidString)", content: content,
            trigger: UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)))
    }

    static func cancelReminder(_ wish: WishItem) {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ["wish-\(wish.uid.uuidString)"])
    }
}

// MARK: - Sunday money check

enum MoneyCheck {
    static var lastDone: Date? {
        let value = UserDefaults.standard.double(forKey: Prefs.lastMoneyCheckKey)
        return value > 0 ? Date(timeIntervalSince1970: value) : nil
    }

    static func markDone() {
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: Prefs.lastMoneyCheckKey)
    }

    /// On Sundays, or when it's been a week.
    static func isDue(now: Date = Date()) -> Bool {
        if let last = lastDone, now.timeIntervalSince(last) < 6 * 86_400 { return false }
        return Budget.calendar.component(.weekday, from: now) == 1
            || (lastDone.map { now.timeIntervalSince($0) >= 7 * 86_400 } ?? false)
    }
}
