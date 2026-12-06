import SwiftUI
import SwiftData

struct ExpenseDraft: Identifiable {
    let id = UUID()
    var existing: Expense? = nil
    var presetItem: MonthItem? = nil
}

/// What the Month screen can open as a sheet.
enum MonthSheet: Identifiable {
    case addPayment
    case sort
    case paydayList
    case backPlan
    case slip
    case sweep(BudgetMonth)
    case moneyCheck
    case balance
    case payBill(MonthItem)
    case split

    var id: String {
        switch self {
        case .addPayment: return "add"
        case .sort: return "sort"
        case .paydayList: return "payday"
        case .backPlan: return "back"
        case .slip: return "slip"
        case let .sweep(month): return "sweep-\(month.uid.uuidString)"
        case .moneyCheck: return "check"
        case .balance: return "balance"
        case let .payBill(item): return "pay-\(item.uid.uuidString)"
        case .split: return "split"
        }
    }
}

/// The Month tab, in the look chosen in Settings.
struct MonthScreen: View {
    @AppStorage(Prefs.monthStyleKey) private var style = "simple"

    var body: some View {
        switch style {
        case "calm": CalmMonthScreen()
        case "detailed": DetailedMonthScreen()
        default: SimpleMonthScreen()
        }
    }
}

/// What a Month sheet shows. Shared by both looks.
struct MonthSheetContent: View {
    @Environment(\.modelContext) private var context
    let which: MonthSheet
    let month: BudgetMonth

    var body: some View {
        switch which {
        case .addPayment:
            AddExpenseView(month: month)
        case .sort:
            SortFlowView()
        case .paydayList:
            PaydayListSheet(month: month)
        case .backPlan:
            BackPlanView()
        case .slip:
            SlipSheet()
        case let .sweep(past):
            SweepView(month: past)
        case .moneyCheck:
            MoneyCheckView(month: month)
        case .balance:
            BalanceCheckSheet()
        case .split:
            SplitSheet(month: month)
        case let .payBill(item):
            PayBillSheet(item: item) { paid in
                History.record("Paid \(paid.name)", icon: "checkmark.circle",
                               steps: [.billUndo(paid.uid)], context: context)
            }
        }
    }
}

