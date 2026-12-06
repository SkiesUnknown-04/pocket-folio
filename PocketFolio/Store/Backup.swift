import Foundation
import SwiftData

/// Everything in the app as a JSON file you can keep, and reading one back in.
/// Version 2 adds pockets, the buffer, back-on-track plans and things to buy;
/// older (version 1) files still import.
enum Backup {
    enum Failure: Error {
        case notPocketFolio
    }

    struct Payment: Codable {
        var amount: Double
        var merchant: String
        var note: String
        var date: Date
        var source: String
        var card: String?
    }

    struct Item: Codable {
        var name: String
        var group: String
        var kind: String
        var amount: Double
        var done: Bool?
        var payments: [Payment]?
        var id: UUID?
        var planItemID: UUID?
        var order: Int?
        var paidAt: Date?
        var refill: String?
        var leftover: String?
        var cardMatch: String?
        var payFrom: String?
        var carriedIn: Double?
        var extraIn: Double?
        var extraFromCurrent: Double?
        var systemRole: String?
        var linkUID: UUID?
        var planCut: Double?
        var swept: String?
        var sweepEntryUID: UUID?
        var sentPart: Double? = nil
        var sentPartAt: Date? = nil
        var skipped: Bool? = nil
        var canSkip: Bool? = nil
    }

    struct Income: Codable {
        var name: String
        var amount: Double
        var day: Int
        var received: Bool?
        var receivedAt: Date?
        var order: Int?
    }

    struct Month: Codable {
        var title: String
        var start: Date
        var end: Date
        var closed: Bool
        var items: [Item]
        var incomes: [Income]
        var carryIn: Double?
        var carryNote: String?
        var movedToSavings: Double?
    }

    struct Sub: Codable {
        var name: String
        var price: Double
        var cycle: String
        var nextRenewal: Date
        var active: Bool
        var note: String
        var lastPaidAt: Date?
        var lastPaidAmount: Double?
        var failedAt: Date?
        var keptFor: Date?
        var cancelledAt: Date?
        var payFromID: UUID?
        var saveUpMonthly: Bool?
        var createdAt: Date?
    }

    struct Rule: Codable {
        var merchant: String
        var planItemID: UUID?
        var itemName: String
    }

    struct Check: Codable {
        var date: Date
        var account: Double
        var cardOwed: Double
        var baseline: Bool
        var gap: Double
    }

    struct BufferLine: Codable {
        var date: Date
        var amount: Double
        var note: String
        var kind: String
        var id: UUID?
        var slipUID: UUID?
        var wishUID: UUID?
    }

    struct MoveLine: Codable {
        var id: UUID
        var date: Date
        var amount: Double
        var note: String
        var source: String
        var toItemUID: UUID?
        var fromItemUID: UUID?
        var bufferEntryUID: UUID?
        var slipUID: UUID?
    }

    struct SlipLine: Codable {
        var id: UUID
        var date: Date
        var amount: Double
        var note: String
        var source: String
        var planUID: UUID?
        var dismissed: Bool
    }

    struct PlanLine: Codable {
        var id: UUID
        var createdAt: Date
        var total: Double
        var months: Int
        var bufferPart: Double
        var bufferFirst: Bool
        var cuts: String
        var unplanned: Double
        var extraPaid: Double
        var active: Bool
        var finishedAt: Date?
        var celebrated: Bool
    }

    struct Wish: Codable {
        var id: UUID
        var name: String
        var price: Double
        var need: Bool
        var due: Date?
        var waitUntil: Date?
        var monthly: Double
        var order: Int
        var extraSaved: Double
        var createdAt: Date
        var boughtAt: Date?
        var droppedAt: Date?
    }

    struct File: Codable {
        var app: String
        var version: Int?
        var exportedAt: Date
        var plan: [Item]
        var incomes: [Income]
        var months: [Month]
        var unsortedPayments: [Payment]
        var subscriptions: [Sub]?
        var rules: [Rule]?
        var checks: [Check]?
        var buffer: [BufferLine]?
        var slips: [SlipLine]?
        var plans: [PlanLine]?
        var wishes: [Wish]?
        var monthStartDay: Int?
        var moves: [MoveLine]?
    }

    static func payment(_ e: Expense) -> Payment {
        Payment(amount: e.amount, merchant: e.merchant, note: e.note, date: e.date, source: e.sourceRaw,
                card: e.card.isEmpty ? nil : e.card)
    }

    // MARK: Export

