import Foundation
import SwiftData

/// The three parts of the budget, in the order they appear everywhere.
enum ItemGroup: String, CaseIterable, Identifiable {
    case fixed, pockets, separate

    var id: String { rawValue }

    var title: String {
        switch self {
        case .fixed: return "Bills & transfers"
        case .pockets: return "Pockets & savings"
        case .separate: return "Limits"
        }
    }

    var shortTitle: String {
        switch self {
        case .fixed: return "Bills"
        case .pockets: return "Pockets"
        case .separate: return "Limits"
        }
    }

    /// The kinds an item in this group can be.
    var kinds: [ItemKind] {
        switch self {
        case .fixed: return [.bill, .transfer]
        case .pockets: return [.pocket, .savings]
        case .separate: return [.limit]
        }
    }
}

enum ItemKind: String, CaseIterable, Identifiable {
    case bill, transfer, pocket, savings, limit
    /// Older names, converted to the ones above when the app opens.
    case tracked, spending, budget

    var id: String { rawValue }

    /// The five kinds you can pick from.
    static let choices: [ItemKind] = [.bill, .transfer, .pocket, .savings, .limit]

    /// What an older kind means now.
    var role: ItemKind {
        switch self {
        case .tracked, .budget: return .limit
        case .spending: return .pocket
        default: return self
        }
    }

    var label: String {
        switch role {
        case .bill: return "Bill"
        case .transfer: return "Transfer"
        case .pocket: return "Pocket"
        case .savings: return "Savings"
        default: return "Limit"
        }
    }

    var explanation: String {
        switch role {
        case .bill: return "Paid once a month, like rent or a loan."
        case .transfer: return "Sent once and done, like money you hand over. Not tracked after."
        case .pocket: return "Its own account. You send money on payday, then it goes down as you spend."
        case .savings: return "Moved to savings and left alone."
        default: return "Stays in your current account, with a cap you try not to pass."
        }
    }

    var group: ItemGroup {
        switch role {
        case .bill, .transfer: return .fixed
        case .pocket, .savings: return .pockets
        default: return .separate
        }
    }

    /// Spending is logged against it through the month.
    var isFlexible: Bool { role == .pocket || role == .limit }

    /// Paid or moved in one go: a bill, a transfer or a savings transfer.
    var isOneOff: Bool { role == .bill || role == .transfer || role == .savings }

    var isPocket: Bool { role == .pocket }

    /// Goes out on payday: everything except limits.
    var isSent: Bool { isOneOff || isPocket }

    /// "Pay", "Send", "Move".
    var verb: String {
        switch role {
        case .bill: return "Pay"
        case .savings: return "Move"
        default: return "Send"
        }
    }
}

/// Items the app adds by itself (they have no plan item).
enum Roles {
    static let refillBuffer = "refill-buffer"
    static let refillSavings = "refill-savings"
    static let purchase = "purchase"
}

// MARK: - The plan (the template each new month is copied from)

@Model
final class PlanItem {
    var uid: UUID = UUID()
    var name: String = ""
    var groupRaw: String = "fixed"
    var kindRaw: String = "bill"
    var amount: Double = 0
    var order: Int = 0
    /// Pockets: "full" sends the whole amount each payday, "topUp" only fills it back up to the amount.
    var refillRaw: String = "full"
    /// Pockets: what happens to money left at month end, "keep" or "buffer".
    var leftoverRaw: String = "keep"
    /// Pockets: a card's last 4 digits (or its Wallet name); its payments go straight in.
    var cardMatch: String = ""
    /// The income that pays for it (its name). Empty means the first income.
    var payFrom: String = ""
    /// Whether a tight month can go without it. Nil means the usual for its kind.
    var canSkip: Bool?

    /// Optional: counted, but a month can pass without it. Pockets and savings unless set otherwise.
    var isOptional: Bool { canSkip ?? (kind.isPocket || kind.role == .savings) }

