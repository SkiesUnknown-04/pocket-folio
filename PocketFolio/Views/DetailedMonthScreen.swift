import SwiftUI
import SwiftData

// MARK: - The month's numbers

/// Every total the detailed Month screen and the table show, worked out once.
struct MonthNumbers {
    var income = 0.0
    var incomeReceived = 0.0
    var incomeCount = 0
    var incomeReceivedCount = 0

    /// Planned out, by kind.
    var bills = 0.0
    var transfers = 0.0
    var pockets = 0.0
    var limits = 0.0
    /// Savings, plus what the app adds: back-on-track refills and money set aside for things to buy.
    var savings = 0.0

    /// Everything that's paid, sent or moved this month.
    var sendTotal = 0.0
    var sendDone = 0.0
    var stillToSend = 0.0
    var sendCount = 0
    var sendDoneCount = 0

    var pocketsLeft = 0.0
    var limitsLeft = 0.0
    var spentPockets = 0.0
    var spentLimits = 0.0

    init(_ month: BudgetMonth) {
        for income in month.incomes ?? [] {
            self.income += income.amount
            incomeCount += 1
            if income.received {
                incomeReceived += income.amount
                incomeReceivedCount += 1
            }
        }
        for item in month.items ?? [] {
            if item.isSystem {
                savings += item.planned
                continue
            }
            if item.skipped && !item.isDone && item.kind.isSent {
                // Left out this month: its money has no job, but what's already in a pocket still counts.
                if item.kind.isPocket {
                    pocketsLeft += max(item.pocketLeft, 0)
                    spentPockets += item.logged
                }
                continue
            }
            switch item.kind.role {
            case .bill:
                bills += item.planned
            case .transfer:
                transfers += item.planned
            case .pocket:
                pockets += item.planned
                pocketsLeft += max(item.pocketLeft, 0)
                spentPockets += item.logged
            case .savings:
                savings += item.planned
            default:
                limits += item.planned
                limitsLeft += max(item.planned - item.spent, 0)
                spentLimits += item.spent
            }
        }
        for item in Payday.all(in: month) {
            sendTotal += item.planned
            sendCount += 1
            if item.isDone {
                sendDone += item.kind.isOneOff ? item.spent : item.planned
                sendDoneCount += 1
            } else {
                let part = item.kind.isPocket ? item.sent : 0
                sendDone += part
                stillToSend += item.planned - part
            }
        }
    }

    var billsAndTransfers: Double { bills + transfers }
    var planned: Double { bills + transfers + pockets + limits + savings }
    /// Income with nothing planned for it. Goes to the buffer when the month closes.
    var noJob: Double { income - planned }
    var leftToSpend: Double { pocketsLeft + limitsLeft }
    var spent: Double { spentPockets + spentLimits }
}

// MARK: - Detailed Month screen