    static func write(context: ModelContext) throws -> URL {
        let plan = Budget.planItems(context).map { p in
            Item(name: p.name, group: p.groupRaw, kind: p.kindRaw, amount: p.amount, done: nil, payments: nil,
                 id: p.uid, planItemID: nil, order: p.order, paidAt: nil,
                 refill: p.refillRaw, leftover: p.leftoverRaw, cardMatch: p.cardMatch, payFrom: p.payFrom,
                 carriedIn: nil, extraIn: nil, extraFromCurrent: nil, systemRole: nil, linkUID: nil, planCut: nil,
                 swept: nil, sweepEntryUID: nil, canSkip: p.canSkip)
        }
        let incomes = Budget.incomeSources(context).map {
            Income(name: $0.name, amount: $0.amount, day: $0.expectedDay, received: nil, receivedAt: nil, order: $0.order)
        }
        let months = Budget.allMonths(context).map { m in
            Month(title: Budget.title(for: m), start: m.startDate, end: m.endDate, closed: m.isClosed,
                  items: m.sortedItems.map { i in
                      Item(name: i.name, group: i.groupRaw, kind: i.kindRaw, amount: i.planned,
                           done: i.isDone, payments: i.sortedExpenses.map(payment),
                           id: i.uid, planItemID: i.planItemID, order: i.order, paidAt: i.paidAt,
                           refill: nil, leftover: nil, cardMatch: nil, payFrom: i.payFrom,
                           carriedIn: i.carriedIn, extraIn: i.extraIn, extraFromCurrent: i.extraFromCurrent,
                           systemRole: i.systemRole, linkUID: i.linkUID, planCut: i.planCut,
                           swept: i.sweptRaw, sweepEntryUID: i.sweepEntryUID,
                           sentPart: i.sentPart, sentPartAt: i.sentPartAt, skipped: i.skipped)
                  },
                  incomes: m.sortedIncomes.map {
                      Income(name: $0.name, amount: $0.amount, day: $0.expectedDay, received: $0.received,
                             receivedAt: $0.receivedAt, order: $0.order)
                  },
                  carryIn: m.carryIn, carryNote: m.carryNote, movedToSavings: m.movedToSavings)
        }
        let all = (try? context.fetch(FetchDescriptor<Expense>())) ?? []
        let subs = ((try? context.fetch(FetchDescriptor<SubscriptionItem>())) ?? []).map {
            Sub(name: $0.name, price: $0.price, cycle: $0.cycleRaw, nextRenewal: $0.nextRenewal,
                active: $0.isActive, note: $0.note, lastPaidAt: $0.lastPaidAt, lastPaidAmount: $0.lastPaidAmount,
                failedAt: $0.failedAt, keptFor: $0.keptFor, cancelledAt: $0.cancelledAt, payFromID: $0.payFromID,
                saveUpMonthly: $0.saveUpMonthly, createdAt: $0.createdAt)
        }
        let rules = ((try? context.fetch(FetchDescriptor<MerchantRule>())) ?? []).map {
            Rule(merchant: $0.merchantName, planItemID: $0.planItemID, itemName: $0.itemName)
        }
        let checks = BalanceEngine.allChecks(context).map {
            Check(date: $0.date, account: $0.accountBalance, cardOwed: $0.cardOwed, baseline: $0.isBaseline, gap: $0.gap)
        }
        let buffer = BufferLedger.entries(context).map {
            BufferLine(date: $0.date, amount: $0.amount, note: $0.note, kind: $0.kindRaw, id: $0.uid,
                       slipUID: $0.slipUID, wishUID: $0.wishUID)
        }
        let moves = Ledger.moves(context).map {
            MoveLine(id: $0.uid, date: $0.date, amount: $0.amount, note: $0.note, source: $0.source,
                     toItemUID: $0.toItemUID, fromItemUID: $0.fromItemUID,
                     bufferEntryUID: $0.bufferEntryUID, slipUID: $0.slipUID)
        }
        let slips = Recovery.slips(context).map {
            SlipLine(id: $0.uid, date: $0.date, amount: $0.amount, note: $0.note, source: $0.sourceRaw,
                     planUID: $0.planUID, dismissed: $0.isDismissed)
        }
        let plans = Recovery.plans(context).map {
            PlanLine(id: $0.uid, createdAt: $0.createdAt, total: $0.total, months: $0.months,
                     bufferPart: $0.bufferPart, bufferFirst: $0.bufferFirst, cuts: $0.cutsText,
                     unplanned: $0.unplannedPerMonth, extraPaid: $0.extraPaid, active: $0.isActive,
                     finishedAt: $0.finishedAt, celebrated: $0.celebrated)
        }
        let wishes = Wishes.all(context).map {
            Wish(id: $0.uid, name: $0.name, price: $0.price, need: $0.isNeed, due: $0.dueDate,
                 waitUntil: $0.waitUntil, monthly: $0.monthly, order: $0.order, extraSaved: $0.extraSaved,
                 createdAt: $0.createdAt, boughtAt: $0.boughtAt, droppedAt: $0.droppedAt)
        }
        let file = File(app: "Pocket Folio", version: 2, exportedAt: Date(), plan: plan, incomes: incomes,
                        months: months, unsortedPayments: all.filter { $0.item == nil }.map(payment),
                        subscriptions: subs, rules: rules, checks: checks, buffer: buffer, slips: slips,
                        plans: plans, wishes: wishes, monthStartDay: Prefs.startDay, moves: moves)

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(file)
        let stamp = Date().formatted(.iso8601.year().month().day())
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Pocket Folio backup \(stamp).json")
        try data.write(to: url, options: .atomic)
        return url
    }