/// The calm look: one thing at a time. The top box changes with the month:
/// before payday, payday, the rest of the month, or "off plan".
struct CalmMonthScreen: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \BudgetMonth.startDate, order: .reverse) private var months: [BudgetMonth]
    @Query private var expenses: [Expense]
    @Query private var slips: [Slip]
    @Query private var plans: [RecoveryPlan]
    @Query(sort: \WishItem.order) private var wishes: [WishItem]
    @Query private var bufferEntries: [BufferEntry]
    @Query private var subscriptions: [SubscriptionItem]

    @State private var sheet: MonthSheet?
    @State private var paydayOpen = false
    @State private var buyListOpen = false
    @State private var reviewOpen = false
    @State private var showSent = false
    @State private var showLimits = false
    @State private var historyOpen = false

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

    // MARK: Layout

    private func content(_ month: BudgetMonth) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                monthProgress(month)
                topBox(month)
                planCards
                pocketsSection(month)
                foldedRows(month)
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

    // MARK: Top box

    private enum Top {
        case offPlan(Double)
        case payday(name: String, left: Int, total: Int, next: MonthItem?)
        case allSent(everything: Bool)
        case before(date: Date, name: String, count: Int)
    }

    private func topState(_ month: BudgetMonth) -> Top {
        let toWinBack = slips.filter { $0.planUID == nil && !$0.isDismissed }.reduce(0) { $0 + $1.amount }
        if toWinBack >= 0.5 { return .offPlan(toWinBack) }
        let due = Payday.due(in: month)
        if let first = due.first {
            let name = Payday.income(for: first, in: month)?.name ?? "Your income"
            return .payday(name: name, left: due.count, total: Payday.dueTotal(in: month).count, next: first)
        }
        let incomes = month.sortedIncomes
        if incomes.isEmpty || incomes.contains(where: \.received) {
            return .allSent(everything: Payday.pending(in: month).isEmpty)
        }
        if let next = Payday.nextExpected(in: month) {
            return .before(date: next.date, name: next.income.name, count: Payday.pending(in: month).count)
        }
        return .allSent(everything: true)
    }

    private func topBox(_ month: BudgetMonth) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            switch topState(month) {
            case let .offPlan(amount):
                heroChip("Off plan this month", icon: "exclamationmark", warm: true)
                bigNumber(label: "To win back", value: Money.aed(amount), note: "It happens. A small plan gets you back.")
                heroButton("Make a plan") { sheet = .backPlan }
            case let .payday(name, left, total, next):
                if left == total {
                    bigNumber(label: "\(name) arrived", value: left == 1 ? "1 transfer" : "\(left) transfers",
                              note: "About \(Payday.minutes(for: left)) minutes, one at a time.", mintLabel: true)
                    heroButton("Start") { paydayOpen = true }
                } else {
                    bigNumber(label: "Payday", value: "\(left) left", note: next.map { "Next up: \($0.name)" } ?? "")
                    StepDots(done: total - left, total: total, color: .pfHeroMint, track: .white.opacity(0.15))
                    heroButton("Carry on") { paydayOpen = true }
                }
            case let .allSent(everything):
                heroChip(everything ? "All sent for \(Budget.shortTitle(for: month))" : "Sent so far", icon: "checkmark", warm: false)
                todayNumber(month)
                if let action = nextAction(month) {
                    heroButton(action.title, action: action.run)
                }
            case let .before(date, name, count):
                bigNumber(label: "Next payday", value: daysText(until: date),
                          note: "\(name) · \(date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))) · \(count == 1 ? "1 transfer" : "\(count) transfers") waiting")
                Button {
                    sheet = .paydayList
                } label: {
                    Text("See what’s planned")
                        .font(.headline)
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .concentricStroke(Color.white.opacity(0.3), lineWidth: 1.5)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(.white)
        .akFrame(FrameToken.container, Color.pfHero, force: true)
    }

    @ViewBuilder
    private func todayNumber(_ month: BudgetMonth) -> some View {
        if let pocket = Pockets.todayPocket(in: month), pocket.isDone || pocket.pocketLeft > 0.004 {
            let days = Pockets.daysLeft(in: month)
            bigNumber(label: "Today you can spend", value: Money.aed(Pockets.perDay(pocket, in: month)),
                      note: "From \(pocket.name) · \(Money.aed(max(pocket.pocketLeft, 0))) left for \(days == 1 ? "today" : "\(days) days")")
        } else {
            let left = Pockets.items(in: month).reduce(0) { $0 + max($1.pocketLeft, 0) }
            bigNumber(label: "Left in your pockets", value: Money.aed(left), note: "")
        }
    }

    private struct NextAction {
        let title: String
        let run: () -> Void
    }

    private func previousUnclosed(_ month: BudgetMonth) -> BudgetMonth? {
        months.first { !$0.isClosed && $0.endDate <= Date() && abs($0.endDate.timeIntervalSince(month.startDate)) < 86_400 * 2 }
    }

    private func nextAction(_ month: BudgetMonth) -> NextAction? {
        let unsorted = expenses.filter { $0.item == nil }.count
        if unsorted > 0 {
            return NextAction(title: unsorted == 1 ? "Sort 1 payment" : "Sort \(unsorted) payments") { sheet = .sort }
        }
        if let past = previousUnclosed(month) {
            return NextAction(title: "Close \(Budget.title(for: past))") { sheet = .sweep(past) }
        }
        if let wish = wishes.first(where: { $0.boughtAt == nil && $0.droppedAt == nil && Wishes.needsDecision($0) }) {
            return NextAction(title: "Still want \(wish.name)?") { buyListOpen = true }
        }
        if MoneyCheck.isDue() {
            return NextAction(title: "Sunday money check") { sheet = .moneyCheck }
        }
        return nil
    }

    private func daysText(until date: Date) -> String {
        let cal = Budget.calendar
        let days = cal.dateComponents([.day], from: cal.startOfDay(for: Date()), to: cal.startOfDay(for: date)).day ?? 0
        if days <= 0 { return "Today" }
        if days == 1 { return "Tomorrow" }
        return "In \(days) days"
    }

    private func heroChip(_ text: String, icon: String, warm: Bool) -> some View {
        Label(text, systemImage: icon)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(warm ? Color(UIColor(hex: 0xF3C97A)) : Color.pfHeroMint)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(Capsule().fill(warm ? Color(UIColor(hex: 0x3B3322)) : Color(UIColor(hex: 0x233A37))))
    }

    private func bigNumber(label: String, value: String, note: String, mintLabel: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.subheadline)
                .foregroundStyle(mintLabel ? Color.pfHeroMint : Color.white.opacity(0.75))
            Text(value)
                .font(.system(size: 46, weight: .bold, design: .rounded))
                .monospacedDigit()
                .minimumScaleFactor(0.5)
                .lineLimit(1)
            if !note.isEmpty {
                Text(note)
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.75))
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func heroButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Text(title)
                Image(systemName: "arrow.right")
            }
            .font(.headline)
            .foregroundStyle(Color(UIColor(hex: 0x0F2E2A)))
            .frame(maxWidth: .infinity, minHeight: 52)
            .concentricBackground(Color.pfHeroMint)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: Back on track

    @ViewBuilder
    private var planCards: some View {
        if let plan = plans.first(where: \.isActive) {
            NavigationLink {
                PlanProgressView(plan: plan)
            } label: {
                PlanProgressCard(plan: plan)
            }
            .buttonStyle(.plain)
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

    // MARK: Pockets

    private func pocketsSection(_ month: BudgetMonth) -> some View {
        let pockets = Pockets.items(in: month)
        let balance = BufferLedger.balance(context)
        let setAside = BufferLedger.setAside(context)
        let covered = BufferLedger.monthsCovered(context)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("Pockets").font(.title3.weight(.bold))
                Spacer()
                if !pockets.isEmpty {
                    HStack(spacing: 6) {
                        RoundedRectangle(cornerRadius: 1.5).fill(Color.primary).frame(width: 3, height: 14)
                        Text("where it should be today")
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(.horizontal, 4)

            ForEach(pockets) { item in
                NavigationLink {
                    PocketDetailView(item: item)
                } label: {
                    PocketCard(item: item, month: month,
                               renewals: Subscriptions.isSubscriptionsName(item.name)
                                ? Pockets.renewalsDue(in: month, subscriptions: subscriptions) : 0)
                }
                .buttonStyle(.plain)
            }

            NavigationLink {
                BufferView()
            } label: {
                HStack(spacing: 12) {
                    IconTile(style: .buffer)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Buffer").font(.body.weight(.semibold))
                        Text(setAside > 0.5
                             ? "\(Money.aed(setAside)) set aside for things to buy"
                             : "Covers \(BufferLedger.monthsText(covered)) of bills")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    Text(Money.aed(balance))
                        .font(.title3.weight(.bold))
                        .monospacedDigit()
                    Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.tertiary)
                }
                .akFrame(FrameToken.row, PocketStyle.buffer.tint)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Shows what went in and out of the buffer")
        }
    }

    // MARK: Folded rows

    private func foldedRows(_ month: BudgetMonth) -> some View {
        let sendable = Payday.all(in: month)
        let doneCount = sendable.filter(\.isDone).count
        let limits = Pockets.limits(in: month)
        let limitsLeft = limits.reduce(0) { $0 + $1.left }
        let active = wishes.first { $0.boughtAt == nil && $0.droppedAt == nil && $0.waitUntil == nil }
        var buySubtitle = "Plan something you want to buy"
        if let wish = active {
            let saved = Wishes.saved(wish, context: context)
            let percent = Int((min(saved / max(wish.price, 1), 1) * 100).rounded())
            buySubtitle = "\(wish.name) · \(percent)% saved"
        }
        return VStack(spacing: 0) {
            foldButton(icon: "checkmark", iconTint: .pfGood, filledIcon: true,
                       title: "Sent and paid", subtitle: nil,
                       trailing: "\(doneCount) of \(sendable.count)", open: showSent) {
                withAnimation(.snappy) { showSent.toggle() }
            }
            if showSent {
                ForEach(sendable) { item in
                    SentRow(item: item,
                            send: { markDone(item) },
                            undo: { undo(item) },
                            pay: { sheet = .payBill(item) })
                    Divider().padding(.leading, 16)
                }
            }
            Divider().padding(.leading, 56)

            foldButton(icon: "gauge.with.needle", iconTint: .pfWarn, filledIcon: false,
                       title: "Limits", subtitle: limits.prefix(3).map(\.name).joined(separator: " · "),
                       trailing: "\(Money.aed(limitsLeft)) left", open: showLimits) {
                withAnimation(.snappy) { showLimits.toggle() }
            }
            if showLimits {
                ForEach(limits) { item in
                    NavigationLink {
                        ItemDetailView(item: item)
                    } label: {
                        LimitRow(item: item)
                    }
                    .buttonStyle(.plain)
                    Divider().padding(.leading, 16)
                }
            }
            Divider().padding(.leading, 56)

            Button {
                buyListOpen = true
            } label: {
                rowLabel(icon: "bag", tint: PocketStyle.purple, title: "Things to buy",
                         subtitle: buySubtitle, chevron: true)
            }
            .buttonStyle(.plain)
            Divider().padding(.leading, 56)

            Button {
                sheet = .slip
            } label: {
                rowLabel(icon: "exclamationmark.bubble", tint: PocketStyle.amber, title: "Something unexpected?",
                         subtitle: "Took money from the buffer or savings", chevron: true)
            }
            .buttonStyle(.plain)
        }
        .card()
    }

    private func foldButton(icon: String, iconTint: Color, filledIcon: Bool, title: String, subtitle: String?,
                            trailing: String, open: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(filledIcon ? Color.white : iconTint)
                    .frame(width: 30, height: 30)
                    .background(RoundedRectangle(cornerRadius: filledIcon ? 15 : 8).fill(filledIcon ? iconTint : iconTint.opacity(0.14)))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.body.weight(.medium))
                    if let subtitle, !subtitle.isEmpty {
                        Text(subtitle).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                Text(trailing).font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                Image(systemName: "chevron.down")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(open ? 180 : 0))
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 64)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(open ? "Open" : "Closed")
    }

    private func rowLabel(icon: String, tint: PocketStyle, title: String, subtitle: String, chevron: Bool) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(tint.ink)
                .frame(width: 30, height: 30)
                .background(RoundedRectangle(cornerRadius: 8).fill(tint.tint))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.body.weight(.medium))
                Text(subtitle).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            if chevron {
                Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 64)
        .contentShape(Rectangle())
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

