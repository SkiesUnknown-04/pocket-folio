import Foundation
import SwiftData

/// The history of one account (the buffer, or a pocket like Cyber) built from what's stored,
/// and the edits that change it. Every edit returns the steps that undo it.
enum Ledger {
    enum Kind {
        /// Money kept from last month.
        case carried(MonthItem)
        /// Sent on payday (pockets), or a refill / set-aside sent to the buffer.
        case sent(MonthItem)
        case move(Move)
        /// Top-ups from before they were logged one by one.
        case olderTopUps(MonthItem)
        case payment(Expense)
        case bufferEntry(BufferEntry)
        /// For information only.
        case info
    }

    struct Line: Identifiable {
        let id: String
        let date: Date
        let title: String
        let detail: String
        /// Money in is positive, money out negative.
        let amount: Double
        let kind: Kind
        let icon: String
    }

    struct Section: Identifiable {
        let id: UUID
        let title: String
        let lines: [Line]
        /// What the account had at the end (or has now).
        let closing: Double?
    }

    // MARK: Reading

    static func moves(_ context: ModelContext) -> [Move] {
        (try? context.fetch(FetchDescriptor<Move>(sortBy: [SortDescriptor(\.date, order: .reverse)]))) ?? []
    }

    private static func itemName(_ id: UUID?, context: ModelContext) -> String {
        guard let id else { return "another pocket" }
        for month in Budget.allMonths(context) {
            if let item = (month.items ?? []).first(where: { $0.uid == id }) { return item.name }
        }
        return "another pocket"
    }

    private static func sourceName(_ move: Move, context: ModelContext) -> String {
        switch move.source {
        case "pocket": return itemName(move.fromItemUID, context: context)
        case "current": return "the current account"
        default: return "the buffer"
        }
    }

    /// A pocket's history, month by month, newest first.
    static func pocketHistory(planItemID: UUID, context: ModelContext) -> [Section] {
        let allMoves = moves(context)
        let months = Budget.allMonths(context)
        var out: [Section] = []
        for (index, month) in months.enumerated() {
            guard let item = (month.items ?? []).first(where: { $0.planItemID == planItemID && $0.kind.isPocket }) else { continue }
            var lines: [Line] = []
            if abs(item.carriedIn) > 0.004 {
                let previous = index + 1 < months.count ? Budget.title(for: months[index + 1]) : "last month"
                lines.append(Line(id: "carried-\(item.uid)", date: month.startDate,
                                  title: item.carriedIn > 0 ? "Kept from \(previous)" : "Started short from \(previous)",
                                  detail: "Month start", amount: item.carriedIn, kind: .carried(item), icon: "arrow.turn.down.right"))
            }
            if item.isDone {
                lines.append(Line(id: "sent-\(item.uid)", date: item.paidAt ?? month.startDate, title: "Sent on payday",
                                  detail: "From the current account", amount: item.planned, kind: .sent(item),
                                  icon: "arrow.down.circle"))
            }
            var explained = 0.0
            for move in allMoves where move.toItemUID == item.uid {
                explained += move.amount
                lines.append(Line(id: "move-in-\(move.uid)", date: move.date, title: "Topped up from \(sourceName(move, context: context))",
                                  detail: move.note, amount: move.amount, kind: .move(move), icon: "arrow.up.circle"))
            }
            for move in allMoves where move.fromItemUID == item.uid {
                explained -= move.amount
                lines.append(Line(id: "move-out-\(move.uid)", date: move.date, title: "Given to \(itemName(move.toItemUID, context: context))",
                                  detail: move.note, amount: -move.amount, kind: .move(move), icon: "arrow.right.circle"))
            }
            let older = item.extraIn - explained
            if abs(older) > 0.004 {
                lines.append(Line(id: "older-\(item.uid)", date: month.startDate, title: older > 0 ? "Top-ups" : "Given to other pockets",
                                  detail: "Added before top-ups were logged one by one", amount: older,
                                  kind: .olderTopUps(item), icon: "arrow.up.circle"))
            }
            for expense in item.expenses ?? [] {
                let source = PaymentSource(raw: expense.sourceRaw)
                lines.append(Line(id: "pay-\(expense.uid)", date: expense.date,
                                  title: expense.merchant.isEmpty ? "Payment" : expense.merchant,
                                  detail: source?.label ?? "", amount: -expense.amount, kind: .payment(expense),
                                  icon: expense.sourceRaw == "pocketUpdate" ? "arrow.triangle.2.circlepath" : "creditcard"))
            }
            if month.isClosed && item.sweptRaw == "buffer" && abs(item.pocketLeft) > 0.004 {
                lines.append(Line(id: "swept-\(item.uid)", date: month.endDate.addingTimeInterval(-60),
                                  title: "Leftover moved to the buffer", detail: "Month end",
                                  amount: -item.pocketLeft, kind: .info, icon: "shield"))
            }
            lines.sort { $0.date > $1.date }
            let isOpen = !month.isClosed
            let closing = month.isClosed && item.sweptRaw == "buffer" ? 0 : item.pocketLeft
            out.append(Section(id: month.uid, title: Budget.title(for: month) + (isOpen ? " · now" : ""),
                               lines: lines, closing: closing))
        }
        return out
    }