    init(name: String, group: ItemGroup, kind: ItemKind, amount: Double = 0, order: Int = 0) {
        self.uid = UUID()
        self.name = name
        self.groupRaw = kind.group.rawValue
        self.kindRaw = kind.rawValue
        self.amount = amount
        self.order = order
    }

    var group: ItemGroup {
        get { ItemGroup(rawValue: groupRaw) ?? .fixed }
        set { groupRaw = newValue.rawValue }
    }

    var kind: ItemKind {
        get { ItemKind(rawValue: kindRaw) ?? .bill }
        set {
            kindRaw = newValue.rawValue
            groupRaw = newValue.group.rawValue
        }
    }

    var refillsToLimit: Bool {
        get { refillRaw == "topUp" }
        set { refillRaw = newValue ? "topUp" : "full" }
    }

    var leftoverToBuffer: Bool {
        get { leftoverRaw == "buffer" }
        set { leftoverRaw = newValue ? "buffer" : "keep" }
    }
}

@Model
final class IncomeSource {
    var uid: UUID = UUID()
    var name: String = ""
    var amount: Double = 0
    var expectedDay: Int = 25
    var order: Int = 0

    init(name: String, amount: Double = 0, expectedDay: Int, order: Int) {
        self.uid = UUID()
        self.name = name
        self.amount = amount
        self.expectedDay = expectedDay
        self.order = order
    }
}

// MARK: - Months

@Model
final class BudgetMonth {
    var uid: UUID = UUID()
    var startDate: Date = Date()
    /// The first moment of the next month (exclusive).
    var endDate: Date = Date()
    var isClosed: Bool = false
    var movedToSavings: Double = 0
    /// Money carried in from the month before: positive is extra, negative is a shortfall.
    var carryIn: Double = 0
    var carryNote: String = ""

    @Relationship(deleteRule: .cascade, inverse: \MonthItem.month)
    var items: [MonthItem]? = []

    @Relationship(deleteRule: .cascade, inverse: \MonthIncome.month)
    var incomes: [MonthIncome]? = []

    init(startDate: Date, endDate: Date) {
        self.uid = UUID()
        self.startDate = startDate
        self.endDate = endDate
    }

    var sortedItems: [MonthItem] {
        (items ?? []).sorted { $0.order < $1.order }
    }

    func items(in group: ItemGroup) -> [MonthItem] {
        sortedItems.filter { $0.group == group }
    }

    var sortedIncomes: [MonthIncome] {
        (incomes ?? []).sorted { $0.order < $1.order }
    }
}

@Model
final class MonthItem {
    var uid: UUID = UUID()
    /// The plan item it was copied from, so months can be compared.
    var planItemID: UUID?
    var name: String = ""
    var groupRaw: String = "fixed"
    var kindRaw: String = "bill"
    var planned: Double = 0
    var order: Int = 0
    /// A bill marked paid, or a savings transfer marked moved.
    var isDone: Bool = false
    /// When the bill was marked paid (or the pocket's money sent).
    var paidAt: Date?
    var month: BudgetMonth?
    /// Pockets: money kept from last month.
    var carriedIn: Double = 0
    /// Pockets: top-ups during the month (negative when it gave money to another pocket).
    var extraIn: Double = 0
    /// Pockets: the part of the top-ups that came from the current account.
    var extraFromCurrent: Double = 0
    /// The income that pays for it (its name).
    var payFrom: String = ""
    /// Set for items the app adds: a back-on-track refill or money set aside for something to buy.
    var systemRole: String = ""
    /// The plan or the thing to buy a system item belongs to.
    var linkUID: UUID?
    /// How much a back-on-track plan lowered it this month.
    var planCut: Double = 0
    /// Pockets: where the leftover went when the month closed, "keep" or "buffer".
    var sweptRaw: String = ""
    /// Pockets: part of this month's money already sent, when there wasn't enough for all of it.
    var sentPart: Double = 0
    var sentPartAt: Date?
    /// Left out this month (a tight month). It isn't carried into the next.
    var skipped: Bool = false
    /// Pockets: the buffer entry the leftover went into.
    var sweepEntryUID: UUID?

