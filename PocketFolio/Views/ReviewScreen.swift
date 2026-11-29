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
    @AppStorage(Prefs.bufferWarnKey) private var bufferWarn: Double = 5

    private var hasEnded: Bool { month.endDate <= Date() }

    var body: some View {
        let totals = MonthTotals(month)
        let tips = SuggestionEngine.suggestions(
            for: month,
            months: months,
            plan: plan,
            incomePlan: incomes.reduce(0) { $0 + $1.amount },
            unsortedCount: expenses.filter { $0.item == nil }.count,
            bufferWarnPercent: bufferWarn)

        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(Budget.rangeText(for: month))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)

                ReviewSummary(totals: totals, movedToSavings: month.movedToSavings)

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
                month.isClosed = true
                try? context.save()
                dismiss()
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

    private func perform(_ action: Suggestion.Action) {
        switch action {
        case let .raisePlan(planItemID, amount):
            if let item = plan.first(where: { $0.uid == planItemID }) {
                item.amount = amount
            }
        case let .moveLeftovers(amount):
            month.movedToSavings = amount
        }
        try? context.save()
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