    /// The buffer's history, newest first.
    static func bufferHistory(_ context: ModelContext) -> [Line] {
        let allMoves = moves(context)
        var lines: [Line] = []
        for entry in BufferLedger.entries(context) {
            if let move = allMoves.first(where: { $0.bufferEntryUID == entry.uid }) {
                lines.append(Line(id: "entry-\(entry.uid)", date: entry.date,
                                  title: "Topped up \(itemName(move.toItemUID, context: context))",
                                  detail: move.note, amount: entry.amount, kind: .move(move), icon: "arrow.up.circle"))
            } else {
                lines.append(Line(id: "entry-\(entry.uid)", date: entry.date,
                                  title: entry.note.isEmpty ? "Buffer" : entry.note,
                                  detail: kindLabel(entry.kindRaw), amount: entry.amount, kind: .bufferEntry(entry),
                                  icon: entry.amount >= 0 ? "arrow.down.circle" : "arrow.up.circle"))
            }
        }
        for item in BufferLedger.sentItems(context) {
            let title = item.systemRole == Roles.purchase ? "Set aside for \(item.name)" : "Back-on-track refill"
            lines.append(Line(id: "sent-\(item.uid)", date: item.paidAt ?? item.month?.startDate ?? Date(),
                              title: title, detail: "Sent on payday", amount: item.planned, kind: .sent(item),
                              icon: "arrow.down.circle"))
        }
        return lines.sorted { $0.date > $1.date }
    }

    private static func kindLabel(_ kind: String) -> String {
        switch kind {
        case "start": return "Starting balance"
        case "adjust": return "Matched to the bank"
        case "sweep": return "Month end"
        case "cover": return "Taken out"
        case "purchase", "bought": return "Bought"
        default: return ""
        }
    }

    // MARK: Changes that carry on

    /// When a closed month's pocket changes by `delta`, the change follows its leftover:
    /// into the next month (and on), or into the buffer entry it went to.
    static func propagate(_ item: MonthItem, delta: Double, context: ModelContext) -> [UndoStep] {
        guard abs(delta) > 0.004, item.kind.isPocket, let month = item.month, month.isClosed else { return [] }
        switch item.sweptRaw {
        case "buffer":
            guard let id = item.sweepEntryUID,
                  let entry = BufferLedger.entries(context).first(where: { $0.uid == id }) else { return [] }
            entry.amount += delta
            return [.addToBufferEntry(id, -delta)]
        case "keep":
            guard let next = Budget.month(containing: month.endDate, in: context),
                  let nextItem = next.sortedItems.first(where: { $0.planItemID == item.planItemID && $0.kind.isPocket })
            else { return [] }
            nextItem.carriedIn += delta
            return [.addToItem(nextItem.uid, "carriedIn", -delta)] + propagate(nextItem, delta: delta, context: context)
        default:
            return []
        }
    }

    // MARK: Edits

    /// A different amount for money kept from last month.
    static func setCarried(_ item: MonthItem, to value: Double, context: ModelContext) -> [UndoStep] {
        let delta = value - item.carriedIn
        item.carriedIn = value
        return [.addToItem(item.uid, "carriedIn", -delta)] + propagate(item, delta: delta, context: context)
    }

    /// A different amount for what was sent (to a pocket, or to the buffer).
    static func setSent(_ item: MonthItem, to value: Double, context: ModelContext) -> [UndoStep] {
        let old = item.planned
        item.planned = value
        var steps: [UndoStep] = [.setItemPlanned(item.uid, old)]
        if item.isDone { steps += propagate(item, delta: value - old, context: context) }
        return steps
    }

