import SwiftUI
import SwiftData

struct ExpenseDraft: Identifiable {
    let id = UUID()
    var existing: Expense? = nil
    var presetItem: MonthItem? = nil
}

/// The Month tab: today's budget month.
struct MonthScreen: View {
    @Query(sort: \BudgetMonth.startDate, order: .reverse) private var months: [BudgetMonth]
    @Query private var expenses: [Expense]

    private var current: BudgetMonth? {
        let now = Date()
        return months.first { $0.startDate <= now && now < $0.endDate } ?? months.first
    }

    private var unsorted: [Expense] {
        expenses.filter { $0.item == nil }.sorted { $0.date > $1.date }
    }

    private var unclosedPast: BudgetMonth? {
        let now = Date()
        return months.first { $0.endDate <= now && !$0.isClosed }
    }

    var body: some View {
        if let month = current {
            MonthDetail(month: month, unsorted: unsorted, unclosedPast: unclosedPast)
        } else {
            ProgressView()
        }
    }
}

/// One month: summary, income, bills, spending and savings.
struct MonthDetail: View {
    @Bindable var month: BudgetMonth
    var unsorted: [Expense] = []
    var unclosedPast: BudgetMonth? = nil

    @Environment(\.modelContext) private var context
    @State private var draft: ExpenseDraft?
    @State private var payingBill: MonthItem?
    @State private var detailItem: MonthItem?
    @State private var justPaid: MonthItem?
    @State private var paidTick = 0
    @State private var checkingBalance = false

    private func markPaid(_ item: MonthItem) {
        withAnimation(.snappy) { Bills.markPaid(item) }
        try? context.save()
        justPaid = item
        paidTick += 1
    }

    private func undoPaid(_ item: MonthItem) {
        withAnimation(.snappy) { Bills.undo(item, context: context) }
        if justPaid?.uid == item.uid { justPaid = nil }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text([Budget.rangeText(for: month), Budget.dayText(for: month)].compactMap { $0 }.joined(separator: " · "))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)

                if let past = unclosedPast, past.uid != month.uid {
                    CloseMonthBanner(month: past)
                }

                HeroCard(month: month)

                BalanceCard { checkingBalance = true }

                if !unsorted.isEmpty {
                    InboxCard(expenses: unsorted) { expense in
                        draft = ExpenseDraft(existing: expense)
                    }
                }

                IncomeSection(month: month)
                BillsSection(month: month,
                             pay: markPaid,
                             open: { payingBill = $0 },
                             details: { detailItem = $0 },
                             undo: undoPaid)
                SpendingSection(month: month)
                SavingsSection(month: month)
            }
            .padding(.horizontal, 16)
            .padding(.top, 4)
            .padding(.bottom, 96)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle(Budget.title(for: month))
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink {
                    ReviewScreen(month: month)
                } label: {
                    Text("Review")
                }
            }
        }
        .overlay(alignment: .bottomTrailing) {
            Button {
                draft = ExpenseDraft()
            } label: {
                Image(systemName: "plus")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(Color.pfOnAccent)
                    .frame(width: 58, height: 58)
                    .background(Circle().fill(Color.pfAccent))
                    .shadow(color: .black.opacity(0.2), radius: 10, y: 6)
            }
            .accessibilityLabel("Add spending")
            .padding(20)
        }
        .overlay(alignment: .bottom) {
            if let item = justPaid {
                UndoBar(text: "\(item.name) marked paid") { undoPaid(item) }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 92)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.snappy, value: justPaid?.uid)
        .task(id: paidTick) {
            guard paidTick > 0 else { return }
            try? await Task.sleep(for: .seconds(4))
            justPaid = nil
        }
        .sensoryFeedback(.success, trigger: paidTick)
        .sheet(item: $draft) { d in
            AddExpenseView(month: month, existing: d.existing, presetItem: d.presetItem)
        }
        .sheet(item: $payingBill) { bill in
            PayBillSheet(item: bill) { paid in
                justPaid = paid
                paidTick += 1
            }
        }
        .navigationDestination(item: $detailItem) { item in
            ItemDetailView(item: item)
        }
        .sheet(isPresented: $checkingBalance) {
            BalanceCheckSheet()
        }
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