struct PocketCard: View {
    let item: MonthItem
    let month: BudgetMonth
    var renewals: Double = 0

    var body: some View {
        let style = PocketStyle.of(item.name)
        let pace = Pockets.pace(of: item, in: month)
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                IconTile(style: style)
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.name).font(.body.weight(.semibold)).lineLimit(1)
                    Text(subtitle(pace))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                Text(Money.aed(item.pocketLeft))
                    .font(.title3.weight(.bold))
                    .monospacedDigit()
                    .foregroundStyle(item.pocketLeft < -0.004 ? Color.pfBad : Color.primary)
            }
            PocketBar(share: Pockets.share(of: item),
                      mark: pace == .notSent ? nil : Pockets.expectedShare(in: month),
                      color: style.bar)
            HStack {
                Text("\(Money.aed(max(item.pocketLeft, 0))) left of \(Money.aed(item.cap))")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                Spacer(minLength: 8)
                PaceChip(pace: pace)
            }
        }
        .padding(16)
        .card()
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func subtitle(_ pace: Pockets.Pace) -> String {
        if pace == .notSent { return "\(Money.aed(item.planned)) to send on payday" }
        if item.planCut > 0.004 { return "Lowered by \(Money.aed(item.planCut)) for your plan" }
        if renewals > 0.004 { return "\(Money.aed(renewals)) due for renewals" }
        return "About \(Money.aed(Pockets.perDay(item, in: month))) a day"
    }
}