/// The Month tab with every number on one screen: the month as a small statement at the top,
/// then each section open with its totals.
struct DetailedMonthScreen: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \BudgetMonth.startDate, order: .reverse) private var months: [BudgetMonth]
    @Query private var expenses: [Expense]
    @Query(sort: \Slip.date, order: .reverse) private var slips: [Slip]
    @Query private var plans: [RecoveryPlan]
    @Query(sort: \WishItem.order) private var wishes: [WishItem]
    @Query(sort: \BufferEntry.date, order: .reverse) private var bufferEntries: [BufferEntry]
    @Query private var subscriptions: [SubscriptionItem]
    @Query(sort: \BalanceCheck.date, order: .reverse) private var checks: [BalanceCheck]
    @Query(sort: \PlanItem.order) private var planItems: [PlanItem]
    @AppStorage(Prefs.showDoneKey) private var showDone = true
    @AppStorage(Prefs.showSplitKey) private var showSplit = true
    @AppStorage(Prefs.doneOpenKey) private var doneOpen = false
    @AppStorage(Prefs.bigNumberKey) private var bigNumber = 0

    @State private var sheet: MonthSheet?
    @State private var paydayOpen = false
    @State private var buyListOpen = false
    @State private var reviewOpen = false
    @State private var historyOpen = false
    @State private var tableOpen = false
    @State private var openPocket: MonthItem?

    private var current: BudgetMonth? {
        let now = Date()
        return months.first { $0.startDate <= now && now < $0.endDate } ?? months.first
    }

    var body: some View {
        if let month = current {
            content(month)
        } else {
            ProgressView()
        }
    }

    private func content(_ month: BudgetMonth) -> some View {
        let numbers = MonthNumbers(month)
        return ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                monthProgress(month)
                hero(month, numbers)
                actionCards(month)
                incomeSection(month, numbers)
                billsSection(month)
                pocketsSection(month)
                limitsSection(month, numbers)
                savingsSection(month)
                backOnTrackSection
                thingsToBuySection
                unexpectedRow
            }
            .padding(.horizontal, 16)
            .padding(.top, 4)
            .padding(.bottom, 110)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle(Budget.title(for: month))
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button { tableOpen = true } label: { Label("Every item in a table", systemImage: "tablecells") }
                    Button { sheet = .paydayList } label: { Label("Payday list", systemImage: "list.bullet") }
                    Button { sheet = .moneyCheck } label: { Label("Money check", systemImage: "checklist") }
                    Button { sheet = .balance } label: { Label("Check my balance", systemImage: "building.columns") }
                    Button { sheet = .slip } label: { Label("Something unexpected", systemImage: "exclamationmark.bubble") }
                    Button { reviewOpen = true } label: { Label("Review \(Budget.shortTitle(for: month))", systemImage: "chart.bar.doc.horizontal") }
                    Button { historyOpen = true } label: { Label("Recent changes", systemImage: "clock.arrow.circlepath") }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .accessibilityLabel("More")
            }
        }
        .overlay(alignment: .bottomTrailing) {
            Button {
                sheet = .addPayment
            } label: {
                Image(systemName: "plus")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(Color.pfOnAccent)
                    .frame(width: 58, height: 58)
                    .background(Circle().fill(Color.pfAccent))
                    .shadow(color: .black.opacity(0.2), radius: 10, y: 6)
            }
            .accessibilityLabel("Add a payment")
            .padding(20)
        }
        .sheet(item: $sheet) { which in
            MonthSheetContent(which: which, month: month)
        }
        .fullScreenCover(isPresented: $paydayOpen) {
            PaydayFlowView(month: month)
        }
        .navigationDestination(isPresented: $buyListOpen) {
            BuyListView()
        }
        .navigationDestination(isPresented: $reviewOpen) {
            ReviewScreen(month: month)
        }
        .navigationDestination(isPresented: $historyOpen) {
            RecentChangesView()
        }
        .navigationDestination(isPresented: $tableOpen) {
            MonthTableView(month: month)
        }
        .navigationDestination(item: $openPocket) { item in
            PocketDetailView(item: item)
        }
    }

    // MARK: Header

    private func monthProgress(_ month: BudgetMonth) -> some View {
        let total = Pockets.totalDays(in: month)
        let left = Pockets.daysLeft(in: month)
        let isCurrent = month.startDate <= Date() && Date() < month.endDate
        return HStack(spacing: 10) {
            ProgressBar(value: Double(total - left + 1), total: Double(total), tint: Color.secondary, height: 6)
            Text(isCurrent ? "Day \(Pockets.dayNumber(in: month)) · \(left == 1 ? "last day" : "\(left) days left")"
                 : Budget.rangeText(for: month))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize()
        }
        .padding(.horizontal, 4)
        .accessibilityElement(children: .combine)
    }

    // MARK: Summary

    private var toWinBack: Double {
        let open = slips.filter { $0.planUID == nil && !$0.isDismissed }.reduce(0) { $0 + $1.amount }
        let planLeft = plans.filter(\.isActive).reduce(0) { $0 + Recovery.remaining($1, context: context) }
        return open + planLeft
    }

    private struct BigChoice {
        let title: String
        let value: Double
        let note: String
    }

    /// The big number: tap it to switch. The choice is remembered.
    private func bigChoice(_ month: BudgetMonth, _ n: MonthNumbers) -> BigChoice {
        switch bigNumber {
        case 1:
            return BigChoice(title: "Still to send", value: n.stillToSend,
                             note: "\(n.sendDoneCount) of \(n.sendCount) done · \(Money.aed(n.sendDone)) sent and paid")
        case 2:
            return BigChoice(title: n.noJob >= -0.004 ? "No job yet" : "Planned more than income", value: n.noJob,
                             note: n.noJob >= 0.5 ? "Goes to the buffer at month end" : "Income minus everything planned")
        default:
            var parts = Pockets.items(in: month).map { "\($0.name) \(Money.aed(max($0.pocketLeft, 0)))" }
            if n.limits > 0.004 { parts.append("Limits \(Money.aed(n.limitsLeft))") }
            return BigChoice(title: "Left to spend", value: n.leftToSpend, note: parts.joined(separator: " · "))
        }
    }

    private func hero(_ month: BudgetMonth, _ n: MonthNumbers) -> some View {
        let big = bigChoice(month, n)
        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                Button {
                    withAnimation(.snappy) { bigNumber = (bigNumber + 1) % 3 }
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(big.title)
                            Image(systemName: "arrow.left.arrow.right").font(.caption2)
                        }
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.75))
                        Text(Money.aed(big.value))
                            .font(.system(size: 44, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .minimumScaleFactor(0.5)
                            .lineLimit(1)
                            .foregroundStyle(big.value < -0.004 ? Color(UIColor(hex: 0xF5A397)) : Color.white)
                        if !big.note.isEmpty {
                            Text(big.note)
                                .font(.footnote)
                                .foregroundStyle(.white.opacity(0.75))
                                .monospacedDigit()
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Switches between left to spend, still to send, and money with no job")
                Button {
                    tableOpen = true
                } label: {
                    Image(systemName: "tablecells")
                        .font(.title3)
                        .foregroundStyle(Color.pfHeroMint)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Every item in a table")
            }

            heroDivider
            HeroStatement(numbers: n, showBar: showSplit)

            heroDivider
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Sent and paid").foregroundStyle(.white.opacity(0.75))
                    Spacer(minLength: 8)
                    HStack(spacing: 0) {
                        Text(Money.aed(n.sendDone)).fontWeight(.semibold)
                        Text(" of \(Money.aed(n.sendTotal))").foregroundStyle(.white.opacity(0.75))
                    }
                }
                .font(.subheadline)
                .monospacedDigit()
                ProgressBar(value: n.sendDone, total: max(n.sendTotal, n.sendDone), tint: .pfHeroMint,
                            track: .white.opacity(0.15), height: 8)
                HStack {
                    Text("\(n.sendDoneCount) of \(n.sendCount) done")
                    Spacer(minLength: 8)
                    Text("Still to send \(Money.aed(n.stillToSend))")
                }
                .font(.footnote)
                .foregroundStyle(.white.opacity(0.75))
                .monospacedDigit()
            }
            .accessibilityElement(children: .combine)

            heroDivider
            forecast(month, n)

            heroDivider
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 12) {
                GridRow {
                    heroStat("Spent so far", Money.aed(n.spent))
                    heroStat("Buffer", Money.aed(BufferLedger.balance(context)))
                }
                GridRow {
                    heroStat("To win back", Money.aed(toWinBack), warn: toWinBack > 0.5)
                    heroStat("Saved for things to buy", Money.aed(BufferLedger.setAside(context)))
                }
            }

            bankLine(month)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(.white)
        .akFrame(FrameToken.container, Color.pfHero, force: true)
    }

    /// Where the month ends if everything planned happens.
    @ViewBuilder
    private func forecast(_ month: BudgetMonth, _ n: MonthNumbers) -> some View {
        let isCurrent = month.startDate <= Date() && Date() < month.endDate
        let toBuffer = (month.items ?? [])
            .filter { !$0.isDone && ($0.systemRole == Roles.refillBuffer || $0.systemRole == Roles.purchase) }
            .reduce(0) { $0 + $1.planned }
        let bufferEnd = BufferLedger.balance(context) + toBuffer + max(n.noJob, 0)
        VStack(alignment: .leading, spacing: 6) {
            Text("Where the month ends")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.pfHeroMint)
            if let check = checks.first, isCurrent {
                let safe = SafeToSpend.compute(month: month, latest: check, context: context)
                forecastLine("Current account, all sent", safe.bankNow + safe.incomeExpected - safe.billsDue - safe.savingsDue)
                if safe.budgetsLeft > 0.004 {
                    forecastLine("of that, kept for limits", safe.budgetsLeft, indent: true)
                }
            } else if isCurrent {
                Text("Check your balance to see what the current account ends with")
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.75))
            }
            forecastLine("Buffer at month end", bufferEnd)
        }
        .accessibilityElement(children: .combine)
    }

    private func forecastLine(_ label: String, _ value: Double, indent: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label).foregroundStyle(.white.opacity(0.75))
            Spacer(minLength: 8)
            Text("≈ " + Money.aed(value.rounded()))
                .fontWeight(indent ? .regular : .semibold)
                .foregroundStyle(value < -0.004 ? Color(UIColor(hex: 0xF5A397)) : (indent ? Color.white.opacity(0.75) : Color.white))
                .monospacedDigit()
        }
        .font(.subheadline)
        .padding(.leading, indent ? 14 : 0)
    }

    /// A pocket's spending against last month by the same day (nil when there's nothing to compare).
    private func versusLast(_ item: MonthItem, _ month: BudgetMonth) -> Double? {
        let now = Date()
        guard month.startDate <= now, now < month.endDate, let id = item.planItemID,
              let prev = months.first(where: { $0.startDate < month.startDate }),
              let before = (prev.items ?? []).first(where: { $0.planItemID == id }),
              before.logged > 0.004 else { return nil }
        let cutoff = prev.startDate.addingTimeInterval(now.timeIntervalSince(month.startDate))
        let then = (before.expenses ?? []).filter { $0.date < cutoff }.reduce(0) { $0 + $1.amount }
        return item.logged - then
    }

    private func lastMonthName(_ month: BudgetMonth) -> String {
        guard let prev = months.first(where: { $0.startDate < month.startDate }) else { return "last month" }
        return Budget.title(for: prev).components(separatedBy: " ").first ?? "last month"
    }

    private var heroDivider: some View {
        Rectangle().fill(Color.white.opacity(0.15)).frame(height: 1)
    }

    private func heroStat(_ label: String, _ value: String, warn: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.white.opacity(0.75))
            Text(value)
                .font(.title3.weight(.bold))
                .monospacedDigit()
                .minimumScaleFactor(0.6)
                .lineLimit(1)
                .foregroundStyle(warn ? Color(UIColor(hex: 0xF5A397)) : Color.white)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func bankLine(_ month: BudgetMonth) -> some View {
        let isCurrent = month.startDate <= Date() && Date() < month.endDate
        Button {
            sheet = .balance
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "building.columns")
                    .font(.footnote)
                if let check = checks.first, isCurrent {
                    let safe = SafeToSpend.compute(month: month, latest: check, context: context)
                    Text("Bank ≈ \(Money.aed(safe.bankNow)) · checked \(BalanceText.ago(check.date))")
                } else {
                    Text("Check my balance")
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption)
            }
            .font(.footnote)
            .foregroundStyle(.white.opacity(0.75))
            .monospacedDigit()
            .frame(minHeight: 32)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: Things to do

    private struct ToDo: Identifiable {
        let id: String
        let icon: String
        let style: PocketStyle
        let title: String
        let subtitle: String
        let button: String
        let run: () -> Void
    }

    private func previousUnclosed(_ month: BudgetMonth) -> BudgetMonth? {
        months.first { !$0.isClosed && $0.endDate <= Date() && abs($0.endDate.timeIntervalSince(month.startDate)) < 86_400 * 2 }
    }

    private func toDos(_ month: BudgetMonth) -> [ToDo] {
        var out: [ToDo] = []
        let open = slips.filter { $0.planUID == nil && !$0.isDismissed }
        let openTotal = open.reduce(0) { $0 + $1.amount }
        if openTotal >= 0.5 {
            out.append(ToDo(id: "off", icon: "exclamationmark", style: .amber,
                            title: "\(Money.aed(openTotal)) to win back",
                            subtitle: open.prefix(2).map { $0.note.isEmpty ? "Off plan" : $0.note }.joined(separator: " · "),
                            button: "Plan") { sheet = .backPlan })
        }
        let due = Payday.due(in: month)
        if !due.isEmpty {
            let total = due.reduce(0) { $0 + $1.planned }
            let started = Payday.dueTotal(in: month).count > due.count
            out.append(ToDo(id: "payday", icon: "sun.max", style: .amber,
                            title: "Payday: \(due.count) to send",
                            subtitle: due.prefix(3).map(\.name).joined(separator: ", ") + " · \(Money.aed(total))",
                            button: started ? "Carry on" : "Start") { paydayOpen = true })
        }
        let unsorted = expenses.filter { $0.item == nil }.sorted { $0.date > $1.date }
        if !unsorted.isEmpty {
            out.append(ToDo(id: "sort", icon: "creditcard", style: .teal,
                            title: unsorted.count == 1 ? "1 payment to sort" : "\(unsorted.count) payments to sort",
                            subtitle: unsorted.prefix(2).map { "\($0.merchant.isEmpty ? "Payment" : $0.merchant) \(Money.aed($0.amount))" }.joined(separator: " · "),
                            button: "Sort") { sheet = .sort })
        }
        if let past = previousUnclosed(month) {
            out.append(ToDo(id: "close", icon: "checklist", style: .slate,
                            title: "Close \(Budget.title(for: past))",
                            subtitle: "Send what’s left to the buffer or keep it",
                            button: "Close") { sheet = .sweep(past) })
        }
        if let wish = wishes.first(where: { $0.boughtAt == nil && $0.droppedAt == nil && Wishes.needsDecision($0) }) {
            out.append(ToDo(id: "wish", icon: "bag", style: .purple,
                            title: "Still want \(wish.name)?",
                            subtitle: "\(Money.aed(wish.price)) · the wait is over",
                            button: "Decide") { buyListOpen = true })
        }
        if MoneyCheck.isDue() {
            out.append(ToDo(id: "check", icon: "checklist", style: .teal,
                            title: "Sunday money check",
                            subtitle: "A few minutes to see everything’s in place",
                            button: "Start") { sheet = .moneyCheck })
        }
        return out
    }

    @ViewBuilder
    private func actionCards(_ month: BudgetMonth) -> some View {
        let list = toDos(month)
        if !list.isEmpty {
            VStack(spacing: 10) {
                ForEach(list) { todo in
                    HStack(spacing: 12) {
                        IconTile(style: todo.style.withIcon(todo.icon))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(todo.title).font(.body.weight(.semibold)).lineLimit(1)
                            Text(todo.subtitle)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                                .lineLimit(1)
                        }
                        Spacer(minLength: 8)
                        Button(todo.button, action: todo.run)
                            .buttonStyle(.borderedProminent)
                            .buttonBorderShape(.capsule)
                            .tint(.pfAccent)
                    }
                    .padding(12)
                    .card()
                }
            }
        }
    }

    // MARK: Income

    @ViewBuilder
    private func incomeSection(_ month: BudgetMonth, _ n: MonthNumbers) -> some View {
        let incomes = month.sortedIncomes
        if !incomes.isEmpty {
            FoldSection(id: "income", title: "Income", trailing: "\(Money.aed(n.incomeReceived)) of \(Money.aed(n.income)) in") {
                VStack(spacing: 0) {
                    ForEach(incomes) { income in
                        IncomeArrivedRow(income: income)
                            .padding(.leading, 16)
                            .padding(.trailing, 10)
                        if income.uid != incomes.last?.uid {
                            Divider().padding(.leading, 16)
                        }
                    }
                }
                .card()
            }
        }
    }

    // MARK: Bills & transfers

    @ViewBuilder
    private func billsSection(_ month: BudgetMonth) -> some View {
        let items = month.sortedItems.filter {
            ($0.kind.role == .bill || $0.kind.role == .transfer) && !$0.isSystem && ($0.planned > 0.004 || $0.isDone)
        }
        if !items.isEmpty {
            let toDo = items.filter { !$0.isDone }
            let done = items.filter(\.isDone).sorted { ($0.paidAt ?? .distantPast) > ($1.paidAt ?? .distantPast) }
            let planned = items.reduce(0) { $0 + $1.planned }
            let paid = done.reduce(0) { $0 + $1.spent }
            let leftToPay = toDo.reduce(0) { $0 + max($1.planned - $1.logged, 0) }
            FoldSection(id: "bills", title: "Bills & transfers",
                        trailing: "\(done.count) of \(items.count) · \(Money.aed(leftToPay)) left") {
                VStack(spacing: 0) {
                    VStack(alignment: .leading, spacing: 12) {
                        DoneSegments(done: done.count, total: items.count)
                        HStack(alignment: .top, spacing: 8) {
                            NumberStat(label: "Planned", value: planned)
                            NumberStat(label: "Paid", value: paid)
                            NumberStat(label: "Left to pay", value: leftToPay)
                        }
                    }
                    .padding(16)
                    ForEach(toDo) { item in
                        Divider().padding(.leading, 16)
                        sentRow(item)
                    }
                    if showDone && !done.isEmpty {
                        Divider()
                        Button {
                            withAnimation(.snappy) { doneOpen.toggle() }
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.pfGood)
                                Text("Done · \(done.count) · \(Money.aed(paid))")
                                    .font(.subheadline.weight(.semibold))
                                    .monospacedDigit()
                                Spacer(minLength: 8)
                                Image(systemName: "chevron.down")
                                    .font(.footnote.weight(.semibold))
                                    .rotationEffect(.degrees(doneOpen ? 0 : -90))
                            }
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 16)
                            .frame(minHeight: 48)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint(doneOpen ? "Hides the done items" : "Shows the done items")
                        if doneOpen {
                            ForEach(done) { item in
                                Divider().padding(.leading, 48)
                                sentRow(item)
                            }
                        }
                    }
                }
                .card()
            }
        }
    }

    private func sentRow(_ item: MonthItem) -> some View {
        SentRow(item: item,
                send: { markDone(item) },
                undo: { undo(item) },
                pay: { sheet = .payBill(item) })
    }

    // MARK: Pockets

    @ViewBuilder
    private func pocketsSection(_ month: BudgetMonth) -> some View {
        let pockets = Pockets.items(in: month)
        if !pockets.isEmpty {
            let left = pockets.reduce(0) { $0 + max($1.pocketLeft, 0) }
            let cap = pockets.reduce(0) { $0 + $1.cap }
            FoldSection(id: "pockets", title: "Pockets", trailing: "\(Money.aed(left)) left of \(Money.aed(cap))", spacing: 10) {
                ForEach(pockets) { item in
                    DetailedPocketCard(item: item, month: month,
                                       card: card(for: item),
                                       renewals: Subscriptions.isSubscriptionsName(item.name)
                                        ? Pockets.renewalsDue(in: month, subscriptions: subscriptions) : 0,
                                       versusLast: versusLast(item, month),
                                       lastName: lastMonthName(month),
                                       send: { markDone(item) },
                                       open: { openPocket = item })
                }
            }
        }
    }

    private func card(for item: MonthItem) -> String {
        guard let id = item.planItemID else { return "" }
        return planItems.first { $0.uid == id }?.cardMatch ?? ""
    }

    // MARK: Limits

    @ViewBuilder
    private func limitsSection(_ month: BudgetMonth, _ n: MonthNumbers) -> some View {
        let limits = Pockets.limits(in: month)
        if !limits.isEmpty {
            FoldSection(id: "limits", title: "Limits", trailing: "\(Money.aed(n.limitsLeft)) left of \(Money.aed(n.limits))") {
                VStack(spacing: 0) {
                    ForEach(limits) { item in
                        NavigationLink {
                            ItemDetailView(item: item)
                        } label: {
                            LimitRow(item: item)
                        }
                        .buttonStyle(.plain)
                        if item.uid != limits.last?.uid {
                            Divider().padding(.leading, 16)
                        }
                    }
                }
                .card()
            }
        }
    }

    // MARK: Savings & buffer

    private func savingsSection(_ month: BudgetMonth) -> some View {
        let items = month.sortedItems.filter {
            ($0.kind.role == .savings || $0.isSystem) && ($0.planned > 0.004 || $0.isDone)
        }
        return FoldSection(id: "savings", title: "Savings & buffer",
                           trailing: "Buffer \(Money.aed(BufferLedger.balance(context)))") {
            if !items.isEmpty {
                VStack(spacing: 0) {
                    ForEach(items) { item in
                        sentRow(item)
                        if item.uid != items.last?.uid {
                            Divider().padding(.leading, 48)
                        }
                    }
                }
                .card()
            }
            NavigationLink {
                BufferView()
            } label: {
                BufferSummary(entries: Array(bufferEntries.prefix(3)))
            }
            .buttonStyle(.plain)
            .accessibilityHint("Shows everything that went in and out of the buffer")
        }
    }

    // MARK: Back on track

    @ViewBuilder
    private var backOnTrackSection: some View {
        if let plan = plans.first(where: \.isActive) {
            FoldSection(id: "back", title: "Back on track",
                        trailing: "\(Money.aed(Recovery.remaining(plan, context: context))) to go · month \(Recovery.monthNumber(plan, context: context)) of \(plan.months)") {
                NavigationLink {
                    PlanProgressView(plan: plan)
                } label: {
                    PlanNumbersCard(plan: plan, planItems: planItems,
                                    covered: slips.filter { $0.planUID == plan.uid })
                }
                .buttonStyle(.plain)
            }
        }
        if let finished = plans.first(where: { !$0.isActive && $0.finishedAt != nil && !$0.celebrated }) {
            Button {
                withAnimation(.snappy) { finished.celebrated = true }
                try? context.save()
            } label: {
                WinCard(title: "You’re back on track",
                        message: "Buffer and savings are full again. Tap to put this away.")
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: Things to buy

    private var thingsToBuySection: some View {
        let open = wishes.filter { $0.boughtAt == nil && $0.droppedAt == nil }
        let queue = open.filter { $0.waitUntil == nil }
        let waiting = open.filter { $0.waitUntil != nil }
        let saved = queue.reduce(0) { $0 + Wishes.saved($1, context: context) }
        let total = queue.reduce(0) { $0 + $1.price }
        return FoldSection(id: "buy", title: "Things to buy",
                           trailing: queue.isEmpty ? nil : "\(Money.aed(saved)) saved of \(Money.aed(total))") {
            Button {
                buyListOpen = true
            } label: {
                VStack(spacing: 0) {
                    if queue.isEmpty && waiting.isEmpty {
                        HStack(spacing: 12) {
                            IconTile(style: .purple, size: 32)
                            Text("Plan something you want to buy").font(.body.weight(.medium))
                            Spacer(minLength: 8)
                            Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.tertiary)
                        }
                        .padding(.horizontal, 16)
                        .frame(minHeight: 60)
                    }
                    ForEach(Array(wishLines(queue).enumerated()), id: \.element.wish.uid) { index, line in
                        if index > 0 { Divider().padding(.leading, 16) }
                        WishNumbersRow(line: line)
                    }
                    ForEach(waiting) { wish in
                        if !queue.isEmpty || wish.uid != waiting.first?.uid { Divider().padding(.leading, 16) }
                        WishWaitingRow(wish: wish)
                    }
                }
                .card()
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens the list of things to buy")
        }
    }

    /// Each thing in the list with what's saved and roughly when it's ready.
    /// The money goes to one at a time, so each one waits for the ones before it.
    private func wishLines(_ queue: [WishItem]) -> [WishLine] {
        var months = 0
        var out: [WishLine] = []
        for (index, wish) in queue.enumerated() {
            let saved = Wishes.saved(wish, context: context)
            let remaining = max(wish.price - saved, 0)
            var ready: Date?
            if wish.monthly > 0.5 {
                months += Int((remaining / wish.monthly).rounded(.up))
                ready = Budget.calendar.date(byAdding: .month, value: months, to: Date())
            }
            out.append(WishLine(wish: wish, number: index + 1, saved: saved, ready: ready,
                                after: index > 0 ? queue[index - 1].name : nil))
        }
        return out
    }

    // MARK: Something unexpected

    private var unexpectedRow: some View {
        Button {
            sheet = .slip
        } label: {
            HStack(spacing: 12) {
                IconTile(style: PocketStyle.amber.withIcon("exclamationmark.bubble"), size: 32)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Something unexpected?").font(.body.weight(.medium))
                    Text("Took money from the buffer or savings")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 64)
            .card()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: Actions

    private func markDone(_ item: MonthItem) {
        withAnimation(.snappy) { Payday.markSent(item, context: context) }
        Payday.recordSent(item, context: context)
    }

    private func undo(_ item: MonthItem) {
        withAnimation(.snappy) { Bills.undo(item, context: context) }
    }
}

// MARK: - Pieces

/// Income, what's planned out, and what's left with no job.
struct HeroStatement: View {
    let numbers: MonthNumbers
    /// Shows where the income goes as one split bar; the dots beside each line are its key.
    var showBar = true

    private static let billsColor = Color(UIColor(hex: 0x8BA2C0))
    private static let pocketsColor = Color(UIColor(hex: 0xA79EF0))
    private static let limitsColor = Color(UIColor(hex: 0xE2A54B))
    private static let savingsColor = Color(UIColor(hex: 0x5CC489))
    private static let noJobColor = Color.white.opacity(0.4)

    private struct Part: Identifiable {
        let id: Int
        let value: Double
        let color: Color
    }

    private func bar(_ n: MonthNumbers) -> some View {
        let parts = [
            Part(id: 0, value: n.billsAndTransfers, color: Self.billsColor),
            Part(id: 1, value: n.pockets, color: Self.pocketsColor),
            Part(id: 2, value: n.limits, color: Self.limitsColor),
            Part(id: 3, value: n.savings, color: Self.savingsColor),
            Part(id: 4, value: max(n.noJob, 0), color: Self.noJobColor)
        ].filter { $0.value > 0.004 }
        let whole = max(parts.reduce(0) { $0 + $1.value }, 1)
        return GeometryReader { geo in
            let gaps = CGFloat(max(parts.count - 1, 0)) * 2
            HStack(spacing: 2) {
                ForEach(parts) { part in
                    Rectangle()
                        .fill(part.color)
                        .frame(width: max((geo.size.width - gaps) * part.value / whole, 0))
                }
            }
        }
        .frame(height: 12)
        .clipShape(Capsule())
        .padding(.vertical, 2)
        .accessibilityHidden(true)
    }

    var body: some View {
        let n = numbers
        VStack(spacing: 6) {
            line("Income", Money.aed(n.income), strong: true,
                 note: n.incomeCount > 0 ? "\(n.incomeReceivedCount) of \(n.incomeCount) in" : nil)
            if showBar { bar(n) }
            if n.billsAndTransfers > 0.004 { line("Bills & transfers", "− \(Money.aed(n.billsAndTransfers))", indent: true, dot: Self.billsColor) }
            if n.pockets > 0.004 { line("Pockets", "− \(Money.aed(n.pockets))", indent: true, dot: Self.pocketsColor) }
            if n.limits > 0.004 { line("Limits", "− \(Money.aed(n.limits))", indent: true, dot: Self.limitsColor) }
            if n.savings > 0.004 { line("Savings & set aside", "− \(Money.aed(n.savings))", indent: true, dot: Self.savingsColor) }
            Rectangle().fill(Color.white.opacity(0.15)).frame(height: 1).padding(.vertical, 2)
            if n.noJob >= -0.004 {
                line("No job yet", Money.aed(n.noJob), strong: true,
                     note: n.noJob >= 0.5 ? "to the buffer at month end" : nil,
                     dot: showBar && n.noJob >= 0.5 ? Self.noJobColor : nil)
            } else {
                line("Planned more than income", Money.aed(n.noJob), strong: true, warn: true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func line(_ label: String, _ value: String, strong: Bool = false, indent: Bool = false,
                      note: String? = nil, warn: Bool = false, dot: Color? = nil) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            if let dot, showBar {
                RoundedRectangle(cornerRadius: 3).fill(dot).frame(width: 10, height: 10)
            }
            Text(label)
                .fontWeight(strong ? .semibold : .regular)
                .foregroundStyle(strong ? Color.white : Color.white.opacity(0.75))
            if let note {
                Text(note)
                    .font(.caption)
                    .foregroundStyle(Color.pfHeroMint)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Text(value)
                .fontWeight(strong ? .semibold : .regular)
                .foregroundStyle(warn ? Color(UIColor(hex: 0xF5A397)) : (strong ? Color.white : Color.white.opacity(0.75)))
                .monospacedDigit()
        }
        .font(.subheadline)
        .padding(.leading, indent && !showBar ? 14 : 0)
    }
}

/// A section that folds when its header is tapped. Its total stays in the header.
struct FoldSection<Content: View>: View {
    @AppStorage(Prefs.foldedKey) private var foldedRaw = ""
    let id: String
    let title: String
    var trailing: String? = nil
    var spacing: CGFloat = 8
    @ViewBuilder var content: () -> Content

    private var folded: Set<String> { Set(foldedRaw.split(separator: ",").map(String.init)) }

    var body: some View {
        let isOpen = !folded.contains(id)
        VStack(alignment: .leading, spacing: spacing) {
            Button {
                var set = folded
                if isOpen { set.insert(id) } else { set.remove(id) }
                withAnimation(.snappy) { foldedRaw = set.sorted().joined(separator: ",") }
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(title).font(.title3.weight(.bold))
                    Image(systemName: "chevron.down")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(isOpen ? 0 : -90))
                    Spacer(minLength: 8)
                    if let trailing {
                        Text(trailing)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                }
                .padding(.horizontal, 4)
                .frame(minHeight: 36)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(isOpen ? "Folds this section" : "Opens this section")
            if isOpen { content() }
        }
    }
}

/// A small label over a number.
struct NumberStat: View {
    let label: String
    let value: Double
    var warn = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Text(Money.aed(value))
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
                .minimumScaleFactor(0.7)
                .lineLimit(1)
                .foregroundStyle(warn ? Color.pfBad : Color.primary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// One segment per bill: filled when it's done.
struct DoneSegments: View {
    let done: Int
    let total: Int

    var body: some View {
        Group {
            if total > 16 {
                ProgressBar(value: Double(done), total: Double(total), tint: .pfAccent, height: 8)
            } else {
                HStack(spacing: 4) {
                    ForEach(0..<max(total, 1), id: \.self) { index in
                        Capsule()
                            .fill(index < done ? Color.pfAccent : Color(.systemGray5))
                            .frame(height: 8)
                    }
                }
            }
        }
        .accessibilityElement()
        .accessibilityLabel("\(done) of \(total) done")
    }
}

/// A pocket with all its numbers: what came in, what went out, and what's left.
struct DetailedPocketCard: View {
    let item: MonthItem
    let month: BudgetMonth
    var card: String = ""
    var renewals: Double = 0
    /// Spending against last month by the same day.
    var versusLast: Double? = nil
    var lastName: String = "last month"
    let send: () -> Void
    let open: () -> Void

    private struct Outlook {
        let text: String
        let warn: Bool
    }

    /// Where the pocket ends if spending carries on at this month's rate.
    private func outlook(_ pace: Pockets.Pace) -> Outlook? {
        let now = Date()
        guard pace != .notSent, month.startDate <= now, now < month.endDate else { return nil }
        guard item.logged > 0.004 else { return Outlook(text: "Nothing spent yet", warn: false) }
        guard item.pocketLeft > 0.004 else { return nil }
        let rate = item.logged / Double(Pockets.dayNumber(in: month))
        let daysAfterToday = Double(max(Pockets.daysLeft(in: month) - 1, 0))
        let end = item.pocketLeft - rate * daysAfterToday
        if end >= 0 {
            return Outlook(text: "At this pace you end with \(Money.aed(end.rounded()))", warn: false)
        }
        let days = Int((item.pocketLeft / rate).rounded(.down))
        let date = Budget.calendar.date(byAdding: .day, value: days, to: now) ?? now
        let day = Budget.calendar.component(.day, from: date)
        return Outlook(text: "At this pace it runs out on the \(Ordinal.string(day))", warn: true)
    }

    var body: some View {
        let style = PocketStyle.of(item.name)
        let pace = Pockets.pace(of: item, in: month)
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                IconTile(style: style)
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.name).font(.body.weight(.semibold)).lineLimit(1)
                    Text(card.isEmpty ? "Pocket" : "Card •• \(card)")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 1) {
                    Text(Money.aed(item.pocketLeft))
                        .font(.title3.weight(.bold))
                        .monospacedDigit()
                        .foregroundStyle(item.pocketLeft < -0.004 ? Color.pfBad : Color.primary)
                    Text("left of \(Money.aed(item.cap))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
            PocketBar(share: Pockets.share(of: item),
                      mark: pace == .notSent ? nil : Pockets.expectedShare(in: month),
                      color: style.bar)
            HStack(alignment: .top, spacing: 8) {
                NumberStat(label: "From last month", value: item.carriedIn)
                if pace == .notSent {
                    NumberStat(label: "To send", value: item.planned)
                } else {
                    NumberStat(label: abs(item.extraIn) > 0.004 ? "Sent + top-ups" : "Sent", value: item.sent + item.extraIn)
                }
                NumberStat(label: "Spent", value: item.logged)
            }
            Divider()
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(note(pace))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .lineLimit(2)
                    if let outlook = outlook(pace) {
                        Text(outlook.text)
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(outlook.warn ? Color.pfWarn : Color.pfGood)
                            .monospacedDigit()
                    }
                    if let versusLast, abs(versusLast) >= 0.5 {
                        Text("\(Money.aed(abs(versusLast))) \(versusLast > 0 ? "more" : "less") than \(lastName) by today")
                            .font(.footnote)
                            .foregroundStyle(versusLast > 0 ? Color.pfWarn : Color.pfGood)
                            .monospacedDigit()
                    }
                }
                Spacer(minLength: 8)
                if pace == .notSent {
                    PillButton(title: "Send", action: send)
                        .accessibilityLabel("Send \(item.name)")
                } else if pace == .empty {
                    PaceChip(pace: pace)
                }
            }
        }
        .padding(16)
        .card()
        .contentShape(Rectangle())
        .onTapGesture(perform: open)
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: "Open \(item.name)", open)
    }

    private func note(_ pace: Pockets.Pace) -> String {
        if pace == .notSent { return "\(Money.aed(item.planned)) to send on payday" }
        let days = Pockets.daysLeft(in: month)
        var parts = ["\(Money.aed(Pockets.perDay(item, in: month))) a day for \(days == 1 ? "today" : "\(days) days")"]
        if renewals > 0.004 { parts.append("renewals \(Money.aed(renewals))") }
        if item.planCut > 0.004 { parts.append("lowered \(Money.aed(item.planCut))") }
        return parts.joined(separator: " · ")
    }
}

/// The buffer's balance and its latest lines.
struct BufferSummary: View {
    @Environment(\.modelContext) private var context
    let entries: [BufferEntry]

    var body: some View {
        let balance = BufferLedger.balance(context)
        let setAside = BufferLedger.setAside(context)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                IconTile(style: .buffer)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Buffer").font(.body.weight(.semibold))
                    Text("Covers \(BufferLedger.monthsText(BufferLedger.monthsCovered(context))) of bills")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Text(Money.aed(balance))
                    .font(.title3.weight(.bold))
                    .monospacedDigit()
            }
            if setAside > 0.5 {
                HStack {
                    Text("Set aside for things to buy")
                    Spacer(minLength: 8)
                    Text(Money.aed(setAside))
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
                .monospacedDigit()
            }
            if !entries.isEmpty {
                Divider()
                VStack(spacing: 4) {
                    ForEach(entries) { entry in
                        HStack {
                            Text(entry.note.isEmpty ? "Buffer change" : entry.note).lineLimit(1)
                            Spacer(minLength: 8)
                            Text((entry.amount >= 0 ? "+ " : "− ") + Money.aed(abs(entry.amount)))
                        }
                        .font(.footnote)
                        .monospacedDigit()
                    }
                }
            }
            HStack(spacing: 4) {
                Text("Buffer history")
                Image(systemName: "chevron.right").font(.caption)
            }
            .font(.footnote.weight(.semibold))
            .foregroundStyle(PocketStyle.buffer.ink)
        }
        .akFrame(FrameToken.card, PocketStyle.buffer.tint)
        .contentShape(Rectangle())
    }
}

/// A back-on-track plan with where each month's money comes from and what it covers.
struct PlanNumbersCard: View {
    @Environment(\.modelContext) private var context
    let plan: RecoveryPlan
    let planItems: [PlanItem]
    let covered: [Slip]

    var body: some View {
        let remaining = Recovery.remaining(plan, context: context)
        let paid = Recovery.paid(plan, context: context)
        let cuts = Recovery.cuts(plan)
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(Money.aed(remaining))
                    .font(.title2.weight(.bold))
                    .monospacedDigit()
                Text("to go of \(Money.aed(plan.total))")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.tertiary)
            }
            ProgressBar(value: paid, total: plan.total, tint: .pfAccent, height: 8)
            VStack(alignment: .leading, spacing: 4) {
                Text("Each month it comes from")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                ForEach(planItems.filter { cuts[$0.uid] != nil }) { item in
                    line("\(item.name) lowered", cuts[item.uid] ?? 0)
                }
                if plan.unplannedPerMonth > 0.5 {
                    line("Money with no job", plan.unplannedPerMonth)
                }
                Divider().padding(.vertical, 2)
                line("Back each month", Recovery.monthly(plan), bold: true)
            }
            if !covered.isEmpty {
                Divider()
                VStack(alignment: .leading, spacing: 4) {
                    Text("What it covers")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                    ForEach(covered) { slip in
                        line(slip.note.isEmpty ? "Off plan" : slip.note, slip.amount)
                    }
                }
            }
        }
        .padding(16)
        .card()
        .contentShape(Rectangle())
    }

    private func line(_ label: String, _ value: Double, bold: Bool = false) -> some View {
        HStack {
            Text(label).lineLimit(1)
            Spacer(minLength: 8)
            Text(Money.aed(value))
        }
        .font(.subheadline.weight(bold ? .semibold : .regular))
        .monospacedDigit()
    }
}

struct WishLine {
    let wish: WishItem
    let number: Int
    let saved: Double
    let ready: Date?
    let after: String?
}

/// A thing to buy with what's saved and roughly when it's ready.
struct WishNumbersRow: View {
    let line: WishLine

    var body: some View {
        let wish = line.wish
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Text("\(line.number)")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(PocketStyle.purple.ink)
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(PocketStyle.purple.tint))
                    .accessibilityHidden(true)
                Text(wish.name).font(.body.weight(.medium)).lineLimit(1)
                Spacer(minLength: 8)
                Text(Money.aed(wish.price)).monospacedDigit()
            }
            if line.number == 1 || line.saved > 0.004 {
                ProgressBar(value: line.saved, total: wish.price, tint: PocketStyle.purple.bar, height: 6)
            }
            HStack(spacing: 8) {
                Text(subtitle)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(1)
                Spacer(minLength: 8)
                if let ready = line.ready {
                    Text(line.saved >= wish.price - 0.004 ? "Ready now" : "Ready \(ready.formatted(.dateTime.month(.abbreviated)))")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(PocketStyle.purple.ink)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(PocketStyle.purple.tint))
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .accessibilityElement(children: .combine)
    }

    private var subtitle: String {
        if line.number == 1 || line.saved > 0.004 {
            let monthly = line.wish.monthly > 0.5 ? " · \(Money.aed(line.wish.monthly)) a month" : ""
            return "Saved \(Money.aed(line.saved))\(monthly)"
        }
        if let after = line.after { return "Next after \(after)" }
        return "In the list"
    }
}

