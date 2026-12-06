import SwiftUI
import SwiftData

/// The Month tab kept to what matters day to day: how much is left to pay, how much is in the
/// account now, and the list of what's still to pay. Everything else is one tap away.
struct SimpleMonthScreen: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \BudgetMonth.startDate, order: .reverse) private var months: [BudgetMonth]
    @Query private var expenses: [Expense]
    @Query(sort: \Slip.date, order: .reverse) private var slips: [Slip]
    @Query private var plans: [RecoveryPlan]
    @Query(sort: \WishItem.order) private var wishes: [WishItem]
    @Query(sort: \BufferEntry.date, order: .reverse) private var bufferEntries: [BufferEntry]
    @Query(sort: \BalanceCheck.date, order: .reverse) private var checks: [BalanceCheck]
    @Query(sort: \PlanItem.order) private var planItems: [PlanItem]
    @Query private var subscriptions: [SubscriptionItem]
    @AppStorage(Prefs.doneOpenKey) private var doneOpen = false
    @AppStorage("monthSkippedOpen") private var skippedOpen = false

    @State private var sheet: MonthSheet?
    @State private var skipAsk: MonthItem?
    @State private var paydayOpen = false
    @State private var reviewOpen = false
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

    // MARK: What's left to pay

    /// One thing still to pay, send or move, with whether the account reaches it.
    private struct Line: Identifiable {
        let item: MonthItem
        let remaining: Double
        /// A month can pass without it (pockets, savings, plans).
        let optional: Bool
        /// What's in the account before this one is paid (nil when the balance isn't known).
        let before: Double?
        var id: UUID { item.uid }
        var covered: Bool { before.map { $0 + 0.004 >= remaining } ?? true }
    }

    private func remaining(_ item: MonthItem) -> Double {
        item.kind.isPocket ? item.toSend : max(item.planned - item.logged, 0)
    }

    /// The must-pays in plan order, then the optional ones, with savings last: savings get what's left.
    private func lines(_ month: BudgetMonth, account: Double?) -> [Line] {
        let pending = Payday.pending(in: month)
        let must = pending.filter { !Payday.isOptional($0, plan: planItems) }
        let optional = pending.filter { Payday.isOptional($0, plan: planItems) }
        let ordered = must + optional.filter { $0.kind.role != .savings } + optional.filter { $0.kind.role == .savings }
        var running = account
        var out: [Line] = []
        for (index, item) in ordered.enumerated() {
            let amount = remaining(item)
            out.append(Line(item: item, remaining: amount, optional: index >= must.count, before: running))
            if let value = running { running = value - amount }
        }
        return out
    }

    private func content(_ month: BudgetMonth) -> some View {
        let isCurrent = month.startDate <= Date() && Date() < month.endDate
        let safe = (isCurrent ? checks.first : nil).map { SafeToSpend.compute(month: month, latest: $0, context: context) }
        let list = lines(month, account: safe?.bankNow)
        let must = list.filter { !$0.optional }
        let optional = list.filter(\.optional)
        let done = Payday.all(in: month).filter(\.isDone).sorted { ($0.paidAt ?? .distantPast) > ($1.paidAt ?? .distantPast) }
        return ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                monthProgress(month)
                hero(must: must, optional: optional, doneCount: done.count, safe: safe)
                waitingIncome(month)
                actionCards(month)
                paySection("Must pay", must, safe: safe, optional: false)
                paySection("If there’s money", optional, safe: safe, optional: true)
                if !done.isEmpty || !Payday.skipped(in: month).isEmpty {
                    VStack(spacing: 0) {
                        skippedSection(month)
                        if !done.isEmpty && !Payday.skipped(in: month).isEmpty { Divider() }
                        doneSection(done)
                    }
                    .card()
                }
                VStack(alignment: .leading, spacing: 8) {
                    SectionHeader(title: "More", trailing: nil)
                    moreSection(month)
                }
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
                    Button { sheet = .balance } label: { Label("Update my balance", systemImage: "building.columns") }
                    Button { sheet = .paydayList } label: { Label("Payday list", systemImage: "list.bullet") }
                    Button { sheet = .split } label: { Label("Split an amount between pockets", systemImage: "arrow.triangle.branch") }
                    Button { sheet = .moneyCheck } label: { Label("Money check", systemImage: "checklist") }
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
        .confirmationDialog(skipAsk.map { "Skip \($0.name) this month?" } ?? "",
                            isPresented: Binding(get: { skipAsk != nil }, set: { if !$0 { skipAsk = nil } }),
                            titleVisibility: .visible, presenting: skipAsk) { item in
            Button("Skip this month") { skip(item) }
            Button("Cancel", role: .cancel) {}
        } message: { item in
            Text(skipMessage(item, month))
        }
        .fullScreenCover(isPresented: $paydayOpen) {
            PaydayFlowView(month: month)
        }
        .navigationDestination(isPresented: $reviewOpen) {
            ReviewScreen(month: month)
        }
        .navigationDestination(isPresented: $historyOpen) {
            RecentChangesView()
        }
    }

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

    // MARK: The two numbers

    private func hero(must: [Line], optional: [Line], doneCount: Int, safe: SafeToSpend?) -> some View {
        let mustTotal = must.reduce(0) { $0 + $1.remaining }
        let optionalTotal = optional.reduce(0) { $0 + $1.remaining }
        return VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("Must pay this month")
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.75))
                        Spacer(minLength: 8)
                        Text(must.isEmpty ? "All done" : "\(must.count) to go · \(doneCount) done")
                            .font(.footnote)
                            .foregroundStyle(.white.opacity(0.75))
                    }
                    Text(Money.aed(mustTotal))
                        .font(.system(size: 44, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .minimumScaleFactor(0.5)
                        .lineLimit(1)
                }
                if !optional.isEmpty {
                    heroLine(optional.count == 1 ? "Optional · 1 thing" : "Optional · \(optional.count) things", Money.aed(optionalTotal))
                        .padding(.horizontal, 12)
                        .frame(minHeight: 40)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.08)))
                }
            }
            .accessibilityElement(children: .combine)

            Rectangle().fill(Color.white.opacity(0.15)).frame(height: 1)

            Button {
                sheet = .balance
            } label: {
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("In my account now")
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.75))
                        if let safe {
                            Text(Money.aed(safe.bankNow))
                                .font(.system(size: 30, weight: .bold, design: .rounded))
                                .monospacedDigit()
                                .minimumScaleFactor(0.5)
                                .lineLimit(1)
                                .foregroundStyle(safe.bankNow < -0.004 ? Color(UIColor(hex: 0xF5A397)) : Color.white)
                            Text("Updated \(BalanceText.ago(safe.check.date)) · goes down as you pay")
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.75))
                                .monospacedDigit()
                                .multilineTextAlignment(.leading)
                        } else {
                            Text("Not set yet")
                                .font(.title3.weight(.bold))
                            Text("Type it once; it goes down as you pay")
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.75))
                                .multilineTextAlignment(.leading)
                        }
                    }
                    Spacer(minLength: 8)
                    Text(safe == nil ? "Set" : "Update")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.pfHero)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 36)
                        .background(Capsule().fill(Color.pfHeroMint))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Type in what the bank shows now")

            if let safe {
                Rectangle().fill(Color.white.opacity(0.15)).frame(height: 1)
                let afterMust = safe.bankNow + safe.incomeExpected - mustTotal
                VStack(spacing: 6) {
                    if safe.incomeExpected > 0.004 {
                        heroLine("Income still to come", "+ \(Money.aed(safe.incomeExpected))")
                    }
                    afterLine("After the must-pays", afterMust, strong: true)
                    if optionalTotal > 0.004 {
                        afterLine("After the optional ones too", afterMust - optionalTotal, strong: false)
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(.white)
        .akFrame(FrameToken.container, Color.pfHero, force: true)
    }

    private func afterLine(_ label: String, _ value: Double, strong: Bool) -> some View {
        heroLine(label, value >= -0.004 ? "\(Money.aed(value)) left" : "Short by \(Money.aed(-value))", strong: strong,
                 color: value >= -0.004 ? (strong ? Color.pfHeroMint : Color.white) : Color(UIColor(hex: 0xF5A397)))
    }

    private func heroLine(_ label: String, _ value: String, strong: Bool = false, color: Color = .white) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label).foregroundStyle(.white.opacity(0.75))
            Spacer(minLength: 8)
            Text(value)
                .fontWeight(strong ? .semibold : .regular)
                .foregroundStyle(color)
                .monospacedDigit()
        }
        .font(.subheadline)
    }

    // MARK: Income that hasn't arrived

    /// Only income still being waited for. Once it's marked as arrived it leaves the screen.
    @ViewBuilder
    private func waitingIncome(_ month: BudgetMonth) -> some View {
        let waiting = month.sortedIncomes.filter { !$0.received }
        if !waiting.isEmpty {
            VStack(spacing: 0) {
                Text("Waiting for")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.top, 12)
                ForEach(waiting) { income in
                    IncomeArrivedRow(income: income)
                        .padding(.leading, 16)
                        .padding(.trailing, 10)
                    if income.uid != waiting.last?.uid {
                        Divider().padding(.leading, 16)
                    }
                }
            }
            .card()
        }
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

    private func toDos(_ month: BudgetMonth) -> [ToDo] {
        var out: [ToDo] = []
        let due = Payday.due(in: month)
        if due.count >= 2 {
            let total = due.reduce(0) { $0 + $1.planned }
            out.append(ToDo(id: "payday", icon: "sun.max", style: .amber,
                            title: "Go through \(due.count) payments",
                            subtitle: "One by one · \(Money.aed(total))",
                            button: "Start") { paydayOpen = true })
        }
        let unsorted = expenses.filter { $0.item == nil }
        if !unsorted.isEmpty {
            out.append(ToDo(id: "sort", icon: "creditcard", style: .teal,
                            title: unsorted.count == 1 ? "1 payment to sort" : "\(unsorted.count) payments to sort",
                            subtitle: "Say which pocket or bill each one was",
                            button: "Sort") { sheet = .sort })
        }
        let open = slips.filter { $0.planUID == nil && !$0.isDismissed }
        let openTotal = open.reduce(0) { $0 + $1.amount }
        if openTotal >= 0.5 {
            out.append(ToDo(id: "off", icon: "exclamationmark", style: .amber,
                            title: "\(Money.aed(openTotal)) to win back",
                            subtitle: "Make a plan to get back on track",
                            button: "Plan") { sheet = .backPlan })
        }
        if let past = months.first(where: { !$0.isClosed && $0.endDate <= Date() && abs($0.endDate.timeIntervalSince(month.startDate)) < 86_400 * 2 }) {
            out.append(ToDo(id: "close", icon: "checklist", style: .slate,
                            title: "Close \(Budget.title(for: past))",
                            subtitle: "Send what’s left to the buffer or keep it",
                            button: "Close") { sheet = .sweep(past) })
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

    // MARK: The list

    @ViewBuilder
    private func paySection(_ title: String, _ list: [Line], safe: SafeToSpend?, optional: Bool) -> some View {
        if !list.isEmpty {
            let firstShort = list.firstIndex { !$0.covered }
            let total = list.reduce(0) { $0 + $1.remaining }
            VStack(alignment: .leading, spacing: 8) {
                SectionHeader(title: title, trailing: Money.aed(total))
                VStack(spacing: 0) {
                    ForEach(Array(list.enumerated()), id: \.element.id) { index, line in
                        if index == firstShort, let safe {
                            shortMarker(list, from: index, safe: safe)
                        } else if index > 0 {
                            Divider().padding(.leading, 50)
                        }
                        SentRow(item: line.item,
                                send: { markDone(line.item) },
                                undo: { undo(line.item) },
                                pay: { sheet = .payBill(line.item) },
                                skip: skipAction(line.item, optional))
                        if line.item.kind.role == .savings, !line.item.isSystem, let before = line.before,
                           before >= 1, before < line.remaining - 0.004 {
                            putWhatsLeft(line.item, amount: before.rounded(.down))
                        }
                    }
                    if optional && list.contains(where: { $0.item.kind.isPocket }) {
                        Divider()
                        Button {
                            sheet = .split
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "arrow.triangle.branch")
                                    .frame(width: 22)
                                Text("Split what I have between pockets")
                                Spacer(minLength: 8)
                                Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.tertiary)
                            }
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color.pfAccent)
                            .padding(.horizontal, 16)
                            .frame(minHeight: 50)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .card()
                if optional {
                    Text("A month can pass without these. Skipped ones aren’t carried over; savings get what’s left.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 4)
                }
            }
        }
    }

    private func skipAction(_ item: MonthItem, _ optional: Bool) -> (() -> Void)? {
        guard optional else { return nil }
        return { skipAsk = item }
    }

    private func skip(_ item: MonthItem) {
        withAnimation(.snappy) { item.skipped = true }
        try? context.save()
        History.record("Skipped \(item.name) this month", icon: "forward",
                       steps: [.setItemSkipped(item.uid, false)], context: context)
    }

    private func bringBack(_ item: MonthItem) {
        withAnimation(.snappy) { item.skipped = false }
        try? context.save()
        History.record("Brought back \(item.name)", icon: "arrow.uturn.backward",
                       steps: [.setItemSkipped(item.uid, true)], context: context)
    }

    /// What skipping it means, said before it's skipped.
    private func skipMessage(_ item: MonthItem, _ month: BudgetMonth) -> String {
        let usual = "It leaves this month’s total and isn’t carried into next month. You can bring it back any time."
        switch item.systemRole {
        case Roles.refillBuffer, Roles.refillSavings:
            return "The back-on-track plan will finish a month later. " + usual
        case Roles.purchase:
            return "It’ll be ready a month later. " + usual
        default:
            break
        }
        if item.kind.isPocket && Subscriptions.isSubscriptionsName(item.name) {
            let renewals = Pockets.renewalsDue(in: month, subscriptions: subscriptions)
            if renewals > max(item.pocketLeft, 0) + 0.5 {
                return "\(Money.aed(renewals)) of renewals are still due this month and \(item.name) has \(Money.aed(item.pocketLeft)), so it would go below zero. " + usual
            }
        }
        return usual
    }

    /// Things left out this month. They can come back, or be sent something from the split.
    @ViewBuilder
    private func skippedSection(_ month: BudgetMonth) -> some View {
        let skipped = Payday.skipped(in: month)
        if !skipped.isEmpty {
            let total = skipped.reduce(0) { $0 + $1.stillNeeds }
            VStack(spacing: 0) {
                Button {
                    withAnimation(.snappy) { skippedOpen.toggle() }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "forward.circle.fill")
                        Text("Skipped this month · \(skipped.count) · \(Money.aed(total))")
                            .font(.subheadline.weight(.semibold))
                            .monospacedDigit()
                        Spacer(minLength: 8)
                        Image(systemName: "chevron.down")
                            .font(.footnote.weight(.semibold))
                            .rotationEffect(.degrees(skippedOpen ? 0 : -90))
                    }
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 16)
                    .frame(minHeight: 52)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint(skippedOpen ? "Hides the skipped items" : "Shows the skipped items")
                if skippedOpen {
                    ForEach(skipped) { item in
                        Divider().padding(.leading, 16)
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(item.name).font(.body.weight(.medium)).lineLimit(1)
                                Text(item.sentPart > 0.004 ? "\(Money.aed(item.sent)) sent anyway" : "Not this month")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            }
                            Spacer(minLength: 8)
                            Text(Money.aed(item.stillNeeds)).monospacedDigit().foregroundStyle(.secondary)
                            PillButton(title: "Bring back") { bringBack(item) }
                                .accessibilityLabel("Bring back \(item.name)")
                        }
                        .padding(.leading, 16)
                        .padding(.trailing, 10)
                        .frame(minHeight: 58)
                    }
                }
            }
        }
    }

    /// The line where the account runs out: everything above it is covered, the rest isn't yet.
    private func shortMarker(_ list: [Line], from index: Int, safe: SafeToSpend) -> some View {
        let needed = list[index...].reduce(0) { $0 + $1.remaining } - max(list[index].before ?? 0, 0)
        var text = index == 0
            ? "Not enough in the account for these yet: \(Money.aed(needed)) more needed"
            : "The account covers the ones above. \(Money.aed(needed)) more needed for the rest"
        if safe.incomeExpected > 0.004 { text += " (\(Money.aed(safe.incomeExpected)) income still to come)" }
        return HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
            Text(text + ".")
                .monospacedDigit()
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .font(.footnote.weight(.medium))
        .foregroundStyle(Color.pfWarn)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.pfWarn.opacity(0.12))
        .accessibilityElement(children: .combine)
    }

    private func putWhatsLeft(_ item: MonthItem, amount: Double) -> some View {
        Button {
            withAnimation(.snappy) {
                Bills.pay(item, amount: amount, from: "", date: Date(), context: context)
            }
            History.record("Moved \(Money.aed(amount)) to \(item.name)", icon: "checkmark.circle",
                           steps: [.billUndo(item.uid)], context: context)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "arrow.turn.down.right")
                Text("Put what’s left: \(Money.aed(amount))").monospacedDigit()
                Spacer(minLength: 0)
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Color.pfAccent)
            .padding(.leading, 50)
            .padding(.trailing, 16)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Moves this smaller amount to savings and marks it done for this month")
    }

    @ViewBuilder
    private func doneSection(_ done: [MonthItem]) -> some View {
        if !done.isEmpty {
            let paid = done.reduce(0) { $0 + ($1.kind.isOneOff ? $1.spent : $1.planned) }
            VStack(spacing: 0) {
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
                    .frame(minHeight: 52)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint(doneOpen ? "Hides the done items" : "Shows the done items")
                if doneOpen {
                    ForEach(done) { item in
                        Divider().padding(.leading, 50)
                        SentRow(item: item,
                                send: { markDone(item) },
                                undo: { undo(item) },
                                pay: { sheet = .payBill(item) })
                    }
                }
            }
        }
    }

    // MARK: Everything else, one tap away

    private func moreSection(_ month: BudgetMonth) -> some View {
        let n = MonthNumbers(month)
        let plan = plans.first(where: \.isActive)
        let openWishes = wishes.filter { $0.boughtAt == nil && $0.droppedAt == nil }
        return VStack(spacing: 0) {
            NavigationLink {
                PocketsPage(month: month)
            } label: {
                moreRow(PocketStyle.violet.withIcon("wallet.pass"), "Pockets & limits", "\(Money.aed(n.leftToSpend)) left")
            }
            Divider().padding(.leading, 60)
            if let plan {
                NavigationLink {
                    PlanProgressView(plan: plan)
                } label: {
                    moreRow(PocketStyle.teal.withIcon("arrow.uturn.up"), "Back on track",
                            "\(Money.aed(Recovery.remaining(plan, context: context))) to go")
                }
                Divider().padding(.leading, 60)
            }
            NavigationLink {
                BuyListView()
            } label: {
                moreRow(PocketStyle.purple.withIcon("bag"), "Things to buy",
                        openWishes.isEmpty ? "Plan one" : "\(openWishes.count) · \(Money.aed(BufferLedger.setAside(context))) saved")
            }
            Divider().padding(.leading, 60)
            NavigationLink {
                BufferView()
            } label: {
                moreRow(.buffer, "Buffer", Money.aed(BufferLedger.balance(context)))
            }
            Divider().padding(.leading, 60)
            NavigationLink {
                MonthTableView(month: month)
            } label: {
                moreRow(PocketStyle.slate.withIcon("tablecells"), "Every item in a table", "")
            }
            Divider().padding(.leading, 60)
            Button {
                sheet = .slip
            } label: {
                moreRow(PocketStyle.amber.withIcon("exclamationmark.bubble"), "Something unexpected?", "")
            }
        }
        .buttonStyle(.plain)
        .card()
    }

    private func moreRow(_ style: PocketStyle, _ title: String, _ value: String) -> some View {
        HStack(spacing: 12) {
            IconTile(style: style, size: 32)
            Text(title).font(.body.weight(.medium)).lineLimit(1)
            Spacer(minLength: 8)
            Text(value)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .lineLimit(1)
            Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 56)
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

// MARK: - Pockets & limits page

/// The pockets (Cyber, Outing…) and limits with all their numbers, off the front screen.
struct PocketsPage: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \PlanItem.order) private var planItems: [PlanItem]
    @Query private var subscriptions: [SubscriptionItem]
    @Query private var expenses: [Expense]
    @Query(sort: \BufferEntry.date, order: .reverse) private var bufferEntries: [BufferEntry]
    let month: BudgetMonth
    @State private var openPocket: MonthItem?
    @State private var splitOpen = false

    var body: some View {
        let pockets = Pockets.items(in: month)
        let limits = Pockets.limits(in: month)
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if pockets.contains(where: { $0.stillNeeds > 0.004 }) {
                    Button {
                        splitOpen = true
                    } label: {
                        Label("Split an amount between pockets", systemImage: "arrow.triangle.branch")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .tint(.pfAccent)
                }
                if !pockets.isEmpty {
                    let left = pockets.reduce(0) { $0 + max($1.pocketLeft, 0) }
                    let cap = pockets.reduce(0) { $0 + $1.cap }
                    FoldSection(id: "pockets", title: "Pockets", trailing: "\(Money.aed(left)) left of \(Money.aed(cap))", spacing: 10) {
                        ForEach(pockets) { item in
                            DetailedPocketCard(item: item, month: month,
                                               card: card(for: item),
                                               renewals: Subscriptions.isSubscriptionsName(item.name)
                                                ? Pockets.renewalsDue(in: month, subscriptions: subscriptions) : 0,
                                               send: {
                                                   withAnimation(.snappy) { Payday.markSent(item, context: context) }
                                                   Payday.recordSent(item, context: context)
                                               },
                                               open: { openPocket = item })
                        }
                    }
                }
                if !limits.isEmpty {
                    let left = limits.reduce(0) { $0 + max($1.planned - $1.spent, 0) }
                    let total = limits.reduce(0) { $0 + $1.planned }
                    FoldSection(id: "limits", title: "Limits", trailing: "\(Money.aed(left)) left of \(Money.aed(total))") {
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
                NavigationLink {
                    BufferView()
                } label: {
                    BufferSummary(entries: Array(bufferEntries.prefix(3)))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 16)
            .padding(.top, 4)
            .padding(.bottom, 40)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("Pockets & limits")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $openPocket) { item in
            PocketDetailView(item: item)
        }
        .sheet(isPresented: $splitOpen) {
            SplitSheet(month: month)
        }
    }

    private func card(for item: MonthItem) -> String {
        guard let id = item.planItemID else { return "" }
        return planItems.first { $0.uid == id }?.cardMatch ?? ""
    }
}
