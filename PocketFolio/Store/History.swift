import Foundation
import SwiftData
import Observation

/// A payment exactly as it was, so a delete or an edit can be put back.
struct ExpenseSnapshot: Codable {
    var uid: UUID
    var amount: Double
    var merchant: String
    var note: String
    var date: Date
    var source: String
    var card: String
    var itemUID: UUID?

    init(_ e: Expense) {
        uid = e.uid
        amount = e.amount
        merchant = e.merchant
        note = e.note
        date = e.date
        source = e.sourceRaw
        card = e.card
        itemUID = e.item?.uid
    }
}

/// A plan item exactly as it was, so a delete can be put back.
struct PlanSnapshot: Codable {
    var uid: UUID
    var name: String
    var kind: String
    var amount: Double
    var order: Int
    var refill: String
    var leftover: String
    var cardMatch: String
    var payFrom: String

    init(_ p: PlanItem) {
        uid = p.uid
        name = p.name
        kind = p.kindRaw
        amount = p.amount
        order = p.order
        refill = p.refillRaw
        leftover = p.leftoverRaw
        cardMatch = p.cardMatch
        payFrom = p.payFrom
    }
}

/// A buffer entry exactly as it was.
struct BufferSnapshot: Codable {
    var uid: UUID
    var date: Date
    var amount: Double
    var note: String
    var kind: String

    init(_ e: BufferEntry) {
        uid = e.uid
        date = e.date
        amount = e.amount
        note = e.note
        kind = e.kindRaw
    }
}

/// An off-plan note exactly as it was.
struct SlipSnapshot: Codable {
    var uid: UUID
    var date: Date
    var amount: Double
    var note: String
    var source: String
    var planUID: UUID?
    var dismissed: Bool

    init(_ s: Slip) {
        uid = s.uid
        date = s.date
        amount = s.amount
        note = s.note
        source = s.sourceRaw
        planUID = s.planUID
        dismissed = s.isDismissed
    }
}

/// A top-up exactly as it was.
struct MoveSnapshot: Codable {
    var uid: UUID
    var date: Date
    var amount: Double
    var note: String
    var source: String
    var toItemUID: UUID?
    var fromItemUID: UUID?
    var bufferEntryUID: UUID?
    var slipUID: UUID?

    init(_ m: Move) {
        uid = m.uid
        date = m.date
        amount = m.amount
        note = m.note
        source = m.source
        toItemUID = m.toItemUID
        fromItemUID = m.fromItemUID
        bufferEntryUID = m.bufferEntryUID
        slipUID = m.slipUID
    }
}

/// One instruction for putting things back. A step in the app records the steps that undo it.
enum UndoStep: Codable {
    case deleteBufferEntry(UUID)
    case deleteSlip(UUID)
    case deleteExpense(UUID)
    case deleteWish(UUID)
    /// A month item back to not paid / not sent (payments made in the app are removed).
    case billUndo(UUID)
    case setItemDone(UUID, Bool, Date?)
    /// Adds to a pocket's "carriedIn", "extraIn" or "extraFromCurrent".
    case addToItem(UUID, String, Double)
    case setItemPlanned(UUID, Double)
    case unsortExpense(UUID)
    case restoreExpense(ExpenseSnapshot)
    case setCardMatch(UUID, String)
    case setWishBought(UUID, Date?)
    case setWishDropped(UUID, Date?)
    case setWishWait(UUID, Date?)
    case setSlipPlan(UUID, UUID?)
    case setSlipDismissed(UUID, Bool)
    /// True: the plan runs again and is built into this month. False: it stops.
    case setPlanActive(UUID, Bool)
    case removePlan(UUID)
    case setMonthClosed(UUID, Bool)
    case setMonthCarry(UUID, Double, String)
    case restorePlanItem(PlanSnapshot)
    case refreshWishes
    case addToBufferEntry(UUID, Double)
    case addToSlip(UUID, Double)
    /// Puts a buffer entry, off-plan note or top-up back exactly as it was (or back at all, if deleted).
    case restoreBufferEntry(BufferSnapshot)
    case restoreSlip(SlipSnapshot)
    case restoreMove(MoveSnapshot)
    case deleteMove(UUID)
    case addToPlanTotal(UUID, Double)
    case setBufferLinks(UUID, UUID?, UUID?)
    case restoreSubscription(SubSnapshot)
    case setItemSkipped(UUID, Bool)
}

