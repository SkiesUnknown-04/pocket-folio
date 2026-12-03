import SwiftUI
import SwiftData
import Charts

/// The History tab: every month so far.
struct HistoryScreen: View {
    @Query(sort: \BudgetMonth.startDate, order: .reverse) private var months: [BudgetMonth]

    var body: some View {
        List {
            if months.count > 1 {
                Section("Spent each month") {
                    Chart(Array(months.prefix(12).reversed())) { month in
                        BarMark(x: .value("Month", Budget.shortTitle(for: month)),
                                y: .value("Spent", MonthTotals(month).spent))
                            .foregroundStyle(Color.pfAccent)
                            .cornerRadius(4)
                    }
                    .frame(height: 180)
                    .padding(.vertical, 8)
                }
            }

            Section("Months") {
                if months.isEmpty {
                    Text("Your first month appears here.").foregroundStyle(.secondary)
                }
                ForEach(months) { month in
                    NavigationLink {
                        ReviewScreen(month: month)
                    } label: {
                        HistoryRow(month: month)
                    }
                }
            }
        }
        .navigationTitle("History")
    }
}

struct HistoryRow: View {
    let month: BudgetMonth

    var body: some View {
        let t = MonthTotals(month)
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(Budget.title(for: month)).font(.body.weight(.medium))
                    if month.isClosed {
                        Image(systemName: "checkmark.seal.fill")
                            .font(.caption)
                            .foregroundStyle(Color.pfGood)
                            .accessibilityLabel("Closed")
                    }
                }
                Text(Budget.rangeText(for: month))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text("\(Money.aed(t.spent)) of \(Money.plain(t.planned))")
                    .font(.subheadline)
                    .monospacedDigit()
                Text("Buffer \(Money.aed(t.buffer))")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
        }
    }
}
