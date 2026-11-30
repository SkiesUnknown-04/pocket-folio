import SwiftUI
import SwiftData

/// How a month went against the plan, suggestions, and closing it.
struct ReviewScreen: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Bindable var month: BudgetMonth

    @Query(sort: \BudgetMonth.startDate, order: .reverse) private var months: [BudgetMonth]
    @Query(sort: \PlanItem.order) private var plan: [PlanItem]
    @Query(sort: \IncomeSource.order) private var incomes: [IncomeSource]
    @Query private var expenses: [Expense]
    @Query private var subscriptions: [SubscriptionItem]
    @AppStorage(Prefs.bufferWarnKey) private var bufferWarn: Double = 5
    @AppStorage(Prefs.writtenReviewKey) private var writtenReview = true
    @State private var askingClaude = false
    @State private var closing = false

    private var hasEnded: Bool { month.endDate <= Date() }

    var body: some View {
        let totals = MonthTotals(month)
        let tips = SuggestionEngine.suggestions(
            for: month,
            months: months,
            plan: plan,
            incomePlan: incomes.reduce(0) { $0 + $1.amount },
            unsortedCount: expenses.filter { $0.item == nil }.count,
            bufferWarnPercent: bufferWarn,
            subscriptions: subscriptions)

        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(Budget.rangeText(for: month))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)

                ReviewSummary(totals: totals, movedToSavings: month.movedToSavings)

                if writtenReview && MonthWriter.isAvailable {
                    WrittenReviewCard(facts: facts(totals, tips))
                }

                Button {
                    askingClaude = true
                } label: {
                    Label("Ask Claude about this month", systemImage: "sparkles")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 48)
                }
                .buttonStyle(.bordered)
                .tint(Color.pfAccent)

                VStack(alignment: .leading, spacing: 8) {
                    SectionHeader(title: "Suggestions")
                    ForEach(tips) { tip in
                        SuggestionCard(tip: tip) { action in perform(action) }
                    }
                }

                closeSection
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 32)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("\(Budget.title(for: month)) review")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $askingClaude) {
            AskClaudeSheet(month: month)
        }
        .sheet(isPresented: $closing) {
            CloseMonthSheet(month: month) { dismiss() }
        }
    }

    @ViewBuilder
    private var closeSection: some View {
        if month.isClosed {
            Label("This month is closed", systemImage: "checkmark.seal.fill")
                .foregroundStyle(Color.pfGood)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            Button("Reopen month") {
                month.isClosed = false
                try? context.save()
            }
            .frame(maxWidth: .infinity)
        } else if hasEnded {
            Button {
                closing = true
            } label: {
                Text("Close \(Budget.title(for: month))")
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 50)
            }
            .buttonStyle(.borderedProminent)
        } else {
            Text("You can close this month once it ends.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
        }
    }

    /// Plain facts handed to the on-device model. Every number comes from the month.
    private func facts(_ t: MonthTotals, _ tips: [Suggestion]) -> String {
        var lines = [
            "Month: \(Budget.title(for: month)) (\(Budget.rangeText(for: month)))",
            "Income expected: \(Money.aed(t.income)); received so far: \(Money.aed(t.incomeReceived))",
            "Planned to go out: \(Money.aed(t.planned)); actually out: \(Money.aed(t.spent))",
            "Still left in day-to-day budgets: \(Money.aed(t.leftToSpend))",
            "Buffer in the plan (income minus planned): \(Money.aed(t.buffer))"
        ]
        for group in ItemGroup.allCases {
            lines.append("\(group.title): \(Money.aed(t.spentByGroup[group] ?? 0)) out of \(Money.aed(t.plannedByGroup[group] ?? 0)) planned")
        }
        for tip in tips where tip.tone != .good {
            lines.append("Worth noting — \(tip.title): \(tip.message)")
        }
        return lines.joined(separator: "\n")
    }

    private func perform(_ action: Suggestion.Action) {
        switch action {
        case let .raisePlan(planItemID, amount):
            if let item = plan.first(where: { $0.uid == planItemID }) {
                item.amount = amount
            }
        case let .moveLeftovers(amount):
            month.movedToSavings = amount
        case let .addPlanItem(name, amount):
            let next = (plan.map(\.order).max() ?? -1) + 1
            context.insert(PlanItem(name: name, group: .separate, kind: .budget, amount: amount, order: next))
        }
        try? context.save()
    }
}