/// A want that's waiting a few days before it's decided.
struct WishWaitingRow: View {
    let wish: WishItem

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "hourglass")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(PocketStyle.purple.ink)
                .frame(width: 24, height: 24)
                .background(Circle().fill(PocketStyle.purple.tint))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(wish.name).font(.body.weight(.medium)).lineLimit(1)
                Text("Waiting a few days first")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 1) {
                Text(Money.aed(wish.price)).monospacedDigit()
                if let until = wish.waitUntil {
                    Text("Decide \(until.formatted(.dateTime.day().month(.abbreviated)))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Every item in one table

/// Every item in the month: planned, done and left, with totals and last month by the same day.
struct MonthTableView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \BudgetMonth.startDate, order: .reverse) private var months: [BudgetMonth]
    @Query(sort: \Slip.date, order: .reverse) private var slips: [Slip]
    @Query private var plans: [RecoveryPlan]
    let month: BudgetMonth

    private struct Row: Identifiable {
        let id: UUID
        let name: String
        var note: String = ""
        let plan: Double
        let done: Double
        let left: Double
        var isDone = false
        var item: MonthItem? = nil
    }

    var body: some View {
        let n = MonthNumbers(month)
        let items = month.sortedItems
        List {
            Section {
                ForEach(incomeRows) { row in rowView(row) }
                totalRow(incomeRows)
            } header: {
                header("Income")
            }
            group("Bills", items.filter { $0.kind.role == .bill && !$0.isSystem })
            group("Transfers", items.filter { $0.kind.role == .transfer && !$0.isSystem })
            group("Pockets", items.filter { $0.kind.isPocket })
            group("Limits", Pockets.limits(in: month))
            group("Savings & set aside", items.filter { $0.kind.role == .savings || $0.isSystem })

            Section {
                total("Income", n.income)
                total("Planned out", -n.planned)
                total(n.noJob >= -0.004 ? "No job yet" : "Planned more than income", n.noJob, bold: true)
                total("Sent and paid so far", n.sendDone)
                total("Still to send", n.stillToSend)
                total("Spent from pockets and limits", n.spent)
                total("Buffer now", BufferLedger.balance(context))
                total("To win back", toWinBack)
            } header: {
                Text("Totals")
            } footer: {
                Text("All amounts in AED. For pockets, Done is what was sent and Left is what’s in the pocket now.")
            }

            comparison
        }
        .navigationTitle("\(Budget.title(for: month).components(separatedBy: " ").first ?? "Month") at a glance")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var toWinBack: Double {
        let open = slips.filter { $0.planUID == nil && !$0.isDismissed }.reduce(0) { $0 + $1.amount }
        let planLeft = plans.filter(\.isActive).reduce(0) { $0 + Recovery.remaining($1, context: context) }
        return open + planLeft
    }

    private var incomeRows: [Row] {
        month.sortedIncomes.map { income in
            Row(id: income.uid, name: income.name,
                note: income.received ? "Arrived" : "Around the \(Ordinal.string(income.expectedDay))",
                plan: income.amount, done: income.received ? income.amount : 0,
                left: income.received ? 0 : income.amount, isDone: income.received)
        }
    }

    private func rows(_ items: [MonthItem]) -> [Row] {
        items.map { (item: MonthItem) -> Row in
            switch item.kind.role {
            case .pocket:
                var notes = ["spent \(Money.plain(item.logged))"]
                if item.carriedIn > 0.004 { notes.append("from last month \(Money.plain(item.carriedIn))") }
                return Row(id: item.uid, name: item.name, note: notes.joined(separator: " · "),
                           plan: item.planned, done: item.sent + item.extraIn, left: item.pocketLeft,
                           isDone: item.isDone, item: item)
            case .limit:
                return Row(id: item.uid, name: item.name, plan: item.planned, done: item.spent,
                           left: item.planned - item.spent, item: item)
            default:
                let note: String
                switch item.systemRole {
                case Roles.refillBuffer, Roles.refillSavings: note = "back-on-track plan"
                case Roles.purchase: note = "set aside to buy"
                default: note = ""
                }
                return Row(id: item.uid, name: item.name, note: note, plan: item.planned, done: item.spent,
                           left: item.isDone ? 0 : max(item.planned - item.spent, 0), isDone: item.isDone, item: item)
            }
        }
    }

    @ViewBuilder
    private func group(_ title: String, _ items: [MonthItem]) -> some View {
        let list = rows(items.filter { $0.planned > 0.004 || $0.isDone || $0.logged > 0.004 })
        if !list.isEmpty {
            Section {
                ForEach(list) { row in
                    if let item = row.item {
                        NavigationLink {
                            if item.kind.isPocket {
                                PocketDetailView(item: item)
                            } else {
                                ItemDetailView(item: item)
                            }
                        } label: {
                            rowView(row)
                        }
                    } else {
                        rowView(row)
                    }
                }
                totalRow(list)
            } header: {
                header(title)
            }
        }
    }

    private func header(_ title: String) -> some View {
        HStack(spacing: 6) {
            Text(title)
            Spacer(minLength: 8)
            Text("Plan").frame(width: 62, alignment: .trailing)
            Text("Done").frame(width: 62, alignment: .trailing)
            Text("Left").frame(width: 62, alignment: .trailing)
        }
    }

    private func rowView(_ row: Row) -> some View {
        HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    if row.isDone {
                        Image(systemName: "checkmark")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(Color.pfGood)
                            .accessibilityLabel("Done")
                    }
                    Text(row.name).lineLimit(2)
                }
                if !row.note.isEmpty {
                    Text(row.note)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
            Spacer(minLength: 4)
            cell(row.plan)
            cell(row.done)
            cell(row.left, warn: row.left < -0.004)
        }
        .font(.subheadline)
        .accessibilityElement(children: .combine)
    }

    private func totalRow(_ list: [Row]) -> some View {
        HStack(spacing: 6) {
            Text("Total").fontWeight(.semibold)
            Spacer(minLength: 4)
            cell(list.reduce(0) { $0 + $1.plan }, bold: true)
            cell(list.reduce(0) { $0 + $1.done }, bold: true)
            cell(list.reduce(0) { $0 + $1.left }, bold: true)
        }
        .font(.subheadline)
        .accessibilityElement(children: .combine)
    }

    private func cell(_ value: Double, bold: Bool = false, warn: Bool = false) -> some View {
        Text((value < -0.004 ? "−" : "") + Money.plain(abs(value).rounded()))
            .fontWeight(bold ? .semibold : .regular)
            .foregroundStyle(warn ? Color.pfBad : Color.primary)
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .frame(width: 62, alignment: .trailing)
    }

    private func total(_ label: String, _ value: Double, bold: Bool = false) -> some View {
        HStack {
            Text(label)
            Spacer(minLength: 8)
            Text(Money.aed(value)).monospacedDigit()
        }
        .fontWeight(bold ? .semibold : .regular)
    }

    // MARK: Compared with last month

    private struct CompareLine: Identifiable {
        let id: UUID
        let name: String
        let difference: Double
    }

    private var previous: BudgetMonth? {
        months.first { $0.startDate < month.startDate }
    }

    @ViewBuilder
    private var comparison: some View {
        if let prev = previous {
            let now = Date()
            let elapsed = (month.startDate <= now && now < month.endDate)
                ? now.timeIntervalSince(month.startDate)
                : month.endDate.timeIntervalSince(month.startDate)
            let cutoff = prev.startDate.addingTimeInterval(elapsed)
            let flexible = month.sortedItems.filter { $0.kind.isFlexible && $0.planItemID != nil }
            let lines: [CompareLine] = flexible.map { (item: MonthItem) -> CompareLine in
                let before = (prev.items ?? []).first { $0.planItemID == item.planItemID }
                let then = (before?.expenses ?? []).filter { $0.date < cutoff }.reduce(0) { $0 + $1.amount }
                return CompareLine(id: item.uid, name: item.name, difference: item.logged - then)
            }
            if !lines.isEmpty {
                let all = lines.reduce(0) { $0 + $1.difference }
                Section {
                    ForEach(lines) { line in
                        compareRow("\(line.name) spent", line.difference)
                    }
                    compareRow("All pocket and limit spending", all, bold: true)
                } header: {
                    Text("Compared with \(Budget.title(for: prev).components(separatedBy: " ").first ?? "last month")")
                } footer: {
                    Text(month.startDate <= now && now < month.endDate
                         ? "By the same day of the month."
                         : "Whole months.")
                }
            }
        }
    }

    private func compareRow(_ label: String, _ difference: Double, bold: Bool = false) -> some View {
        HStack {
            Text(label)
            Spacer(minLength: 8)
            if abs(difference) < 0.5 {
                Text("Same").foregroundStyle(.secondary)
            } else {
                Text("\(Money.aed(abs(difference))) \(difference > 0 ? "more" : "less")")
                    .foregroundStyle(difference > 0 ? Color.pfWarn : Color.pfGood)
                    .monospacedDigit()
            }
        }
        .fontWeight(bold ? .semibold : .regular)
    }
}
