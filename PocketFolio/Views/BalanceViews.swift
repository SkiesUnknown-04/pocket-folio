import SwiftUI
import SwiftData

enum BalanceText {
    static func ago(_ date: Date) -> String {
        let cal = Calendar.current
        let days = cal.dateComponents([.day], from: cal.startOfDay(for: date), to: cal.startOfDay(for: Date())).day ?? 0
        switch days {
        case ..<1: return "today"
        case 1: return "yesterday"
        default: return "\(days) days ago"
        }
    }
}

/// The card on the Month screen.
struct BalanceCard: View {
    @Query(sort: \BalanceCheck.date, order: .reverse) private var checks: [BalanceCheck]
    let check: () -> Void

    private var subtitle: String {
        guard let last = checks.first else { return "Type what your bank shows to unlock Safe to spend" }
        return "Last checked \(BalanceText.ago(last.date))"
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "building.columns")
                .font(.title3)
                .foregroundStyle(Color.pfAccent)
                .frame(width: 40, height: 40)
                .background(RoundedRectangle(cornerRadius: 12).fill(Color.pfAccent.opacity(0.12)))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text("Balance check").font(.body.weight(.semibold))
                Text(subtitle).font(.footnote).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            PillButton(title: checks.isEmpty ? "Start" : "Check now", action: check)
        }
        .padding(12)
        .card()
    }
}

/// Step 1: what the bank shows.
struct BalanceCheckSheet: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \BalanceCheck.date, order: .reverse) private var checks: [BalanceCheck]

    @State private var account: Double = 0
    @State private var card: Double = 0
    @State private var result: BalanceCheck?
    @State private var loaded = false

    private var baseline: BalanceCheck? { checks.first(where: \.isBaseline) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        Text("Account balance")
                        Spacer()
                        AmountField(value: $account, width: 140)
                    }
                    HStack {
                        Text("Credit card owed")
                        Spacer()
                        AmountField(value: $card, width: 140)
                    }
                } header: {
                    Text("What your bank app shows right now")
                } footer: {
                    Text("Card purchases leave your account only when the bill is paid, so add what you owe on the card if you use it. Leave it at 0 if you don’t.")
                }

                Section {
                    if let baseline {
                        Label("Comparing with your starting point on \(baseline.date.formatted(.dateTime.day().month(.abbreviated)))",
                              systemImage: "clock")
                    } else {
                        Label("This will be your starting point. From the next check on, Pocket Folio can tell you what’s missing.",
                              systemImage: "flag")
                    }
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
            }
            .navigationTitle("Check your balance")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .safeAreaInset(edge: .bottom) {
                Button(action: compare) {
                    Text(baseline == nil ? "Save starting point" : "Compare")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 50)
                }
                .buttonStyle(.borderedProminent)
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
            }
            .navigationDestination(item: $result) { check in
                BalanceResultView(check: check) { dismiss() }
            }
            .onAppear {
                guard !loaded else { return }
                loaded = true
                card = checks.first?.cardOwed ?? 0
            }
        }
    }

    private func compare() {
        let check = BalanceCheck(date: Date(), accountBalance: account, cardOwed: card)
        context.insert(check)
        if let baseline {
            let comparison = BalanceEngine.compare(since: baseline, until: check.date, context: context)
            check.gap = comparison.expected - check.net
        } else {
            check.isBaseline = true
        }
        try? context.save()
        result = check
    }
}

/// Step 2: what isn't tracked, and what to do about it.
struct BalanceResultView: View {
    @Environment(\.modelContext) private var context
    @Bindable var check: BalanceCheck
    let done: () -> Void

    @State private var startFresh = true
    @State private var logged = false