    /// Wasn't actually sent.
    static func unsend(_ item: MonthItem, context: ModelContext) -> [UndoStep] {
        let sentAmount = item.isDone ? item.planned : 0
        let steps: [UndoStep] = [.setItemDone(item.uid, item.isDone, item.paidAt)]
        Bills.undo(item, context: context)
        return steps + propagate(item, delta: -sentAmount, context: context)
    }

    static func setOlderTopUps(_ item: MonthItem, to value: Double, current: Double, context: ModelContext) -> [UndoStep] {
        let delta = value - current
        item.extraIn += delta
        return [.addToItem(item.uid, "extraIn", -delta)] + propagate(item, delta: delta, context: context)
    }

    private static func monthItem(_ id: UUID?, context: ModelContext) -> MonthItem? {
        guard let id else { return nil }
        for month in Budget.allMonths(context) {
            if let item = (month.items ?? []).first(where: { $0.uid == id }) { return item }
        }
        return nil
    }

    /// A different amount, note or date for a top-up. Everything linked to it follows.
    static func editMove(_ move: Move, amount: Double, note: String, date: Date, context: ModelContext) -> [UndoStep] {
        var steps: [UndoStep] = [.restoreMove(MoveSnapshot(move))]
        let delta = amount - move.amount
        if abs(delta) > 0.004 {
            if let to = monthItem(move.toItemUID, context: context) {
                to.extraIn += delta
                steps.append(.addToItem(to.uid, "extraIn", -delta))
                if move.source == "current" {
                    to.extraFromCurrent += delta
                    steps.append(.addToItem(to.uid, "extraFromCurrent", -delta))
                }
                steps += propagate(to, delta: delta, context: context)
            }
            if let from = monthItem(move.fromItemUID, context: context) {
                from.extraIn -= delta
                steps.append(.addToItem(from.uid, "extraIn", delta))
                steps += propagate(from, delta: -delta, context: context)
            }
            if let id = move.bufferEntryUID {
                steps.append(.addToBufferEntry(id, delta))
                BufferLedger.entries(context).first { $0.uid == id }?.amount -= delta
            }
            if let id = move.slipUID, let slip = Recovery.slips(context).first(where: { $0.uid == id }) {
                steps += changeSlip(slip, to: slip.amount + delta, context: context)
            }
        }
        move.amount = amount
        move.note = note
        move.date = date
        try? context.save()
        return steps
    }

    /// Takes a top-up out completely: the pockets, the buffer and the off-plan note go back.
    static func deleteMove(_ move: Move, context: ModelContext) -> [UndoStep] {
        var steps: [UndoStep] = []
        if let id = move.bufferEntryUID, let entry = BufferLedger.entries(context).first(where: { $0.uid == id }) {
            steps.append(.restoreBufferEntry(BufferSnapshot(entry)))
            context.delete(entry)
        }
        if let id = move.slipUID, let slip = Recovery.slips(context).first(where: { $0.uid == id }) {
            steps += removeSlip(slip, context: context)
        }
        if let to = monthItem(move.toItemUID, context: context) {
            to.extraIn -= move.amount
            steps.append(.addToItem(to.uid, "extraIn", move.amount))
            if move.source == "current" {
                to.extraFromCurrent -= move.amount
                steps.append(.addToItem(to.uid, "extraFromCurrent", move.amount))
            }
            steps += propagate(to, delta: -move.amount, context: context)
        }
        if let from = monthItem(move.fromItemUID, context: context) {
            from.extraIn += move.amount
            steps.append(.addToItem(from.uid, "extraIn", -move.amount))
            steps += propagate(from, delta: move.amount, context: context)
        }
        steps.append(.restoreMove(MoveSnapshot(move)))
        context.delete(move)
        try? context.save()
        return steps
    }

    // MARK: Off-plan notes that follow the buffer

    /// The off-plan note a buffer entry made. Older entries weren't linked, so they're matched
    /// by amount and time (they were saved together).
    static func linkedSlip(_ entry: BufferEntry, context: ModelContext) -> Slip? {
        let slips = Recovery.slips(context)
        if let id = entry.slipUID { return slips.first { $0.uid == id } }
        guard entry.amount < 0 else { return nil }
        let linkedElsewhere = Set(BufferLedger.entries(context).compactMap(\.slipUID))
            .union(moves(context).compactMap(\.slipUID))
        return slips.first {
            $0.sourceRaw == "buffer" && !linkedElsewhere.contains($0.uid)
                && abs($0.amount + entry.amount) < 0.01 && abs($0.date.timeIntervalSince(entry.date)) < 120
        }
    }