    @Relationship(deleteRule: .cascade, inverse: \Expense.item)
    var expenses: [Expense]? = []

    init(name: String, group: ItemGroup, kind: ItemKind, planned: Double, order: Int, planItemID: UUID?) {
        self.uid = UUID()
        self.name = name
        self.groupRaw = kind.group.rawValue
        self.kindRaw = kind.rawValue
        self.planned = planned
        self.order = order
        self.planItemID = planItemID
    }

    var group: ItemGroup {
        get { ItemGroup(rawValue: groupRaw) ?? .fixed }
        set { groupRaw = newValue.rawValue }
    }

    var kind: ItemKind {
        get { ItemKind(rawValue: kindRaw) ?? .bill }
        set {
            kindRaw = newValue.rawValue
            groupRaw = newValue.group.rawValue
        }
    }

    var isSystem: Bool { !systemRole.isEmpty }

    var sortedExpenses: [Expense] {
        (expenses ?? []).sorted { $0.date > $1.date }
    }

    /// The total of payments logged against it.
    var logged: Double {
        (expenses ?? []).reduce(0) { $0 + $1.amount }
    }

    /// What counts as spent: logged payments, or the planned amount once a bill is marked paid.
    var spent: Double {
        if kind.isOneOff {
            return logged > 0 ? logged : (isDone ? planned : 0)
        }
        return logged
    }

    var left: Double { kind.isPocket ? pocketLeft : planned - spent }

    /// Pockets: what was sent this month.
    var sent: Double { isDone ? planned : min(max(sentPart, 0), planned) }

    /// Pockets: still to send this month.
    var toSend: Double { isDone || skipped ? 0 : max(planned - sentPart, 0) }

    /// What's still needed for the whole amount, skipped or not.
    var stillNeeds: Double { isDone ? 0 : max(planned - sentPart, 0) }

    /// Pockets: everything that goes in this month (kept, sent and top-ups).
    var cap: Double { carriedIn + (skipped && !isDone ? sent : planned) + extraIn }

    /// Pockets: what's in the pocket's account now.
    var pocketLeft: Double { carriedIn + sent + extraIn - logged }

    /// What left the current account for it. A pocket's spending comes out of its own account.
    var outflow: Double {
        if kind.isPocket { return sent + extraFromCurrent }
        return spent
    }

    /// Payments that came from the bank (alerts, statement, Wallet), not from marking it paid in the app.
    var loggedFromBank: Double {
        (expenses ?? []).filter { $0.sourceRaw != "billPay" }.reduce(0) { $0 + $1.amount }
    }
}

@Model
final class MonthIncome {
    var uid: UUID = UUID()
    var name: String = ""
    var amount: Double = 0
    var expectedDay: Int = 25
    var received: Bool = false
    /// When it was ticked as received (used by the balance check).
    var receivedAt: Date?
    var order: Int = 0
    var month: BudgetMonth?

    init(name: String, amount: Double, expectedDay: Int, order: Int) {
        self.uid = UUID()
        self.name = name
        self.amount = amount
        self.expectedDay = expectedDay
        self.order = order
    }
}

@Model
final class Expense {
    var uid: UUID = UUID()
    var amount: Double = 0
    var merchant: String = ""
    var note: String = ""
    var date: Date = Date()
    /// "manual" or "applePay".
    var sourceRaw: String = "manual"
    var card: String = ""
    /// Nil until the payment is sorted into an item.
    var item: MonthItem?

    init(amount: Double, merchant: String, note: String = "", date: Date = Date(), source: String = "manual", card: String = "") {
        self.uid = UUID()
        self.amount = amount
        self.merchant = merchant
        self.note = note
        self.date = date
        self.sourceRaw = source
        self.card = card
    }
}