    var body: some View {
        let baseline = BalanceEngine.latestBaseline(context, excluding: check.uid)
        List {
            if let baseline, !check.isBaseline || baseline.date < check.date {
                let comparison = BalanceEngine.compare(since: baseline, until: check.date, context: context)
                let gap = comparison.expected - check.net
                resultHeader(gap: gap)
                breakdown(comparison, gap: gap)
                if gap > BalanceEngine.tolerance {
                    actions(gap: gap)
                } else if gap < -BalanceEngine.tolerance {
                    Section {
                        Text("Usually a refund, or a bill marked paid that hasn’t actually gone out yet. Safe to spend already includes it, since it starts from what your bank shows.")
                            .foregroundStyle(.secondary)
                    }
                }
                Section {
                    Toggle(isOn: $startFresh) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Start counting from today")
                            Text("The next check compares with today’s balance.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            } else {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("Starting point saved", systemImage: "flag.fill")
                            .font(.title3.weight(.bold))
                            .foregroundStyle(Color.pfAccent)
                        Text("\(Money.aed(check.net)) on \(check.date.formatted(date: .abbreviated, time: .shortened)). Next time you check, Pocket Folio compares with this and tells you if anything went out without being tracked.")
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 6)
                }
            }
        }
        .navigationTitle("Balance check")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(true)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") {
                    if startFresh { check.isBaseline = true }
                    try? context.save()
                    done()
                }
            }
        }
    }

    @ViewBuilder
    private func resultHeader(gap: Double) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                if gap > BalanceEngine.tolerance {
                    Text("\(Money.aed(gap)) isn’t tracked")
                        .font(.title2.weight(.bold))
                        .foregroundStyle(Color.pfWarn)
                    Text("Your bank shows less than Pocket Folio expected, so this money went out without being logged.")
                        .foregroundStyle(.secondary)
                } else if gap < -BalanceEngine.tolerance {
                    Text("\(Money.aed(-gap)) more than expected")
                        .font(.title2.weight(.bold))
                    Text("Your bank shows more than Pocket Folio expected.")
                        .foregroundStyle(.secondary)
                } else {
                    Label("Everything matches", systemImage: "checkmark.circle.fill")
                        .font(.title2.weight(.bold))
                        .foregroundStyle(Color.pfGood)
                    Text(logged ? "Logged. Your bank and Pocket Folio now agree." : "Your bank and Pocket Folio agree, within AED 5.")
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 4)
        }
    }

    private func breakdown(_ c: BalanceComparison, gap: Double) -> some View {
        Section("How it adds up") {
            row("Starting point (\(c.baseline.date.formatted(.dateTime.day().month(.abbreviated))))", c.baseline.net)
            row("+ Income received", c.incomeReceived)
            row("− Bills paid", c.billsPaid)
            row("− Spending logged", c.spendingLogged)
            row("− Moved to savings", c.movedToSavings)
            row("Should have", c.expected, bold: true)
            row("Bank shows (account − card owed)", check.net)
            row(gap >= 0 ? "Not tracked" : "Extra", abs(gap), bold: true)
        }
    }

    private func row(_ label: String, _ value: Double, bold: Bool = false) -> some View {
        HStack {
            Text(label).font(bold ? .body.weight(.semibold) : .subheadline)
            Spacer()
            Text(Money.aed(value))
                .font(bold ? .body.weight(.semibold) : .subheadline)
                .monospacedDigit()
        }
    }

    private func actions(gap: Double) -> some View {
        Section {
            NavigationLink {
                StatementImportView()
            } label: {
                actionLabel("Find it in my statement", "Lists the payments that aren’t in the app yet", "doc.text.magnifyingglass")
            }
            NavigationLink {
                TakeFromView(total: gap, date: check.date) { logged = true }
            } label: {
                actionLabel("Take it from my budgets", "Say where it went: their “left” drops right away", "arrow.triangle.branch")
            }
            Button {
                BalanceEngine.logUntracked(gap, before: check.date, context: context)
                logged = true
            } label: {
                actionLabel("Take it all from the buffer", "Logged as Untracked; Safe to spend stays lower", "tray.and.arrow.down")
            }
            .buttonStyle(.plain)
        } header: {
            Text("What do you want to do?")
        } footer: {
            Text("Safe to spend already starts from what your bank shows, so it’s right either way. Taking it from a budget keeps your free money the same and lowers what’s left in that budget instead.")
        }
    }

    private func actionLabel(_ title: String, _ subtitle: String, _ icon: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(Color.pfAccent)
                .frame(width: 32)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.body.weight(.semibold))
                Text(subtitle).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }
}