struct WrittenReviewCard: View {
    let facts: String
    @State private var text: String?
    @State private var loading = false
    @State private var failed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Written on your iPhone", systemImage: "iphone")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.pfHeroMint)
                Spacer()
                if text != nil || failed {
                    Button {
                        Task { await write() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .tint(Color.pfHeroMint)
                    .accessibilityLabel("Write it again")
                }
            }
            if let text {
                Text(text)
                    .foregroundStyle(.white)
                    .fixedSize(horizontal: false, vertical: true)
            } else if loading {
                HStack(spacing: 8) {
                    ProgressView().tint(.white)
                    Text("Writing…").foregroundStyle(.white.opacity(0.75))
                }
            } else if failed {
                Text("Couldn’t write the review this time.")
                    .foregroundStyle(.white.opacity(0.75))
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.pfHero))
        .task(id: facts) { await write() }
    }

    private func write() async {
        loading = true
        failed = false
        let result = await MonthWriter.write(facts: facts)
        text = result
        failed = result == nil
        loading = false
    }
}

struct ReviewSummary: View {
    let totals: MonthTotals
    let movedToSavings: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                figure("Planned", totals.planned)
                figure("Spent", totals.spent)
                figure("Buffer", totals.income - totals.spent)
            }
            Divider()
            ForEach(ItemGroup.allCases) { group in
                let planned = totals.plannedByGroup[group] ?? 0
                let spent = totals.spentByGroup[group] ?? 0
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        GroupDot(group: group)
                        Text(group.shortTitle).font(.subheadline.weight(.medium))
                        Spacer()
                        Text("\(Money.aed(spent)) of \(Money.plain(planned))")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    ProgressBar(value: spent, total: planned, tint: Color.group(group))
                }
            }
            if movedToSavings > 0 {
                Label("\(Money.aed(movedToSavings)) of leftovers moved to savings", systemImage: "arrow.down.to.line")
                    .font(.footnote)
                    .foregroundStyle(Color.pfGood)
            }
        }
        .padding(16)
        .card()
    }

    private func figure(_ label: String, _ value: Double) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(Money.aed(value)).font(.headline).monospacedDigit()
                .minimumScaleFactor(0.7).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct SuggestionCard: View {
    let tip: Suggestion
    let onAction: (Suggestion.Action) -> Void

    private var toneText: String {
        switch tip.tone {
        case .watch: return "Watch"
        case .idea: return "Idea"
        case .good: return "Good"
        }
    }

    private var toneColor: Color {
        switch tip.tone {
        case .watch: return .pfWarn
        case .idea: return .pfAccent
        case .good: return .pfGood
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(toneText)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(toneColor)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(toneColor.opacity(0.14)))
                Text(tip.title).font(.subheadline.weight(.semibold))
            }
            Text(tip.message)
                .fixedSize(horizontal: false, vertical: true)
            if let action = tip.action, let title = tip.actionTitle {
                Button(title) { onAction(action) }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.regular)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .card()
    }
}

/// Shows exactly what will be sent, then hands it to the Claude app through the share sheet.
struct AskClaudeSheet: View {
    @Environment(\.dismiss) private var dismiss
    let month: BudgetMonth
    @Query(sort: \BudgetMonth.startDate, order: .reverse) private var months: [BudgetMonth]
    @Query private var subscriptions: [SubscriptionItem]
    @AppStorage(Prefs.leaveOutNamesKey) private var leaveOutNames = true
    @State private var copied = false

    private var prompt: String {
        ClaudeInsights.prompt(month: month, months: months, subscriptions: subscriptions, leaveOutNames: leaveOutNames)
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Toggle("Leave out names", isOn: $leaveOutNames)
                } footer: {
                    Text("Takes people’s names off items, so “Sarah’s Allowance” is sent as “Allowance”. Store names, card details, balances and bank alerts are never sent.")
                }

                Section("What Claude will see") {
                    Text(prompt)
                        .font(.footnote.monospaced())
                        .textSelection(.enabled)
                        .padding(.vertical, 4)
                }