struct HeroCard: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \BalanceCheck.date, order: .reverse) private var checks: [BalanceCheck]
    let month: BudgetMonth
    @State private var showingSafe = false

    private var isCurrent: Bool {
        let now = Date()
        return month.startDate <= now && now < month.endDate
    }

    var body: some View {
        let t = MonthTotals(month)
        let safe = (isCurrent ? checks.first : nil).map { SafeToSpend.compute(month: month, latest: $0, context: context) }
        VStack(alignment: .leading, spacing: 14) {
            if let safe {
                Button {
                    showingSafe = true
                } label: {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(safe.amount >= 0 ? "Safe to spend" : "Short this month")
                                .font(.footnote)
                                .foregroundStyle(.white.opacity(0.75))
                            Text(Money.aed(abs(safe.amount)))
                                .font(.system(size: 40, weight: .bold, design: .rounded))
                                .monospacedDigit()
                                .minimumScaleFactor(0.6)
                                .lineLimit(1)
                                .foregroundStyle(safe.amount < 0 ? Color(UIColor(hex: 0xF5A397)) : Color.white)
                            Text("Bank ≈ \(Money.aed(safe.bankNow)) · checked \(BalanceText.ago(safe.check.date))")
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.7))
                        }
                        Spacer(minLength: 8)
                        Image(systemName: "info.circle")
                            .font(.title3)
                            .foregroundStyle(Color.pfHeroMint)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Shows how Safe to spend is worked out")
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Left to spend")
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.75))
                    Text(Money.aed(t.leftToSpend))
                        .font(.system(size: 40, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .minimumScaleFactor(0.6)
                        .lineLimit(1)
                }
            }
            ProgressBar(value: t.flexibleSpent, total: t.flexiblePlanned, tint: Color.pfHeroMint,
                        track: .white.opacity(0.15), height: 8)
            HStack(alignment: .top) {
                if safe != nil {
                    stat("Left in budgets", t.leftToSpend)
                } else {
                    stat("Income", t.income)
                }
                stat("Planned", t.planned)
                stat("Spent", t.spent)
            }
            Divider().overlay(Color.white.opacity(0.2))
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Surplus buffer")
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.75))
                    Spacer()
                    Text("\(Money.aed(t.buffer)) · \(Money.percent(t.buffer, of: t.income))")
                        .font(.footnote.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(t.buffer < 0 ? Color(UIColor(hex: 0xF5A397)) : Color.pfHeroMint)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(Color.white.opacity(0.1)))
                }
                if abs(t.carryIn) > 0.004 {
                    Text(t.carryIn < 0
                         ? "Includes \(Money.aed(-t.carryIn)) short \(month.carryNote.lowercased())"
                         : "Includes \(Money.aed(t.carryIn)) extra \(month.carryNote.lowercased())")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.7))
                }
            }
        }
        .padding(20)
        .foregroundStyle(.white)
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Color.pfHero))
        .sheet(isPresented: $showingSafe) {
            SafeToSpendSheet(month: month)
        }
    }

    private func stat(_ label: String, _ value: Double) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption).foregroundStyle(.white.opacity(0.75))
            Text(Money.aed(value)).font(.subheadline.weight(.semibold)).monospacedDigit()
                .minimumScaleFactor(0.7).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct InboxCard: View {
    let expenses: [Expense]
    let sort: (Expense) -> Void

    var body: some View {
        let first = expenses[0]
        HStack(spacing: 12) {
            Image(systemName: "creditcard")
                .font(.title3)
                .foregroundStyle(Color.pfAccent)
                .frame(width: 40, height: 40)
                .background(RoundedRectangle(cornerRadius: 12).fill(Color.pfAccent.opacity(0.12)))
            VStack(alignment: .leading, spacing: 1) {
                Text(expenses.count == 1 ? "1 payment to sort" : "\(expenses.count) payments to sort")
                    .font(.body.weight(.semibold))
                Text("\(first.merchant.isEmpty ? "Payment" : first.merchant) · \(Money.aed(first.amount))")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            Button("Sort") { sort(first) }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
        }
        .padding(12)
        .card()
    }
}

struct CloseMonthBanner: View {
    let month: BudgetMonth

    var body: some View {
        NavigationLink {
            ReviewScreen(month: month)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "checklist")
                    .font(.title3)
                    .foregroundStyle(Color.pfWarn)
                VStack(alignment: .leading, spacing: 1) {
                    Text("\(Budget.title(for: month)) isn’t closed yet")
                        .font(.body.weight(.semibold))
                    Text("Review it to see how it went and close it.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(.tertiary)
            }
            .padding(12)
            .card()
        }
        .buttonStyle(.plain)
    }
}

struct IncomeSection: View {
    let month: BudgetMonth

    var body: some View {
        let incomes = month.sortedIncomes
        if !incomes.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                SectionHeader(title: "Income",
                              trailing: "\(incomes.filter(\.received).count) of \(incomes.count) received")
                VStack(spacing: 0) {
                    ForEach(incomes) { income in
                        IncomeCheckRow(income: income)
                        if income.uid != incomes.last?.uid {
                            Divider().padding(.leading, 56)
                        }
                    }
                }
                .card()
            }
        }
    }
}