    /// The thing to buy a buffer entry paid for.
    static func linkedWish(_ entry: BufferEntry, context: ModelContext) -> WishItem? {
        let wishes = Wishes.all(context)
        if let id = entry.wishUID { return wishes.first { $0.uid == id } }
        guard entry.kindRaw == "purchase" || entry.kindRaw == "bought" else { return nil }
        return wishes.first {
            entry.note == "Bought \($0.name)" && abs(($0.boughtAt ?? .distantPast).timeIntervalSince(entry.date)) < 120
        }
    }

    /// Changes an off-plan amount; a plan covering it changes by the same.
    static func changeSlip(_ slip: Slip, to amount: Double, context: ModelContext) -> [UndoStep] {
        let delta = amount - slip.amount
        guard abs(delta) > 0.004 else { return [] }
        var steps: [UndoStep] = [.addToSlip(slip.uid, -delta)]
        slip.amount = amount
        if let id = slip.planUID, let plan = Recovery.plans(context).first(where: { $0.uid == id }) {
            plan.total = max(plan.total + delta, 0)
            steps.append(.addToPlanTotal(id, -delta))
            steps += stopIfCovered(plan, context: context)
        }
        return steps
    }

    /// Removes an off-plan note: it no longer counts toward "to win back", and a plan covering it shrinks.
    static func removeSlip(_ slip: Slip, context: ModelContext) -> [UndoStep] {
        var steps: [UndoStep] = [.restoreSlip(SlipSnapshot(slip))]
        if let id = slip.planUID, let plan = Recovery.plans(context).first(where: { $0.uid == id }) {
            plan.total = max(plan.total - slip.amount, 0)
            steps.append(.addToPlanTotal(id, slip.amount))
            steps += stopIfCovered(plan, context: context)
        }
        context.delete(slip)
        return steps
    }

    /// A plan with nothing left to win back stops (pockets go back to normal), without a celebration.
    private static func stopIfCovered(_ plan: RecoveryPlan, context: ModelContext) -> [UndoStep] {
        guard plan.isActive, Recovery.remaining(plan, context: context) <= 0.5 else { return [] }
        Recovery.stop(plan, context: context)
        plan.finishedAt = Date()
        plan.celebrated = true
        return [.setPlanActive(plan.uid, true)]
    }

    static func editBufferEntry(_ entry: BufferEntry, amount: Double, note: String, date: Date,
                                context: ModelContext) -> [UndoStep] {
        var steps: [UndoStep] = [.restoreBufferEntry(BufferSnapshot(entry)), .setBufferLinks(entry.uid, entry.slipUID, entry.wishUID)]
        if let slip = linkedSlip(entry, context: context) {
            entry.slipUID = slip.uid
            // Money out of the buffer is what there is to win back.
            if amount < 0 {
                steps += changeSlip(slip, to: -amount, context: context)
            } else {
                steps += removeSlip(slip, context: context)
                entry.slipUID = nil
            }
        }
        entry.amount = amount
        entry.note = note
        entry.date = date
        try? context.save()
        return steps
    }

    static func deleteBufferEntry(_ entry: BufferEntry, context: ModelContext) -> [UndoStep] {
        var steps: [UndoStep] = []
        // Taking back a purchase (or money taken out) also takes back what there was to win back.
        if let slip = linkedSlip(entry, context: context) {
            steps += removeSlip(slip, context: context)
        }
        if let wish = linkedWish(entry, context: context) {
            if entry.kindRaw == "bought" {
                // Bought with money saved up: it goes back on the list, with its money still set aside.
                steps.append(.setWishBought(wish.uid, wish.boughtAt))
                wish.boughtAt = nil
            } else {
                // Bought straight from the buffer: it's gone.
                steps.append(.setWishDropped(wish.uid, wish.droppedAt))
                wish.droppedAt = Date()
            }
        }
        // A month-end leftover that's deleted no longer has anywhere to carry changes to.
        for month in Budget.allMonths(context) {
            for item in month.items ?? [] where item.sweepEntryUID == entry.uid {
                item.sweepEntryUID = nil
            }
        }
        steps.append(.restoreBufferEntry(BufferSnapshot(entry)))
        steps.append(.setBufferLinks(entry.uid, entry.slipUID, entry.wishUID))
        context.delete(entry)
        try? context.save()
        return steps
    }
}