                Section {
                    ShareLink(item: prompt) {
                        Label("Send to the Claude app", systemImage: "paperplane")
                    }
                    Button {
                        UIPasteboard.general.string = prompt
                        copied = true
                    } label: {
                        Label(copied ? "Copied" : "Copy instead", systemImage: copied ? "checkmark" : "doc.on.doc")
                    }
                } footer: {
                    Text("In the share sheet, pick Claude. Nothing leaves your phone until you do. For more privacy in Claude, go to Settings › Privacy and turn off Help improve Claude, and delete the chat when you’re done.")
                }
            }
            .navigationTitle("Ask Claude")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

/// Closing a month: what it really left (or how much it fell short) moves into the next one.
struct CloseMonthSheet: View {
    enum Choice: Hashable {
        case buffer
        case savings
        case budget(UUID)
        case nothing
    }

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    let month: BudgetMonth
    let onClosed: () -> Void
    @State private var choice: Choice = .buffer

    private var next: BudgetMonth? {
        Budget.month(containing: month.endDate, in: context)
    }

    var body: some View {
        let t = MonthTotals(month)
        let leftover = t.realLeftover
        let nextMonth = next
        let nextName = nextMonth.map { Budget.title(for: $0) } ?? "next month"
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(abs(leftover) < 0.5 ? "\(Budget.title(for: month)) came out even"
                             : leftover > 0 ? "\(Budget.title(for: month)) left you \(Money.aed(leftover))"
                             : "\(Budget.title(for: month)) came up \(Money.aed(-leftover)) short")
                            .font(.title3.weight(.bold))
                            .foregroundStyle(leftover < -0.5 ? Color.pfWarn : Color.primary)
                        Text("What actually came in, minus everything that went out, including untracked spending.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 4)
                }

                Section("How it adds up") {
                    line("Income received", t.incomeReceived)
                    if abs(t.carryIn) > 0.004 { line("Carried in", t.carryIn) }
                    line("− Everything out", t.spent)
                    if t.movedToSavings > 0.004 { line("− Leftovers moved to savings", t.movedToSavings) }
                    line(leftover >= 0 ? "= Left" : "= Short", abs(leftover), bold: true)
                }

                if abs(leftover) >= 0.5 {
                    Section {
                        Picker("Carry it over", selection: $choice) {
                            if leftover > 0 {
                                Text("Add it to \(nextName)’s buffer").tag(Choice.buffer)
                                Text("Mark it as moved to savings").tag(Choice.savings)
                            } else {
                                Text("Take it from \(nextName)’s buffer").tag(Choice.buffer)
                                ForEach(budgets(in: nextMonth)) { item in
                                    Text("Take it from \(item.name)").tag(Choice.budget(item.uid))
                                }
                            }
                            Text("Don’t carry it over").tag(Choice.nothing)
                        }
                        .pickerStyle(.inline)
                        .labelsHidden()
                    } header: {
                        Text(leftover > 0 ? "What to do with it" : "Where it comes from")
                    } footer: {
                        Text(leftover > 0
                             ? "Added to the buffer, it shows on \(nextName)’s Month and Plan screens."
                             : "Taken from a budget, that budget starts \(nextName) with less. From the buffer, the buffer starts lower.")
                    }
                }
            }
            .navigationTitle("Close \(Budget.title(for: month))")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .safeAreaInset(edge: .bottom) {
                Button {
                    close(leftover: leftover, next: nextMonth)
                } label: {
                    Text("Close \(Budget.title(for: month))")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 50)
                }
                .buttonStyle(.borderedProminent)
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
            }
        }
    }

    private func budgets(in month: BudgetMonth?) -> [MonthItem] {
        (month?.sortedItems ?? []).filter { $0.kind.isFlexible && $0.planItemID != nil }
    }

    private func close(leftover: Double, next found: BudgetMonth?) {
        let from = "from \(Budget.title(for: month))"
        let next = found ?? (month.endDate <= Date() ? Budget.ensureCurrentMonth(context) : nil)
        if abs(leftover) >= 0.5, let next {
            switch choice {
            case .buffer:
                next.carryIn += leftover
                next.carryNote = from
            case .savings:
                month.movedToSavings += max(leftover, 0)
            case let .budget(id):
                if let item = next.sortedItems.first(where: { $0.uid == id }) {
                    item.planned = max(item.planned + leftover, 0)
                }
            case .nothing:
                break
            }
        }
        month.isClosed = true
        try? context.save()
        dismiss()
        onClosed()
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