struct IncomeCheckRow: View {
    @Bindable var income: MonthIncome

    var body: some View {
        HStack(spacing: 12) {
            if income.received {
                Image(systemName: "checkmark.circle.fill")
                    .font(.title2)
                    .foregroundStyle(Color.pfGood)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(income.name).font(.body.weight(.medium))
                Text(income.received ? "Received" : "Expected around the \(Ordinal.string(income.expectedDay))")
                    .font(.footnote)
                    .foregroundStyle(income.received ? Color.pfGood : Color.secondary)
            }
            Spacer(minLength: 8)
            Text(Money.aed(income.amount)).monospacedDigit()
                .foregroundStyle(income.received ? Color.secondary : Color.primary)
            if income.received {
                Button("Undo") { withAnimation(.snappy) { income.received = false; income.receivedAt = nil } }
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 44, minHeight: 44)
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Undo \(income.name) received")
            } else {
                PillButton(title: "Received", tint: .pfGood) {
                    withAnimation(.snappy) { income.received = true; income.receivedAt = Date() }
                }
                .accessibilityLabel("Mark \(income.name) received")
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, 10)
        .frame(minHeight: 60)
        .sensoryFeedback(.success, trigger: income.received) { _, isOn in isOn }
    }
}

struct BillsSection: View {
    let month: BudgetMonth
    let pay: (MonthItem) -> Void
    let open: (MonthItem) -> Void
    let details: (MonthItem) -> Void
    let undo: (MonthItem) -> Void

    var body: some View {
        let bills = month.sortedItems.filter { $0.kind == .bill }
        if !bills.isEmpty {
            let toPay = bills.filter { !$0.isDone }
            let paid = bills.filter(\.isDone).sorted { ($0.paidAt ?? .distantPast) > ($1.paidAt ?? .distantPast) }
            let leftToPay = toPay.reduce(0) { $0 + max($1.planned - $1.logged, 0) }
            VStack(alignment: .leading, spacing: 8) {
                SectionHeader(title: "Bills", trailing: "\(paid.count) of \(bills.count) paid")

                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("Left to pay").font(.footnote).foregroundStyle(.secondary)
                        Spacer()
                        Text(Money.aed(leftToPay)).font(.headline).monospacedDigit()
                    }
                    SegmentBar(done: paid.count, total: bills.count)
                }
                .padding(14)
                .card()

                if !toPay.isEmpty {
                    VStack(spacing: 0) {
                        ForEach(toPay) { bill in
                            ToPayRow(item: bill,
                                     pay: { pay(bill) },
                                     open: { open(bill) },
                                     details: { details(bill) })
                            if bill.uid != toPay.last?.uid {
                                Divider().padding(.leading, 16)
                            }
                        }
                    }
                    .card()
                    Text("Tap Pay when it’s paid. Tap a bill to pay a different amount, or hold it for more.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 4)
                }

                if !paid.isEmpty {
                    Text("Paid")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 4)
                        .padding(.top, 6)
                    VStack(spacing: 0) {
                        ForEach(paid) { bill in
                            PaidRow(item: bill,
                                    undo: { undo(bill) },
                                    details: { details(bill) })
                            if bill.uid != paid.last?.uid {
                                Divider().padding(.leading, 54)
                            }
                        }
                    }
                    .card()
                }
            }
        }
    }
}

struct SegmentBar: View {
    let done: Int
    let total: Int

    var body: some View {
        HStack(spacing: 4) {
            ForEach(0..<max(total, 1), id: \.self) { index in
                Capsule()
                    .fill(index < done ? Color.pfAccent : Color(.systemGray5))
                    .frame(height: 8)
            }
        }
        .accessibilityElement()
        .accessibilityLabel("\(done) of \(total) bills paid")
    }
}

struct ToPayRow: View {
    let item: MonthItem
    let pay: () -> Void
    let open: () -> Void
    let details: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button(action: open) {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.name).font(.body.weight(.medium))
                        if item.logged > 0 {
                            Text("\(Money.aed(item.logged)) logged so far")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 8)
                    Text(Money.aed(item.planned)).monospacedDigit()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Pay a different amount")

            PillButton(title: "Pay", action: pay)
                .accessibilityLabel("Mark \(item.name) paid")
        }
        .padding(.leading, 16)
        .padding(.trailing, 10)
        .frame(minHeight: 64)
        .contextMenu {
            Button(action: pay) { Label("Mark paid", systemImage: "checkmark.circle") }
            Button(action: open) { Label("Pay a different amount", systemImage: "pencil") }
            Button(action: details) { Label("Payments and details", systemImage: "list.bullet") }
        }
    }
}