/// A subscription exactly as it was.
struct SubSnapshot: Codable {
    var uid: UUID
    var nextRenewal: Date
    var isActive: Bool
    var lastPaidAt: Date?
    var lastPaidAmount: Double
    var lastExpenseUID: UUID?
    var failedAt: Date?
    var keptFor: Date?
    var cancelledAt: Date?

    init(_ sub: SubscriptionItem) {
        uid = sub.uid
        nextRenewal = sub.nextRenewal
        isActive = sub.isActive
        lastPaidAt = sub.lastPaidAt
        lastPaidAmount = sub.lastPaidAmount
        lastExpenseUID = sub.lastExpenseUID
        failedAt = sub.failedAt
        keptFor = sub.keptFor
        cancelledAt = sub.cancelledAt
    }
}

/// What was done, newest first, each with a way to undo it.
@Model
final class ActivityEntry {
    var uid: UUID = UUID()
    var date: Date = Date()
    var title: String = ""
    var icon: String = "arrow.uturn.backward"
    var stepsData: Data = Data()
    var undoneAt: Date?

    init(title: String, icon: String, stepsData: Data) {
        self.uid = UUID()
        self.date = Date()
        self.title = title
        self.icon = icon
        self.stepsData = stepsData
    }
}

/// The latest step, shown in the Undo bar for a few seconds.
@Observable
final class UndoCenter {
    static let shared = UndoCenter()
    var latest: ActivityEntry?
    var tick = 0
}

enum History {
    /// How long steps stay undoable from Recent changes.
    static let keepDays = 60

    /// Notes a step and shows the Undo bar.
    @discardableResult
    static func record(_ title: String, icon: String = "arrow.uturn.backward", steps: [UndoStep],
                       context: ModelContext, showBar: Bool = true) -> ActivityEntry? {
        guard !steps.isEmpty, let data = try? JSONEncoder().encode(steps) else { return nil }
        let entry = ActivityEntry(title: title, icon: icon, stepsData: data)
        context.insert(entry)
        try? context.save()
        if showBar {
            UndoCenter.shared.latest = entry
            UndoCenter.shared.tick += 1
        }
        return entry
    }

    static func entries(_ context: ModelContext) -> [ActivityEntry] {
        let descriptor = FetchDescriptor<ActivityEntry>(sortBy: [SortDescriptor(\.date, order: .reverse)])
        return (try? context.fetch(descriptor)) ?? []
    }

    /// Drops steps older than 60 days.
    static func prune(_ context: ModelContext) {
        let limit = Date().addingTimeInterval(-Double(keepDays) * 86_400)
        var changed = false
        for entry in entries(context) where entry.date < limit {
            context.delete(entry)
            changed = true
        }
        if changed { try? context.save() }
    }

    /// Puts things back as they were before the step.
    static func undo(_ entry: ActivityEntry, context: ModelContext) {
        guard entry.undoneAt == nil,
              let steps = try? JSONDecoder().decode([UndoStep].self, from: entry.stepsData) else { return }
        var refresh = false
        for step in steps {
            apply(step, context: context, refresh: &refresh)
        }
        entry.undoneAt = Date()
        try? context.save()
        if refresh { Wishes.refreshCurrentMonth(context) }
        if UndoCenter.shared.latest?.uid == entry.uid { UndoCenter.shared.latest = nil }
    }

    private static func all<T: PersistentModel>(_ type: T.Type, _ context: ModelContext) -> [T] {
        (try? context.fetch(FetchDescriptor<T>())) ?? []
    }

    private static func item(_ id: UUID, _ context: ModelContext) -> MonthItem? {
        all(MonthItem.self, context).first { $0.uid == id }
    }

    private static func wish(_ id: UUID, _ context: ModelContext) -> WishItem? {
        all(WishItem.self, context).first { $0.uid == id }
    }