enum BillingCycle: String, CaseIterable, Identifiable {
    case weekly, monthly, quarterly, yearly

    var id: String { rawValue }

    var label: String {
        switch self {
        case .weekly: return "Weekly"
        case .monthly: return "Monthly"
        case .quarterly: return "Every 3 months"
        case .yearly: return "Yearly"
        }
    }

    var shortLabel: String {
        switch self {
        case .weekly: return "week"
        case .monthly: return "month"
        case .quarterly: return "3 months"
        case .yearly: return "year"
        }
    }

    var component: Calendar.Component {
        switch self {
        case .weekly: return .day
        case .monthly, .quarterly: return .month
        case .yearly: return .year
        }
    }

    var step: Int {
        switch self {
        case .weekly: return 7
        case .monthly: return 1
        case .quarterly: return 3
        case .yearly: return 1
        }
    }
}

/// A subscription paid from the Cyber pocket.
@Model
final class SubscriptionItem {
    var uid: UUID = UUID()
    var name: String = ""
    var price: Double = 0
    var cycleRaw: String = "monthly"
    var nextRenewal: Date = Date()
    var isActive: Bool = true
    var note: String = ""
    /// The last renewal that was paid.
    var lastPaidAt: Date?
    var lastPaidAmount: Double = 0
    /// The payment "Paid" added by hand, so a bank alert for the same renewal can replace it.
    var lastExpenseUID: UUID?
    /// The last payment didn't go through (not enough money, declined) and needs another try.
    var failedAt: Date?
    /// The renewal date it was already decided to keep it for.
    var keptFor: Date?
    var cancelledAt: Date?
    /// The plan item (pocket or limit) it's paid from. Nil means the Cyber pocket.
    var payFromID: UUID?
    /// For yearly or 3-monthly ones: count a month's share as kept each month.
    var saveUpMonthly: Bool = false
    var createdAt: Date = Date()

    var yearlyCost: Double { monthlyCost * 12 }

    init(name: String, price: Double, cycle: BillingCycle, nextRenewal: Date) {
        self.uid = UUID()
        self.name = name
        self.price = price
        self.cycleRaw = cycle.rawValue
        self.nextRenewal = nextRenewal
    }

    var cycle: BillingCycle {
        get { BillingCycle(rawValue: cycleRaw) ?? .monthly }
        set { cycleRaw = newValue.rawValue }
    }

    /// What it costs per month on average.
    var monthlyCost: Double {
        switch cycle {
        case .weekly: return price * 52 / 12
        case .monthly: return price
        case .quarterly: return price / 3
        case .yearly: return price / 12
        }
    }
}

/// "ENOC always goes in Car Costs."
@Model
final class MerchantRule {
    var uid: UUID = UUID()
    var merchantKey: String = ""
    var merchantName: String = ""
    var planItemID: UUID?
    var itemName: String = ""

    init(merchantName: String, planItemID: UUID?, itemName: String) {
        self.uid = UUID()
        self.merchantName = merchantName
        self.merchantKey = Budget.merchantKey(merchantName)
        self.planItemID = planItemID
        self.itemName = itemName
    }
}

/// What the bank showed at a moment in time. A starting point (isBaseline) is what later checks compare with.
@Model
final class BalanceCheck {
    var uid: UUID = UUID()
    var date: Date = Date()
    var accountBalance: Double = 0
    var cardOwed: Double = 0
    var isBaseline: Bool = false
    /// Expected minus actual when the check was made (positive: money not tracked).
    var gap: Double = 0

    init(date: Date, accountBalance: Double, cardOwed: Double) {
        self.uid = UUID()
        self.date = date
        self.accountBalance = accountBalance
        self.cardOwed = cardOwed
    }