/// One line in "Sent and paid".
struct SentRow: View {
    let item: MonthItem
    let send: () -> Void
    let undo: () -> Void
    let pay: () -> Void
    /// Optional items: leave it out this month.
    var skip: (() -> Void)? = nil

    var body: some View {
        HStack(spacing: 12) {
            if item.isDone {
                Image(systemName: "checkmark.circle.fill")
                    .font(.title3)
                    .foregroundStyle(Color.pfGood)
                    .accessibilityHidden(true)
            } else {
                Circle()
                    .fill(PocketStyle.of(item: item).bar)
                    .frame(width: 10, height: 10)
                    .frame(width: 22)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(item.name)
                    .font(.body.weight(.medium))
                    .foregroundStyle(item.isDone ? Color.secondary : Color.primary)
                    .lineLimit(1)
                Text(note)
                    .font(.footnote)
                    .foregroundStyle(item.isDone ? Color.pfGood : Color.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Text(Money.aed(item.isDone && item.kind.isOneOff ? item.spent : (item.kind.isPocket && !item.isDone ? item.toSend : item.planned)))
                .monospacedDigit()
                .foregroundStyle(item.isDone ? Color.secondary : Color.primary)
            if item.isDone {
                Button("Undo", action: undo)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 44, minHeight: 44)
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Undo \(item.name)")
            } else {
                if let skip {
                    Button("Skip", action: skip)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(minWidth: 40, minHeight: 44)
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Skip \(item.name) this month")
                }
                PillButton(title: item.kind.verb, action: send)
                    .accessibilityLabel("\(item.kind.verb) \(item.name)")
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, 10)
        .frame(minHeight: 58)
        .contentShape(Rectangle())
        .contextMenu {
            if item.kind.role == .bill && !item.isDone {
                Button(action: pay) { Label("Pay a different amount", systemImage: "pencil") }
            }
            if item.isDone {
                Button(action: undo) { Label("Not done yet", systemImage: "arrow.uturn.backward") }
            } else {
                Button(action: send) { Label(item.kind.verb, systemImage: "checkmark.circle") }
            }
        }
    }

    private var note: String {
        if item.isDone {
            guard let date = item.paidAt else { return "Done" }
            let cal = Calendar.current
            if cal.isDateInToday(date) { return "Done today" }
            if cal.isDateInYesterday(date) { return "Done yesterday" }
            return "Done \(date.formatted(.dateTime.day().month(.abbreviated)))"
        }
        switch item.systemRole {
        case Roles.refillBuffer, Roles.refillSavings: return "Back-on-track plan"
        case Roles.purchase: return "Set aside for things to buy"
        default: break
        }
        if item.kind.isPocket && item.sentPart > 0.004 { return "\(Money.aed(item.sent)) sent so far" }
        if item.planCut > 0.004 { return "\(Money.aed(item.planCut)) less · back-on-track plan" }
        return item.kind.label
    }
}

struct LimitRow: View {
    let item: MonthItem

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(item.name).font(.body.weight(.medium)).lineLimit(1)
                Spacer(minLength: 8)
                Text("\(Money.aed(item.spent)) of \(Money.aed(item.planned))")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            ProgressBar(value: item.spent, total: item.planned, tint: PocketStyle.of(item.name).bar)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .contentShape(Rectangle())
    }
}

struct UndoBar: View {
    let text: String
    let undo: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(Color.pfHeroMint)
                .accessibilityHidden(true)
            Text(text)
                .font(.subheadline)
                .foregroundStyle(.white)
                .lineLimit(1)
            Spacer(minLength: 8)
            Button("Undo", action: undo)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.pfHeroMint)
                .frame(minWidth: 56, minHeight: 44)
                .buttonStyle(.borderless)
        }
        .padding(.leading, 16)
        .padding(.trailing, 6)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.pfHero))
        .shadow(color: .black.opacity(0.25), radius: 14, y: 8)
        .accessibilityElement(children: .contain)
    }
}