    // MARK: Import

    /// Replaces everything with the backup. The file is read and checked before anything is removed.
    /// Returns how many months it had.
    @discardableResult
    static func restore(from url: URL, context: ModelContext) throws -> Int {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: url)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let file = try decoder.decode(File.self, from: data)
        guard file.app == "Pocket Folio" else { throw Failure.notPocketFolio }

        try wipe(context)

        var planIDs: [String: UUID] = [:]
        for (index, p) in file.plan.enumerated() {
            let kind = ItemKind(rawValue: p.kind) ?? .bill
            let item = PlanItem(name: p.name, group: kind.group, kind: kind, amount: p.amount, order: p.order ?? index)
            if let id = p.id { item.uid = id }
            item.refillRaw = p.refill ?? "full"
            item.leftoverRaw = p.leftover ?? "keep"
            item.cardMatch = p.cardMatch ?? ""
            item.payFrom = p.payFrom ?? ""
            item.canSkip = p.canSkip
            context.insert(item)
            planIDs[p.name] = item.uid
        }
        for (index, i) in file.incomes.enumerated() {
            context.insert(IncomeSource(name: i.name, amount: i.amount, expectedDay: i.day, order: i.order ?? index))
        }

        for m in file.months {
            let month = BudgetMonth(startDate: m.start, endDate: m.end)
            month.isClosed = m.closed
            month.carryIn = m.carryIn ?? 0
            month.carryNote = m.carryNote ?? ""
            month.movedToSavings = m.movedToSavings ?? 0
            context.insert(month)
            for (index, i) in m.items.enumerated() {
                let kind = ItemKind(rawValue: i.kind) ?? .bill
                let item = MonthItem(name: i.name, group: kind.group, kind: kind, planned: i.amount,
                                     order: i.order ?? index, planItemID: i.planItemID ?? planIDs[i.name])
                if let id = i.id { item.uid = id }
                item.isDone = i.done ?? false
                item.paidAt = i.paidAt ?? (item.isDone ? m.start : nil)
                item.payFrom = i.payFrom ?? ""
                item.carriedIn = i.carriedIn ?? 0
                item.extraIn = i.extraIn ?? 0
                item.extraFromCurrent = i.extraFromCurrent ?? 0
                item.systemRole = i.systemRole ?? ""
                item.linkUID = i.linkUID
                item.planCut = i.planCut ?? 0
                item.sweptRaw = i.swept ?? ""
                item.sweepEntryUID = i.sweepEntryUID
                item.skipped = i.skipped ?? false
                item.sentPart = i.sentPart ?? 0
                item.sentPartAt = i.sentPartAt
                context.insert(item)
                item.month = month
                for p in i.payments ?? [] {
                    let expense = Expense(amount: p.amount, merchant: p.merchant, note: p.note, date: p.date,
                                          source: p.source, card: p.card ?? "")
                    context.insert(expense)
                    expense.item = item
                }
            }
            for (index, i) in m.incomes.enumerated() {
                let income = MonthIncome(name: i.name, amount: i.amount, expectedDay: i.day, order: i.order ?? index)
                income.received = i.received ?? false
                income.receivedAt = i.receivedAt ?? (income.received ? m.start : nil)
                context.insert(income)
                income.month = month
            }
        }