    private static func apply(_ step: UndoStep, context: ModelContext, refresh: inout Bool) {
        switch step {
        case let .deleteBufferEntry(id):
            if let e = all(BufferEntry.self, context).first(where: { $0.uid == id }) { context.delete(e) }
        case let .deleteSlip(id):
            // A plan covering it shrinks too.
            if let s = all(Slip.self, context).first(where: { $0.uid == id }) { _ = Ledger.removeSlip(s, context: context) }
        case let .deleteExpense(id):
            if let e = all(Expense.self, context).first(where: { $0.uid == id }) { context.delete(e) }
        case let .deleteWish(id):
            if let w = wish(id, context) {
                for setAside in Wishes.setAsideItems(w, context: context) where !setAside.isDone {
                    context.delete(setAside)
                }
                Wishes.cancelReminder(w)
                context.delete(w)
            }
            refresh = true
        case let .billUndo(id):
            if let i = item(id, context) { Bills.undo(i, context: context) }
        case let .setItemDone(id, done, date):
            if let i = item(id, context) {
                i.isDone = done
                i.paidAt = date
            }
        case let .addToItem(id, field, amount):
            if let i = item(id, context) {
                switch field {
                case "carriedIn": i.carriedIn += amount
                case "extraFromCurrent": i.extraFromCurrent += amount
                case "sentPart": i.sentPart = max(i.sentPart + amount, 0)
                default: i.extraIn += amount
                }
            }
        case let .setItemPlanned(id, value):
            item(id, context)?.planned = value
        case let .unsortExpense(id):
            all(Expense.self, context).first(where: { $0.uid == id })?.item = nil
        case let .restoreExpense(snapshot):
            let existing = all(Expense.self, context).first { $0.uid == snapshot.uid }
            let expense = existing ?? Expense(amount: snapshot.amount, merchant: snapshot.merchant)
            if existing == nil {
                expense.uid = snapshot.uid
                context.insert(expense)
            }
            expense.amount = snapshot.amount
            expense.merchant = snapshot.merchant
            expense.note = snapshot.note
            expense.date = snapshot.date
            expense.sourceRaw = snapshot.source
            expense.card = snapshot.card
            expense.item = snapshot.itemUID.flatMap { item($0, context) }
        case let .setCardMatch(id, value):
            all(PlanItem.self, context).first(where: { $0.uid == id })?.cardMatch = value
        case let .setWishBought(id, date):
            wish(id, context)?.boughtAt = date
            refresh = true
        case let .setWishDropped(id, date):
            wish(id, context)?.droppedAt = date
            refresh = true
        case let .setWishWait(id, date):
            if let w = wish(id, context) {
                w.waitUntil = date
                if let date, date > Date() { Wishes.remind(w) }
            }
            refresh = true
        case let .setSlipPlan(id, plan):
            all(Slip.self, context).first(where: { $0.uid == id })?.planUID = plan
        case let .setSlipDismissed(id, dismissed):
            all(Slip.self, context).first(where: { $0.uid == id })?.isDismissed = dismissed
        case let .setPlanActive(id, active):
            if let plan = all(RecoveryPlan.self, context).first(where: { $0.uid == id }) {
                if active {
                    plan.isActive = true
                    plan.finishedAt = nil
                    Recovery.apply(plan, to: Budget.ensureCurrentMonth(context), context: context)
                } else {
                    Recovery.stop(plan, context: context)
                }
            }
        case let .removePlan(id):
            if let plan = all(RecoveryPlan.self, context).first(where: { $0.uid == id }) {
                Recovery.stop(plan, context: context)
                // Refills already sent stay as they are; the plan itself goes.
                context.delete(plan)
            }
        case let .setMonthClosed(id, closed):
            all(BudgetMonth.self, context).first(where: { $0.uid == id })?.isClosed = closed
        case let .setMonthCarry(id, carry, note):
            if let m = all(BudgetMonth.self, context).first(where: { $0.uid == id }) {
                m.carryIn = carry
                m.carryNote = note
            }
        case let .restorePlanItem(snapshot):
            if all(PlanItem.self, context).first(where: { $0.uid == snapshot.uid }) == nil {
                let kind = ItemKind(rawValue: snapshot.kind) ?? .bill
                let p = PlanItem(name: snapshot.name, group: kind.group, kind: kind,
                                 amount: snapshot.amount, order: snapshot.order)
                p.uid = snapshot.uid
                p.refillRaw = snapshot.refill
                p.leftoverRaw = snapshot.leftover
                p.cardMatch = snapshot.cardMatch
                p.payFrom = snapshot.payFrom
                context.insert(p)
            }
        case .refreshWishes:
            refresh = true
        case let .addToBufferEntry(id, amount):
            if let e = all(BufferEntry.self, context).first(where: { $0.uid == id }) { e.amount += amount }
        case let .addToSlip(id, amount):
            if let s = all(Slip.self, context).first(where: { $0.uid == id }) { s.amount += amount }
        case let .restoreBufferEntry(snapshot):
            let entry = all(BufferEntry.self, context).first { $0.uid == snapshot.uid }
                ?? { () -> BufferEntry in
                    let made = BufferEntry(amount: snapshot.amount, note: snapshot.note, kind: snapshot.kind)
                    made.uid = snapshot.uid
                    context.insert(made)
                    return made
                }()
            entry.amount = snapshot.amount
            entry.note = snapshot.note
            entry.kindRaw = snapshot.kind
            entry.date = snapshot.date
        case let .restoreSlip(snapshot):
            let slip = all(Slip.self, context).first { $0.uid == snapshot.uid }
                ?? { () -> Slip in
                    let made = Slip(amount: snapshot.amount, source: snapshot.source, note: snapshot.note)
                    made.uid = snapshot.uid
                    context.insert(made)
                    return made
                }()
            slip.amount = snapshot.amount
            slip.note = snapshot.note
            slip.sourceRaw = snapshot.source
            slip.date = snapshot.date
            slip.planUID = snapshot.planUID
            slip.isDismissed = snapshot.dismissed
        case let .restoreMove(snapshot):
            let move = all(Move.self, context).first { $0.uid == snapshot.uid }
                ?? { () -> Move in
                    let made = Move(amount: snapshot.amount, source: snapshot.source)
                    made.uid = snapshot.uid
                    context.insert(made)
                    return made
                }()
            move.amount = snapshot.amount
            move.note = snapshot.note
            move.source = snapshot.source
            move.date = snapshot.date
            move.toItemUID = snapshot.toItemUID
            move.fromItemUID = snapshot.fromItemUID
            move.bufferEntryUID = snapshot.bufferEntryUID
            move.slipUID = snapshot.slipUID
        case let .deleteMove(id):
            if let m = all(Move.self, context).first(where: { $0.uid == id }) { context.delete(m) }
        case let .addToPlanTotal(id, amount):
            if let p = all(RecoveryPlan.self, context).first(where: { $0.uid == id }) { p.total += amount }
        case let .setBufferLinks(id, slip, wish):
            if let e = all(BufferEntry.self, context).first(where: { $0.uid == id }) {
                e.slipUID = slip
                e.wishUID = wish
            }
        case let .setItemSkipped(id, value):
            item(id, context)?.skipped = value
        case let .restoreSubscription(snap):
            if let sub = all(SubscriptionItem.self, context).first(where: { $0.uid == snap.uid }) {
                sub.nextRenewal = snap.nextRenewal
                sub.isActive = snap.isActive
                sub.lastPaidAt = snap.lastPaidAt
                sub.lastPaidAmount = snap.lastPaidAmount
                sub.lastExpenseUID = snap.lastExpenseUID
                sub.failedAt = snap.failedAt
                sub.keptFor = snap.keptFor
                sub.cancelledAt = snap.cancelledAt
            }
        }
    }

    // MARK: Ready-made recipes

    /// Undo for a payment that's about to be deleted. A pocket in a closed month passes the change on.
    static func deletedPayment(_ e: Expense, context: ModelContext) {
        let label = e.merchant.isEmpty ? "a payment" : e.merchant
        var steps: [UndoStep] = [.restoreExpense(ExpenseSnapshot(e))]
        if let item = e.item {
            steps += Ledger.propagate(item, delta: e.amount, context: context)
        }
        record("Deleted \(Money.aed(e.amount)) at \(label)", icon: "trash", steps: steps, context: context)
    }
}