struct PaidRow: View {
    let item: MonthItem
    let undo: () -> Void
    let details: () -> Void

    private var paidText: String {
        guard let date = item.paidAt else { return "Paid" }
        let cal = Calendar.current
        if cal.isDateInToday(date) { return "Paid today" }
        if cal.isDateInYesterday(date) { return "Paid yesterday" }
        return "Paid \(date.formatted(.dateTime.day().month(.abbreviated)))"
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "checkmark.circle.fill")
                .font(.title2)
                .foregroundStyle(Color.pfGood)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.name).font(.body.weight(.medium)).foregroundStyle(.secondary)
                Text(paidText).font(.footnote).foregroundStyle(Color.pfGood)
            }
            Spacer(minLength: 8)
            Text(Money.aed(item.spent)).monospacedDigit().foregroundStyle(.secondary)
            Button("Undo", action: undo)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(minWidth: 44, minHeight: 44)
                .buttonStyle(.borderless)
                .accessibilityLabel("Undo \(item.name) paid")
        }
        .padding(.leading, 14)
        .padding(.trailing, 6)
        .frame(minHeight: 60)
        .contentShape(Rectangle())
        .contextMenu {
            Button(action: undo) { Label("Not paid yet", systemImage: "arrow.uturn.backward") }
            Button(action: details) { Label("Payments and details", systemImage: "list.bullet") }
        }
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

struct SpendingSection: View {
    let month: BudgetMonth

    var body: some View {
        let items = month.sortedItems.filter { $0.kind.isFlexible }
        if !items.isEmpty {
            let spent = items.reduce(0) { $0 + $1.spent }
            let planned = items.reduce(0) { $0 + $1.planned }
            VStack(alignment: .leading, spacing: 8) {
                SectionHeader(title: "Spending", trailing: "\(Money.aed(spent)) of \(Money.plain(planned))")
                VStack(spacing: 0) {
                    ForEach(items) { item in
                        NavigationLink {
                            ItemDetailView(item: item)
                        } label: {
                            SpendingRow(item: item)
                        }
                        .buttonStyle(.plain)
                        if item.uid != items.last?.uid {
                            Divider().padding(.leading, 16)
                        }
                    }
                }
                .card()
            }
        }
    }
}

struct SpendingRow: View {
    let item: MonthItem

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                GroupDot(group: item.group)
                Text(item.name).font(.body.weight(.medium)).lineLimit(1)
                if item.kind == .tracked { KindChip(kind: item.kind) }
                Spacer(minLength: 8)
                (Text(Money.aed(item.spent)).fontWeight(.semibold).foregroundColor(.primary)
                 + Text(" of \(Money.plain(item.planned))").foregroundColor(.secondary))
                    .font(.subheadline)
                    .monospacedDigit()
            }
            ProgressBar(value: item.spent, total: item.planned, tint: Color.group(item.group))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
        .contentShape(Rectangle())
    }
}

struct SavingsSection: View {
    let month: BudgetMonth

    var body: some View {
        let items = month.sortedItems.filter { $0.kind == .savings }
        if !items.isEmpty {
            let planned = items.reduce(0) { $0 + $1.planned }
            VStack(alignment: .leading, spacing: 8) {
                SectionHeader(title: "Savings", trailing: "\(Money.aed(planned)) this month")
                VStack(spacing: 0) {
                    ForEach(items) { item in
                        SavingsRow(item: item)
                        if item.uid != items.last?.uid {
                            Divider().padding(.leading, 16)
                        }
                    }
                }
                .card()
            }
        }
    }
}

struct SavingsRow: View {
    @Bindable var item: MonthItem

    var body: some View {
        HStack(spacing: 12) {
            if item.isDone {
                Image(systemName: "checkmark.circle.fill")
                    .font(.title2)
                    .foregroundStyle(Color.pfGood)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(item.name).font(.body.weight(.medium))
                Text("\(Money.aed(item.planned)) · \(item.isDone ? "moved" : "not moved yet")")
                    .font(.footnote)
                    .foregroundStyle(item.isDone ? Color.pfGood : Color.secondary)
            }
            Spacer(minLength: 8)
            if item.isDone {
                Button("Undo") { withAnimation(.snappy) { item.isDone = false; item.paidAt = nil } }
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 44, minHeight: 44)
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Undo \(item.name) moved")
            } else {
                PillButton(title: "Moved") {
                    withAnimation(.snappy) { Bills.markPaid(item) }
                }
                .accessibilityLabel("Mark \(item.name) moved")
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, 10)
        .frame(minHeight: 60)
        .sensoryFeedback(.success, trigger: item.isDone) { _, isOn in isOn }
    }
}