    /// Account minus what's owed on the card.
    var net: Double { accountBalance - cardOwed }
}

// MARK: - Buffer, back on track, things to buy

/// Money in or out of the buffer account. Refills and set-asides marked sent on payday add to it too.
@Model
final class BufferEntry {
    var uid: UUID = UUID()
    var date: Date = Date()
    var amount: Double = 0
    var note: String = ""
    /// "start", "adjust", "sweep", "cover", "purchase", "bought"
    var kindRaw: String = "adjust"
    /// The off-plan note it made (money taken out that's meant to be won back).
    var slipUID: UUID?
    /// The thing to buy it paid for.
    var wishUID: UUID?

    init(amount: Double, note: String, kind: String, date: Date = Date()) {
        self.uid = UUID()
        self.amount = amount
        self.note = note
        self.kindRaw = kind
        self.date = date
    }
}

/// Something that pushed the month off plan: money taken from the buffer or savings,
/// or extra taken from the current account.
@Model
final class Slip {
    var uid: UUID = UUID()
    var date: Date = Date()
    var amount: Double = 0
    var note: String = ""
    /// "buffer", "savings" or "current"
    var sourceRaw: String = "buffer"
    /// The back-on-track plan that covers it.
    var planUID: UUID?
    /// "Let it go": no plan needed.
    var isDismissed: Bool = false

    init(amount: Double, source: String, note: String, date: Date = Date()) {
        self.uid = UUID()
        self.amount = amount
        self.sourceRaw = source
        self.note = note
        self.date = date
    }
}

/// A plan to win money back over a few months.
@Model
final class RecoveryPlan {
    var uid: UUID = UUID()
    var createdAt: Date = Date()
    var total: Double = 0
    var months: Int = 3
    /// How much of the total goes back to the buffer; the rest goes back to savings.
    var bufferPart: Double = 0
    var bufferFirst: Bool = true
    /// Monthly cuts, as "planItemUUID=amount;…"
    var cutsText: String = ""
    /// Monthly amount taken from money the plan doesn't use.
    var unplannedPerMonth: Double = 0
    /// Paid back outside payday (month-end leftovers).
    var extraPaid: Double = 0
    var isActive: Bool = true
    var finishedAt: Date?
    var celebrated: Bool = false

    init(total: Double, months: Int) {
        self.uid = UUID()
        self.createdAt = Date()
        self.total = total
        self.months = months
    }
}

/// Money moved into a pocket during the month: from the buffer, another pocket or the current account.
@Model
final class Move {
    var uid: UUID = UUID()
    var date: Date = Date()
    var amount: Double = 0
    var note: String = ""
    /// "buffer", "pocket" or "current"
    var source: String = "buffer"
    /// The pocket (month item) that got the money.
    var toItemUID: UUID?
    /// The pocket (month item) that gave it, when it came from another pocket.
    var fromItemUID: UUID?
    var bufferEntryUID: UUID?
    var slipUID: UUID?

    init(amount: Double, source: String, note: String = "", date: Date = Date()) {
        self.uid = UUID()
        self.amount = amount
        self.source = source
        self.note = note
        self.date = date
    }
}

/// Something to buy, saved up for one at a time.
@Model
final class WishItem {
    var uid: UUID = UUID()
    var name: String = ""
    var price: Double = 0
    var isNeed: Bool = false
    var dueDate: Date?
    /// Wants wait 7 days before they join the list.
    var waitUntil: Date?
    /// Set aside each payday while it's at the top of the list.
    var monthly: Double = 0
    var order: Int = 0
    /// Saved outside payday.
    var extraSaved: Double = 0
    var createdAt: Date = Date()
    var boughtAt: Date?
    var droppedAt: Date?

    init(name: String, price: Double, isNeed: Bool) {
        self.uid = UUID()
        self.name = name
        self.price = price
        self.isNeed = isNeed
        self.createdAt = Date()
    }
}