/// Step 3: say where the missing money went. Budgets' "left" drops; the rest comes from the buffer.
struct TakeFromView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    let total: Double
    let date: Date
    let onSaved: () -> Void

    @Query(sort: \BudgetMonth.startDate, order: .reverse) private var months: [BudgetMonth]
    @State private var parts: [UUID: Double] = [:]

    private var items: [MonthItem] {
        let now = Date()
        let month = months.first { $0.startDate <= now && now < $0.endDate } ?? months.first
        return (month?.sortedItems ?? []).filter { $0.kind.isFlexible && !($0.planItemID == nil && $0.name == "Untracked") }
    }

    private var fromBudgets: Double { parts.values.reduce(0, +) }
    private var fromBuffer: Double { total - fromBudgets }

    var body: some View {
        List {
            Section {
                HStack {
                    Text("From budgets")
                    Spacer()
                    Text(Money.aed(fromBudgets)).monospacedDigit()
                }
                HStack {
                    Text("From the buffer")
                    Spacer()
                    Text(Money.aed(max(fromBuffer, 0)))
                        .monospacedDigit()
                        .foregroundStyle(fromBuffer < -0.004 ? Color.pfBad : Color.primary)
                }
                ProgressBar(value: fromBudgets, total: total, tint: Color.pfAccent, height: 8)
            } footer: {
                Text(fromBuffer < -0.004
                     ? "That’s \(Money.aed(-fromBuffer)) more than what’s missing."
                     : "Put a rough amount next to where it went. Whatever you don’t place comes from the buffer.")
            }

            Section("Take it from") {
                ForEach(items) { item in
                    HStack(spacing: 10) {
                        GroupDot(group: item.group)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.name)
                            Text("\(Money.aed(max(item.left - (parts[item.uid] ?? 0), 0))) left")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        AmountField(value: Binding(
                            get: { parts[item.uid] ?? 0 },
                            set: { parts[item.uid] = $0 }), width: 96)
                    }
                    .contextMenu {
                        Button("Take all of it from \(item.name)") {
                            parts = [item.uid: total]
                        }
                    }
                }
            }
        }
        .navigationTitle("Take \(Money.aed(total)) from…")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            Button {
                let chosen = items.compactMap { item -> (MonthItem, Double)? in
                    guard let amount = parts[item.uid], amount > 0 else { return nil }
                    return (item, amount)
                }
                BalanceEngine.logSplit(chosen, total: total, before: date, context: context)
                onSaved()
                dismiss()
            } label: {
                Text("Done")
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 50)
            }
            .buttonStyle(.borderedProminent)
            .disabled(fromBuffer < -0.004)
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
        }
    }
}

/// How Safe to spend is worked out.
struct SafeToSpendSheet: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \BalanceCheck.date, order: .reverse) private var checks: [BalanceCheck]
    let month: BudgetMonth
    @State private var checking = false

    var body: some View {
        NavigationStack {
            List {
                if let latest = checks.first {
                    let safe = SafeToSpend.compute(month: month, latest: latest, context: context)
                    Section {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(safe.amount >= 0 ? "Safe to spend" : "Short this month")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                            Text(Money.aed(abs(safe.amount)))
                                .font(.largeTitle.weight(.bold))
                                .monospacedDigit()
                                .foregroundStyle(safe.amount < 0 ? Color.pfBad : Color.primary)
                            Text(safe.amount >= 0
                                 ? "Free money after everything this month still needs."
                                 : "This month still needs more than you have. Lower a budget or take it from savings.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 4)
                    }
                    Section("In the bank now") {
                        line("Your check (\(latest.date.formatted(.dateTime.day().month(.abbreviated))))", latest.net)
                        line("+ Income since", safe.sinceCheck.incomeReceived)
                        line("− Paid since", safe.paidSinceCheck)
                        line("≈ In the bank now", safe.bankNow, bold: true)
                    }
                    Section("Still this month") {
                        line("+ Income still to come", safe.incomeExpected)
                        line("− Bills still to pay", safe.billsDue)
                        line("− Savings not moved yet", safe.savingsDue)
                        line("− Left in your budgets", safe.budgetsLeft)
                        line(safe.amount >= 0 ? "= Safe to spend" : "= Short", abs(safe.amount), bold: true)
                    }
                    Section {
                        Button {
                            checking = true
                        } label: {
                            Label("Check my balance now", systemImage: "building.columns")
                        }
                    } footer: {
                        Text("Between checks, Pocket Folio moves your last balance on by the income and payments it has tracked. Money that goes out without being tracked shows up at your next check.")
                    }
                }
            }
            .navigationTitle("Safe to spend")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .sheet(isPresented: $checking) {
                BalanceCheckSheet()
            }
        }
    }

    private func line(_ label: String, _ value: Double, bold: Bool = false) -> some View {
        HStack {
            Text(label).font(bold ? .body.weight(.semibold) : .subheadline)
            Spacer()
            Text(Money.aed(value))
                .font(bold ? .body.weight(.semibold) : .subheadline)
                .monospacedDigit()
        }
    }
}