/// A clear outlined button: "Pay", "Received".
struct PillButton: View {
    let title: String
    var tint: Color = .pfAccent
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(tint)
                .padding(.horizontal, 18)
                .frame(minHeight: 40)
                .overlay(Capsule().stroke(tint, lineWidth: 1.5))
                .contentShape(Capsule())
        }
        .buttonStyle(.borderless)
    }
}

/// Tap a bill: pay it with a different amount, from the account or the credit card.
struct PayBillSheet: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    let item: MonthItem
    let onPaid: (MonthItem) -> Void

    @State private var amount: Double = 0
    @State private var from = "Account"
    @State private var date = Date()
    @State private var loaded = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        Text("Amount paid")
                        Spacer()
                        AmountField(value: $amount, width: 140)
                    }
                    if item.loggedFromBank > 0 {
                        Text("\(Money.aed(item.loggedFromBank)) already came in from your bank or statement.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Planned \(Money.aed(item.planned)) this month")
                } footer: {
                    Text("Filled in with what’s planned. Change it if the bill was different.")
                }

                Section {
                    Picker("Paid from", selection: $from) {
                        Text("Account").tag("Account")
                        Text("Credit card").tag("Credit card")
                    }
                    .pickerStyle(.segmented)
                    DatePicker("Date", selection: $date, in: ...Date(), displayedComponents: .date)
                }
            }
            .navigationTitle("Pay \(item.name)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .safeAreaInset(edge: .bottom) {
                Button {
                    Bills.pay(item, amount: amount, from: from, date: date, context: context)
                    onPaid(item)
                    dismiss()
                } label: {
                    Text("Mark paid · \(Money.aed(amount))")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 50)
                }
                .buttonStyle(.borderedProminent)
                .disabled(amount <= 0)
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
            }
            .onAppear {
                guard !loaded else { return }
                loaded = true
                let fromBank = item.loggedFromBank
                amount = fromBank > 0 ? fromBank : item.planned
            }
        }
        .presentationDetents([.medium, .large])
    }
}

