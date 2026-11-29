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

    @State private var draft: ExpenseDraft?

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

                if !unsorted.isEmpty {
                    InboxCard(expenses: unsorted) { expense in
                        draft = ExpenseDraft(existing: expense)
                    }
                }

                IncomeSection(month: month)
                BillsSection(month: month)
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
        .sheet(item: $draft) { d in
            AddExpenseView(month: month, existing: d.existing, presetItem: d.presetItem)
        }
    }
}

struct HeroCard: View {
    let month: BudgetMonth

    var body: some View {
        let t = MonthTotals(month)
        VStack(alignment: .leading, spacing: 14) {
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
            ProgressBar(value: t.flexibleSpent, total: t.flexiblePlanned, tint: Color.pfHeroMint,
                        track: .white.opacity(0.15), height: 8)
            HStack(alignment: .top) {
                stat("Income", t.income)
                stat("Planned", t.planned)
                stat("Spent", t.spent)
            }
            Divider().overlay(Color.white.opacity(0.2))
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
        }
        .padding(20)
        .foregroundStyle(.white)
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Color.pfHero))
        .accessibilityElement(children: .combine)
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
        HStack(spacing: 6) {
            CheckCircle(isOn: income.received, label: "\(income.name) received") {
                income.received.toggle()
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(income.name).font(.body.weight(.medium))
                Text("Expected around the \(Ordinal.string(income.expectedDay))")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Text(Money.aed(income.amount)).monospacedDigit()
        }
        .padding(.leading, 6)
        .padding(.trailing, 16)
        .frame(minHeight: 56)
    }
}

struct BillsSection: View {
    let month: BudgetMonth

    var body: some View {
        let bills = month.sortedItems.filter { $0.kind == .bill }
        if !bills.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                SectionHeader(title: "Bills",
                              trailing: "\(bills.filter(\.isDone).count) of \(bills.count) paid")
                VStack(spacing: 0) {
                    ForEach(bills) { bill in
                        BillRow(item: bill)
                        if bill.uid != bills.last?.uid {
                            Divider().padding(.leading, 56)
                        }
                    }
                }
                .card()
            }
        }
    }
}

struct BillRow: View {
    @Bindable var item: MonthItem

    var body: some View {
        HStack(spacing: 6) {
            CheckCircle(isOn: item.isDone, label: "\(item.name) paid") {
                item.isDone.toggle()
            }
            NavigationLink {
                ItemDetailView(item: item)
            } label: {
                HStack {
                    Text(item.name).font(.body.weight(.medium))
                    Spacer()
                    Text(Money.aed(item.logged > 0 ? item.logged : item.planned))
                        .monospacedDigit()
                        .foregroundStyle(item.isDone ? Color.secondary : Color.primary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.leading, 6)
        .padding(.trailing, 16)
        .frame(minHeight: 52)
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
            VStack(alignment: .leading, spacing: 1) {
                Text(item.name).font(.body.weight(.medium))
                Text("\(Money.aed(item.planned)) · \(item.isDone ? "moved" : "not moved yet")")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button(item.isDone ? "Moved" : "Mark moved") {
                item.isDone.toggle()
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .tint(item.isDone ? Color.pfGood : Color.pfAccent)
        }
        .padding(.leading, 16)
        .padding(.trailing, 12)
        .padding(.vertical, 10)
    }
}
