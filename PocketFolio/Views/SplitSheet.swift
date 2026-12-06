import SwiftUI
import SwiftData

/// Not enough for every pocket: type what there is, tick the pockets, and it's shared out
/// in the same ratio as their planned amounts. What isn't sent stays in "Left to pay" for
/// this month; the next month starts fresh.
struct SplitSheet: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \BalanceCheck.date, order: .reverse) private var checks: [BalanceCheck]
    let month: BudgetMonth

    @State private var amount: Double = 0
    @State private var picked: Set<UUID> = []
    /// Shares changed by hand. The others share out what's left.
    @State private var fixed: [UUID: Double] = [:]
    @State private var loaded = false

    private var pockets: [MonthItem] {
        Pockets.items(in: month).filter { $0.stillNeeds > 0.004 }
    }

    private var chosen: [MonthItem] { pockets.filter { picked.contains($0.uid) } }

    /// Each ticked pocket's share, in whole dirhams, never more than it still needs.
    private var shares: [UUID: Double] {
        var out: [UUID: Double] = [:]
        var pool = max(amount, 0)
        for item in chosen {
            if let value = fixed[item.uid] {
                let share = min(max(value, 0), item.stillNeeds, pool)
                out[item.uid] = share
                pool -= share
            }
        }
        let free = chosen.filter { fixed[$0.uid] == nil }
        let base = free.reduce(0) { $0 + $1.stillNeeds }
        guard base > 0.004 else { return out }
        var used = 0.0
        for item in free {
            let share = min((pool * item.stillNeeds / base).rounded(.down), item.stillNeeds)
            out[item.uid] = share
            used += share
        }
        // Rounding leaves a few dirhams: they go to the biggest pockets that still have room.
        var spare = pool - used
        for item in free.sorted(by: { $0.stillNeeds > $1.stillNeeds }) where spare >= 0.004 {
            let room = item.stillNeeds - (out[item.uid] ?? 0)
            let extra = min(room, spare)
            if extra > 0.004 {
                out[item.uid] = (out[item.uid] ?? 0) + extra
                spare -= extra
            }
        }
        return out
    }

    var body: some View {
        let current = shares
        let total = chosen.reduce(0) { $0 + (current[$1.uid] ?? 0) }
        let needed = chosen.reduce(0) { $0 + $1.stillNeeds }
        NavigationStack {
            Form {
                if pockets.isEmpty {
                    Section {
                        Text("Every pocket has its money for this month.")
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Section {
                        HStack {
                            Text("Amount (AED)")
                            Spacer()
                            AmountField(value: $amount)
                        }
                    } header: {
                        Text("How much can you send?")
                    } footer: {
                        if let check = checks.first, month.startDate <= Date(), Date() < month.endDate {
                            let safe = SafeToSpend.compute(month: month, latest: check, context: context)
                            Text("In your account now: \(Money.aed(safe.bankNow)).")
                        }
                    }

                    Section {
                        ForEach(pockets) { item in
                            row(item, share: current[item.uid] ?? 0)
                        }
                        if !fixed.isEmpty {
                            Button("Back to the plan’s ratio") {
                                withAnimation(.snappy) { fixed = [:] }
                            }
                        }
                    } header: {
                        Text("Split between")
                    } footer: {
                        Text("Shared in the same ratio as what each pocket still needs. Change one amount and the others adjust.")
                    }

                    Section {
                        LabeledContent("Sending now", value: Money.aed(total))
                        if amount - total > 0.5 && !chosen.isEmpty {
                            LabeledContent("Not needed", value: Money.aed(amount - total))
                        }
                        LabeledContent("Still to send after this", value: Money.aed(max(needed - total, 0)))
                    } footer: {
                        Text("What’s still to send stays in Left to pay, so you can top up later this month. It isn’t carried into next month.")
                    }
                }
            }
            .navigationTitle("Split between pockets")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Send") { send(current) }
                        .disabled(total < 0.5)
                }
            }
            .onAppear(perform: load)
        }
    }

    private func row(_ item: MonthItem, share: Double) -> some View {
        let isOn = picked.contains(item.uid)
        return HStack(spacing: 12) {
            Button {
                withAnimation(.snappy) {
                    if isOn {
                        picked.remove(item.uid)
                        fixed[item.uid] = nil
                    } else {
                        picked.insert(item.uid)
                    }
                }
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .foregroundStyle(isOn ? Color.pfAccent : Color.secondary)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.name).font(.body.weight(.medium)).foregroundStyle(Color.primary)
                        Text(item.skipped ? "Skipped this month · needs \(Money.aed(item.stillNeeds))" : "Needs \(Money.aed(item.stillNeeds))")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(item.name), needs \(Money.aed(item.stillNeeds))")
            .accessibilityValue(isOn ? "Included" : "Left out")
            Spacer(minLength: 8)
            if isOn {
                AmountField(value: Binding(
                    get: { share },
                    set: { fixed[item.uid] = $0 }
                ), width: 96)
                .accessibilityLabel("\(item.name) gets")
            }
        }
        .frame(minHeight: 48)
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        // Ones skipped this month start unticked; tick one to send it something anyway.
        picked = Set(pockets.filter { !$0.skipped }.map(\.uid))
    }

    private func send(_ shares: [UUID: Double]) {
        var steps: [UndoStep] = []
        var total = 0.0
        var count = 0
        let now = Date()
        for item in chosen {
            let share = shares[item.uid] ?? 0
            guard share > 0.004 else { continue }
            if share >= item.stillNeeds - 0.004 {
                // All of it: the pocket has its money for the month.
                steps.append(.setItemDone(item.uid, false, item.paidAt))
                if item.skipped {
                    steps.append(.setItemSkipped(item.uid, true))
                    item.skipped = false
                }
                Bills.markPaid(item, on: now)
            } else {
                steps.append(.addToItem(item.uid, "sentPart", -share))
                item.sentPart += share
                item.sentPartAt = now
            }
            total += share
            count += 1
        }
        try? context.save()
        History.record("Split \(Money.aed(total)) between \(count == 1 ? "1 pocket" : "\(count) pockets")",
                       icon: "arrow.triangle.branch", steps: steps, context: context)
        dismiss()
    }
}