        for p in file.unsortedPayments {
            context.insert(Expense(amount: p.amount, merchant: p.merchant, note: p.note, date: p.date,
                                   source: p.source, card: p.card ?? ""))
        }
        for s in file.subscriptions ?? [] {
            let sub = SubscriptionItem(name: s.name, price: s.price, cycle: BillingCycle(rawValue: s.cycle) ?? .monthly,
                                       nextRenewal: s.nextRenewal)
            sub.isActive = s.active
            sub.note = s.note
            sub.lastPaidAt = s.lastPaidAt
            sub.lastPaidAmount = s.lastPaidAmount ?? 0
            sub.failedAt = s.failedAt
            sub.keptFor = s.keptFor
            sub.cancelledAt = s.cancelledAt
            sub.payFromID = s.payFromID
            sub.saveUpMonthly = s.saveUpMonthly ?? false
            if let created = s.createdAt { sub.createdAt = created }
            context.insert(sub)
        }
        for r in file.rules ?? [] {
            context.insert(MerchantRule(merchantName: r.merchant, planItemID: r.planItemID ?? planIDs[r.itemName],
                                        itemName: r.itemName))
        }
        for c in file.checks ?? [] {
            let check = BalanceCheck(date: c.date, accountBalance: c.account, cardOwed: c.cardOwed)
            check.isBaseline = c.baseline
            check.gap = c.gap
            context.insert(check)
        }
        for b in file.buffer ?? [] {
            let entry = BufferEntry(amount: b.amount, note: b.note, kind: b.kind, date: b.date)
            if let id = b.id { entry.uid = id }
            entry.slipUID = b.slipUID
            entry.wishUID = b.wishUID
            context.insert(entry)
        }
        for m in file.moves ?? [] {
            let move = Move(amount: m.amount, source: m.source, note: m.note, date: m.date)
            move.uid = m.id
            move.toItemUID = m.toItemUID
            move.fromItemUID = m.fromItemUID
            move.bufferEntryUID = m.bufferEntryUID
            move.slipUID = m.slipUID
            context.insert(move)
        }
        for s in file.slips ?? [] {
            let slip = Slip(amount: s.amount, source: s.source, note: s.note, date: s.date)
            slip.uid = s.id
            slip.planUID = s.planUID
            slip.isDismissed = s.dismissed
            context.insert(slip)
        }
        for p in file.plans ?? [] {
            let plan = RecoveryPlan(total: p.total, months: p.months)
            plan.uid = p.id
            plan.createdAt = p.createdAt
            plan.bufferPart = p.bufferPart
            plan.bufferFirst = p.bufferFirst
            plan.cutsText = p.cuts
            plan.unplannedPerMonth = p.unplanned
            plan.extraPaid = p.extraPaid
            plan.isActive = p.active
            plan.finishedAt = p.finishedAt
            plan.celebrated = p.celebrated
            context.insert(plan)
        }
        for w in file.wishes ?? [] {
            let wish = WishItem(name: w.name, price: w.price, isNeed: w.need)
            wish.uid = w.id
            wish.dueDate = w.due
            wish.waitUntil = w.waitUntil
            wish.monthly = w.monthly
            wish.order = w.order
            wish.extraSaved = w.extraSaved
            wish.createdAt = w.createdAt
            wish.boughtAt = w.boughtAt
            wish.droppedAt = w.droppedAt
            context.insert(wish)
        }
        try context.save()

        let defaults = UserDefaults.standard
        defaults.set(true, forKey: Prefs.seededKey)
        if let day = file.monthStartDay, (1...28).contains(day) {
            defaults.set(day, forKey: Prefs.startDayKey)
        }
        Budget.convertOldKinds(context)
        Budget.ensureCurrentMonth(context)
        return file.months.count
    }

    /// Removes everything the app keeps.
    static func wipe(_ context: ModelContext) throws {
        for e in try context.fetch(FetchDescriptor<Expense>()) { context.delete(e) }
        for m in try context.fetch(FetchDescriptor<BudgetMonth>()) { context.delete(m) }
        try context.save()
        for i in try context.fetch(FetchDescriptor<MonthItem>()) { context.delete(i) }
        for i in try context.fetch(FetchDescriptor<MonthIncome>()) { context.delete(i) }
        for p in try context.fetch(FetchDescriptor<PlanItem>()) { context.delete(p) }
        for s in try context.fetch(FetchDescriptor<IncomeSource>()) { context.delete(s) }
        for r in try context.fetch(FetchDescriptor<MerchantRule>()) { context.delete(r) }
        for s in try context.fetch(FetchDescriptor<SubscriptionItem>()) { context.delete(s) }
        for c in try context.fetch(FetchDescriptor<BalanceCheck>()) { context.delete(c) }
        for b in try context.fetch(FetchDescriptor<BufferEntry>()) { context.delete(b) }
        for s in try context.fetch(FetchDescriptor<Slip>()) { context.delete(s) }
        for p in try context.fetch(FetchDescriptor<RecoveryPlan>()) { context.delete(p) }
        for w in try context.fetch(FetchDescriptor<WishItem>()) { context.delete(w) }
        for m in try context.fetch(FetchDescriptor<Move>()) { context.delete(m) }
        for a in try context.fetch(FetchDescriptor<ActivityEntry>()) { context.delete(a) }
        try context.save()
    }
}
