import SwiftUI
import SwiftData

/// To sort: one payment at a time, with a suggested home. Yes, somewhere else, or later.
struct SortFlowView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Query(sort: \Expense.date, order: .reverse) private var expenses: [Expense]
    @Query(sort: \PlanItem.order) private var plan: [PlanItem]
    @State private var skipped: Set<UUID> = []
    @State private var choosing = false
    @State private var rememberStore = true
    @State private var rememberCard = true
    @State private var sortedCount = 0
    @State private var tick = 0
    @State private var lastEntry: ActivityEntry?

    private var waiting: [Expense] {
        expenses.filter { $0.item == nil && !skipped.contains($0.uid) }
    }

    var body: some View {
        NavigationStack {
            Group {
                if let expense = waiting.first {
                    sortCard(expense, left: waiting.count)
                } else {
                    finished
                }
            }
            .padding(20)
            .navigationTitle("To sort")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    if lastEntry != nil {
                        Button {
                            undoLast()
                        } label: {
                            Label("Undo", systemImage: "arrow.uturn.backward")
                        }
                    }
                }
            }
            .sensoryFeedback(.success, trigger: tick)
        }
    }

    private func undoLast() {
        guard let entry = lastEntry else { return }
        withAnimation(.snappy) {
            History.undo(entry, context: context)
            sortedCount = max(sortedCount - 1, 0)
            lastEntry = nil
        }
    }

    private func monthFor(_ expense: Expense) -> BudgetMonth {
        Budget.month(containing: expense.date, in: context) ?? Budget.ensureCurrentMonth(context)
    }

    /// The card's pocket, a store rule, or where the same store went last time.
    private func suggestion(for expense: Expense, in month: BudgetMonth) -> (item: MonthItem, reason: String)? {
        if let item = Budget.cardItem(for: expense.card, in: month, context: context) {
            return (item, "Paid with its card")
        }
        if let item = Budget.ruleItem(for: expense.merchant, in: month, context: context) {
            return (item, "\(expense.merchant) always goes there")
        }
        let key = Budget.merchantKey(expense.merchant)
        if !key.isEmpty,
           let previous = expenses.first(where: { $0.item != nil && Budget.merchantKey($0.merchant) == key }),
           let item = month.sortedItems.first(where: { $0.planItemID != nil && $0.planItemID == previous.item?.planItemID }) {
            return (item, "Where it went last time")
        }
        return nil
    }

    private func cardText(_ card: String) -> String {
        card.allSatisfy(\.isNumber) ? "card ending \(card)" : card
    }

    private func sortCard(_ expense: Expense, left: Int) -> some View {
        let target = monthFor(expense)
        let suggested = suggestion(for: expense, in: target)
        let choices = target.sortedItems.filter { !$0.isSystem && $0.planItemID != nil }
            .sorted { rank($0) < rank($1) }
        return VStack(spacing: 18) {
            Text(left == 1 ? "1 to sort" : "\(left) to sort")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            VStack(spacing: 4) {
                Text(expense.merchant.isEmpty ? "Payment" : expense.merchant)
                    .font(.title3.weight(.semibold))
                    .multilineTextAlignment(.center)
                Text(Money.aed(expense.amount))
                    .font(.system(size: 48, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .minimumScaleFactor(0.5)
                    .lineLimit(1)
                Text(expense.date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
                     + (expense.card.isEmpty ? "" : " · \(cardText(expense.card))"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            if let suggested, !choosing {
                let style = PocketStyle.of(item: suggested.item)
                HStack(spacing: 12) {
                    IconTile(style: style)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Looks like \(suggested.item.name)").font(.body.weight(.semibold))
                        Text(suggested.reason).font(.footnote).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                .padding(14)
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(style.tint))
                Spacer(minLength: 0)
                toggles(expense, destination: suggested.item)
                BigButton(title: "Yes, \(suggested.item.name)") { assign(expense, to: suggested.item) }
                HStack(spacing: 10) {
                    Button {
                        withAnimation(.snappy) { choosing = true }
                    } label: {
                        Text("Somewhere else").font(.headline).frame(maxWidth: .infinity, minHeight: 48)
                    }
                    .buttonStyle(.bordered)
                    laterButton(expense)
                }
            } else {
                ScrollView {
                    FlowLayout(spacing: 8) {
                        ForEach(choices) { item in
                            Chip(title: item.name, selected: false) { assign(expense, to: item) }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                toggles(expense, destination: nil)
                laterButton(expense)
            }
        }
        .id(expense.uid)
        .transition(.opacity)
    }

    @ViewBuilder
    private func toggles(_ expense: Expense, destination: MonthItem?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if !expense.merchant.isEmpty {
                Toggle("Always put \(expense.merchant) there", isOn: $rememberStore)
                    .font(.subheadline)
            }
            if !expense.card.isEmpty, destination?.kind.isPocket ?? true {
                Toggle("Always put \(cardText(expense.card)) payments there", isOn: $rememberCard)
                    .font(.subheadline)
            }
        }
    }

    private func laterButton(_ expense: Expense) -> some View {
        Button {
            withAnimation(.snappy) {
                skipped.insert(expense.uid)
                choosing = false
            }
        } label: {
            Text("Later").font(.headline).frame(maxWidth: .infinity, minHeight: 48)
        }
        .buttonStyle(.bordered)
        .tint(.secondary)
    }

    private var finished: some View {
        VStack(spacing: 16) {
            Spacer()
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 64))
                .foregroundStyle(Color.pfGood)
                .accessibilityHidden(true)
            Text(skipped.isEmpty ? "All sorted" : "That’s it for now")
                .font(.title2.weight(.bold))
            Text(sortedCount == 0
                 ? (skipped.isEmpty ? "Nothing waiting." : "The rest wait for later.")
                 : "\(sortedCount) sorted.\(skipped.isEmpty ? "" : " The rest wait for later.")")
                .foregroundStyle(.secondary)
            Spacer()
            BigButton(title: "Done") { dismiss() }
        }
    }

    private func rank(_ item: MonthItem) -> Int {
        switch item.kind.role {
        case .pocket: return 0
        case .limit: return 1
        case .bill, .transfer: return 2
        default: return 3
        }
    }

    private func assign(_ expense: Expense, to item: MonthItem) {
        var steps: [UndoStep] = [.unsortExpense(expense.uid)]
        expense.item = item
        if item.kind.isOneOff {
            if !item.isDone { steps.append(.setItemDone(item.uid, false, nil)) }
            Bills.markPaid(item, on: expense.date)
        }
        if rememberStore && !expense.merchant.isEmpty {
            Budget.remember(merchant: expense.merchant, item: item, context: context)
        }
        if rememberCard, !expense.card.isEmpty, item.kind.isPocket,
           let planItem = plan.first(where: { $0.uid == item.planItemID }) {
            steps.append(.setCardMatch(planItem.uid, planItem.cardMatch))
            planItem.cardMatch = expense.card
        }
        try? context.save()
        let label = expense.merchant.isEmpty ? Money.aed(expense.amount) : "\(expense.merchant) (\(Money.aed(expense.amount)))"
        lastEntry = History.record("Sorted \(label) into \(item.name)", icon: "tray.and.arrow.down",
                                   steps: steps, context: context, showBar: false)
        withAnimation(.snappy) {
            choosing = false
            sortedCount += 1
        }
        tick += 1
    }
}

/// Settings › Cards: which card belongs to which pocket.
struct CardsView: View {
    @Query(sort: \PlanItem.order) private var plan: [PlanItem]
    @AppStorage(Prefs.sortAllKey) private var sortAll = false

    var body: some View {
        Form {
            Section {
                let pockets = plan.filter { $0.kind.isPocket }
                if pockets.isEmpty {
                    Text("No pockets yet. Make an item a Pocket in the Plan tab.")
                        .foregroundStyle(.secondary)
                }
                ForEach(pockets) { item in
                    CardRow(plan: item)
                }
            } header: {
                Text("Pocket cards")
            } footer: {
                Text("Type each card’s last 4 digits, as your bank alerts show them. Its payments then go straight into the pocket. Any other card’s payments wait in To sort.")
            }

            Section {
                Toggle("Sort every card payment myself", isOn: $sortAll)
            } footer: {
                Text("Everything waits in To sort, and you place it every couple of days.")
            }

            Section {
                Label("Only a card’s last 4 digits are kept, to know its pocket. The alert text itself is never stored.",
                      systemImage: "lock")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Cards")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct CardRow: View {
    @Bindable var plan: PlanItem

    var body: some View {
        HStack(spacing: 12) {
            IconTile(style: PocketStyle.of(plan.name), size: 32)
            Text(plan.name).lineLimit(1)
            Spacer(minLength: 8)
            TextField("Last 4", text: $plan.cardMatch)
                .keyboardType(.numbersAndPunctuation)
                .multilineTextAlignment(.trailing)
                .frame(width: 100)
        }
    }
}

/// The Sunday money check: sort, check the pockets, done. About three minutes.
struct MoneyCheckView: View {
    @Environment(\.dismiss) private var dismiss
    let month: BudgetMonth
    @Query private var expenses: [Expense]
    @State private var step = 0
    @State private var sorting = false
    @State private var updating: MonthItem?
    @State private var confirmed: Set<UUID> = []

    var body: some View {
        let unsorted = expenses.filter { $0.item == nil }.count
        NavigationStack {
            VStack(alignment: .leading, spacing: 20) {
                HStack(spacing: 6) {
                    stepLabel(0, "Sort")
                    stepLabel(1, "Pockets")
                    stepLabel(2, "Done")
                }
                switch step {
                case 0: sortStep(unsorted)
                case 1: pocketsStep
                default: doneStep
                }
            }
            .padding(20)
            .navigationTitle("Money check")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
            .sheet(isPresented: $sorting) {
                SortFlowView()
            }
            .sheet(item: $updating) { item in
                UpdateBalanceSheet(item: item)
                    .onDisappear { confirmed.insert(item.uid) }
            }
        }
    }

    private func stepLabel(_ index: Int, _ title: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Capsule()
                .fill(index <= step ? Color.pfAccent : Color(.systemGray5))
                .frame(height: 6)
            Text("\(index + 1) · \(title)")
                .font(.footnote.weight(index == step ? .semibold : .regular))
                .foregroundStyle(index == step ? Color.pfAccent : Color.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func sortStep(_ unsorted: Int) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(unsorted == 0 ? "Nothing to sort" : (unsorted == 1 ? "1 payment to sort" : "\(unsorted) payments to sort"))
                .font(.title2.weight(.bold))
            Text(unsorted == 0 ? "Every payment has a home." : "Card payments the app couldn’t place on its own.")
                .foregroundStyle(.secondary)
            Spacer()
            if unsorted > 0 {
                BigButton(title: "Sort them") { sorting = true }
                Button("Skip for now") { withAnimation(.snappy) { step = 1 } }
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 44)
            } else {
                BigButton(title: "Next") { withAnimation(.snappy) { step = 1 } }
            }
        }
    }

    private var pocketsStep: some View {
        let pockets = Pockets.items(in: month)
        return VStack(alignment: .leading, spacing: 14) {
            Text("Check your pockets").font(.title2.weight(.bold))
            Text("Does each account have about this much? If not, update it.")
                .foregroundStyle(.secondary)
            ScrollView {
                VStack(spacing: 10) {
                    ForEach(pockets) { item in
                        HStack(spacing: 12) {
                            IconTile(style: PocketStyle.of(item.name), size: 36)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(item.name).font(.body.weight(.semibold))
                                Text("About \(Money.aed(item.pocketLeft))")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 8)
                            if confirmed.contains(item.uid) {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.title2)
                                    .foregroundStyle(Color.pfGood)
                                    .accessibilityLabel("Checked")
                            } else {
                                Button("Update") { updating = item }
                                    .buttonStyle(.bordered)
                                PillButton(title: "Right") { confirmed.insert(item.uid) }
                                    .accessibilityLabel("\(item.name) looks right")
                            }
                        }
                        .padding(12)
                        .card()
                    }
                }
            }
            BigButton(title: "Next") { withAnimation(.snappy) { step = 2 } }
        }
    }

    private var doneStep: some View {
        VStack(spacing: 16) {
            Spacer()
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 64))
                .foregroundStyle(Color.pfGood)
                .accessibilityHidden(true)
            Text("All checked").font(.title2.weight(.bold))
            Text("Your numbers match your bank. See you next Sunday.")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Spacer()
            BigButton(title: "Done") {
                MoneyCheck.markDone()
                dismiss()
            }
        }
        .frame(maxWidth: .infinity)
    }
}

/// Month end in one tap: each pocket's leftover stays or goes to the buffer, as usual.
struct SweepView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    let month: BudgetMonth
    @State private var rows: [Sweep.Row] = []
    @State private var unplannedToBuffer = true
    @State private var loaded = false

    var body: some View {
        let extra = Sweep.unplanned(in: month)
        let kept = rows.reduce(0) { $0 + max($1.amount, 0) } + max(extra, 0)
        let before = BufferLedger.balance(context)
        let moved = rows.filter(\.toBuffer).reduce(0) { $0 + $1.amount }
        let after = before + moved + (unplannedToBuffer && abs(extra) >= 0.5 ? extra : 0)
        let name = Budget.title(for: month)
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if kept >= 0.5 {
                        WinCard(title: "You kept \(Money.aed(kept)) in \(name)", message: "Nice. Here’s where it goes.")
                    }
                    Text("Set up the usual way. Tap a line to change it.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 4)

                    VStack(spacing: 0) {
                        ForEach($rows) { $row in
                            Button {
                                withAnimation(.snappy) { row.toBuffer.toggle() }
                            } label: {
                                sweepLine(style: PocketStyle.of(row.item.name),
                                          title: "\(row.item.name) · \(Money.aed(row.amount))",
                                          subtitle: rowText(row))
                            }
                            .buttonStyle(.plain)
                            Divider().padding(.leading, 64)
                        }
                        if abs(extra) >= 0.5 {
                            Button {
                                withAnimation(.snappy) { unplannedToBuffer.toggle() }
                            } label: {
                                sweepLine(style: .currentAccount,
                                          title: extra > 0 ? "Not planned · \(Money.aed(extra))" : "Came up short · \(Money.aed(-extra))",
                                          subtitle: unplannedText(extra))
                            }
                            .buttonStyle(.plain)
                        }
                        if rows.isEmpty && abs(extra) < 0.5 {
                            Text("Nothing left over to move.")
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, minHeight: 64)
                        }
                    }
                    .card()

                    HStack(spacing: 12) {
                        IconTile(style: .buffer, size: 36)
                        Text("Buffer").font(.body.weight(.semibold))
                        Spacer()
                        Text("\(Money.aed(before)) → \(Money.aed(after))")
                            .font(.body.weight(.semibold))
                            .monospacedDigit()
                    }
                    .padding(14)
                    .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(PocketStyle.buffer.tint))

                    Text("Next month’s transfers will be ready for payday.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 4)
                }
                .padding(16)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Close \(name)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .safeAreaInset(edge: .bottom) {
                BigButton(title: "Looks good") {
                    let steps = Sweep.apply(month, rows: rows, unplannedToBuffer: unplannedToBuffer, context: context)
                    History.record("Closed \(Budget.title(for: month))", icon: "checkmark.seal", steps: steps, context: context)
                    dismiss()
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
            }
            .onAppear {
                guard !loaded else { return }
                loaded = true
                rows = Sweep.rows(for: month, context: context)
            }
        }
    }

    private func rowText(_ row: Sweep.Row) -> String {
        if row.amount >= 0 {
            return row.toBuffer ? "Goes to the buffer" : "Stays in \(row.item.name)"
        }
        return row.toBuffer ? "Covered from the buffer" : "\(row.item.name) starts next month short"
    }

    private func unplannedText(_ extra: Double) -> String {
        if extra >= 0 {
            return unplannedToBuffer ? "From your current account, goes to the buffer" : "Stays in your current account"
        }
        return unplannedToBuffer ? "Covered from the buffer" : "Next month starts \(Money.aed(-extra)) short"
    }

    private func sweepLine(style: PocketStyle, title: String, subtitle: String) -> some View {
        HStack(spacing: 12) {
            IconTile(style: style, size: 36)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.body.weight(.semibold)).monospacedDigit()
                Text(subtitle).font(.footnote).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Image(systemName: "arrow.left.arrow.right")
                .font(.footnote)
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 64)
        .contentShape(Rectangle())
        .accessibilityHint("Changes where it goes")
    }
}
