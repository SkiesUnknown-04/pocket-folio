import Foundation
import SwiftData

/// The three parts of the budget, in the order they appear everywhere.
enum ItemGroup: String, CaseIterable, Identifiable {
    case fixed, pockets, separate

    var id: String { rawValue }

    var title: String {
        switch self {
        case .fixed: return "Fixed expenses"
        case .pockets: return "Transfers to pockets"
        case .separate: return "Separate budgets"
        }
    }

    var shortTitle: String {
        switch self {
        case .fixed: return "Fixed"
        case .pockets: return "Pockets"
        case .separate: return "Separate"
        }
    }

    /// The kinds an item in this group can be.
    var kinds: [ItemKind] {
        switch self {
        case .fixed: return [.bill, .tracked]
        case .pockets: return [.spending, .savings]
        case .separate: return [.budget]
        }
    }
}

enum ItemKind: String, CaseIterable, Identifiable {
    case bill, tracked, spending, savings, budget

    var id: String { rawValue }

    var label: String {
        switch self {
        case .bill: return "Simple"
        case .tracked: return "Tracked"
        case .spending: return "Spending"
        case .savings: return "Savings"
        case .budget: return "Budget"
        }
    }

    /// Spending is logged against it through the month.
    var isFlexible: Bool { self == .tracked || self == .spending || self == .budget }

    /// Paid or moved in one go: a bill or a savings transfer.
    var isOneOff: Bool { self == .bill || self == .savings }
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

    init(name: String, group: ItemGroup, kind: ItemKind, amount: Double = 0, order: Int = 0) {
        self.uid = UUID()
        self.name = name
        self.groupRaw = group.rawValue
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
        set { kindRaw = newValue.rawValue }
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
    /// When the bill was marked paid.
    var paidAt: Date?
    var month: BudgetMonth?

    @Relationship(deleteRule: .cascade, inverse: \Expense.item)
    var expenses: [Expense]? = []

    init(name: String, group: ItemGroup, kind: ItemKind, planned: Double, order: Int, planItemID: UUID?) {
        self.uid = UUID()
        self.name = name
        self.groupRaw = group.rawValue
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
        set { kindRaw = newValue.rawValue }
    }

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

    var left: Double { planned - spent }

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
