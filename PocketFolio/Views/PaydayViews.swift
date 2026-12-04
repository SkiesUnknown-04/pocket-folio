import SwiftUI
import SwiftData
import UIKit

/// Everything that goes out on payday, grouped by the income that pays for it.
struct PaydayListSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Bindable var month: BudgetMonth
    @State private var flowOpen = false

    var body: some View {
        let all = Payday.all(in: month)
        let pending = Payday.pending(in: month)
        let incomes = month.sortedIncomes
        let incomeTotal = incomes.reduce(0) { $0 + $1.amount }
        let out = month.sortedItems.reduce(0) { $0 + $1.planned }
        let free = incomeTotal + month.carryIn - out
        NavigationStack {
            List {
                if !incomes.isEmpty {
                    Section {
                        ForEach(incomes) { income in
                            IncomeArrivedRow(income: income)
                        }
                    } header: {
                        Text("Income")
                    } footer: {
                        Text("With bank alerts on, a salary alert ticks this for you.")
                    }
                }

                if incomes.isEmpty {
                    Section("To send") {
                        ForEach(all) { item in
                            PaydayRow(item: item)
                        }
                    }
                } else {
                    ForEach(incomes) { income in
                        let items = all.filter { Payday.income(for: $0, in: month)?.uid == income.uid }
                        if !items.isEmpty {
                            Section("From \(income.name)") {
                                ForEach(items) { item in
                                    PaydayRow(item: item)
                                }
                            }
                        }
                    }
                }

                Section {
                    if abs(free) < 0.5 {
                        WinCard(title: "Every dirham has a job",
                                message: "\(Money.aed(incomeTotal)) in, \(Money.aed(out)) given a job.")
                            .listRowInsets(EdgeInsets())
                    } else if free > 0 {
                        Label("\(Money.aed(free)) has no job yet. It stays in your current account until the month ends.",
                              systemImage: "info.circle")
                            .font(.subheadline)
                    } else {
                        Label("The plan gives out \(Money.aed(-free)) more than comes in. Lower something in the Plan tab.",
                              systemImage: "exclamationmark.triangle")
                            .font(.subheadline)
                            .foregroundStyle(Color.pfWarn)
                    }
                }
            }
            .navigationTitle("Payday")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .safeAreaInset(edge: .bottom) {
                if !pending.isEmpty {
                    BigButton(title: "Start, one at a time", systemImage: "play.fill") { flowOpen = true }
                        .padding(.horizontal, 16)
                        .padding(.bottom, 8)
                }
            }
            .fullScreenCover(isPresented: $flowOpen) {
                PaydayFlowView(month: month, includeAll: true)
            }
        }
    }
}

struct IncomeArrivedRow: View {
    @Bindable var income: MonthIncome

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(income.name).font(.body.weight(.medium))
                Text(income.received ? "Arrived" : "Usually on the \(Ordinal.string(income.expectedDay))")
                    .font(.footnote)
                    .foregroundStyle(income.received ? Color.pfGood : Color.secondary)
            }
            Spacer(minLength: 8)
            Text(Money.aed(income.amount)).monospacedDigit().foregroundStyle(.secondary)
            if income.received {
                Button("Undo") {
                    withAnimation(.snappy) { income.received = false; income.receivedAt = nil }
                }
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(minWidth: 44, minHeight: 44)
                .buttonStyle(.borderless)
                .accessibilityLabel("Undo \(income.name) arrived")
            } else {
                PillButton(title: "It’s here", tint: .pfGood) {
                    withAnimation(.snappy) { income.received = true; income.receivedAt = Date() }
                }
                .accessibilityLabel("Mark \(income.name) arrived")
            }
        }
        .frame(minHeight: 52)
        .sensoryFeedback(.success, trigger: income.received) { _, isOn in isOn }
    }
}

struct PaydayRow: View {
    let item: MonthItem

    var body: some View {
        let style = PocketStyle.of(item: item)
        HStack(spacing: 12) {
            if item.isDone {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(Color.pfGood)
                    .frame(width: 22)
                    .accessibilityLabel("Done")
            } else {
                Circle().fill(style.bar).frame(width: 10, height: 10).frame(width: 22)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(item.isSystem ? Payday.title(for: item) + (item.systemRole == Roles.purchase ? ": \(item.name)" : "") : item.name)
                    .foregroundStyle(item.isDone ? Color.secondary : Color.primary)
                if let note {
                    Text(note).font(.footnote).foregroundStyle(style.ink)
                }
            }
            Spacer(minLength: 8)
            Text(Money.aed(item.planned)).monospacedDigit()
                .foregroundStyle(item.isDone ? Color.secondary : Color.primary)
        }
        .listRowBackground(item.planCut > 0.004 || item.isSystem ? style.tint.opacity(0.6) : nil)
    }

    private var note: String? {
        switch item.systemRole {
        case Roles.refillBuffer, Roles.refillSavings: return "Back-on-track plan"
        case Roles.purchase: return "Things to buy · kept in the buffer account"
        default: break
        }
        if item.planCut > 0.004 { return "\(Money.aed(item.planCut)) less this month · back-on-track plan" }
        return nil
    }
}

/// Payday, one transfer at a time: the amount, copy it, do it in the bank app, tap Done.
struct PaydayFlowView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    let month: BudgetMonth
    var includeAll = false

    @State private var queue: [MonthItem] = []
    @State private var total = 0
    @State private var doneCount = 0
    @State private var loaded = false
    @State private var copied = false
    @State private var tick = 0
    @State private var lastItem: MonthItem?
    @State private var lastEntry: ActivityEntry?

    var body: some View {
        VStack(spacing: 14) {
            HStack {
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.headline)
                        .foregroundStyle(.primary)
                        .frame(width: 44, height: 44)
                        .background(Circle().fill(Color(.tertiarySystemFill)))
                }
                .accessibilityLabel(queue.isEmpty ? "Close" : "Pause payday")
                Spacer()
                Text("Payday").font(.headline)
                Spacer()
                Text(queue.isEmpty ? "" : "\(min(doneCount + 1, total)) of \(total)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(width: 44, alignment: .trailing)
            }
            StepDots(done: doneCount, total: total, current: queue.isEmpty ? nil : doneCount)
            if let lastItem {
                Button {
                    undoLast()
                } label: {
                    Label("Undo \(lastItem.name)", systemImage: "arrow.uturn.backward")
                        .font(.subheadline.weight(.semibold))
                        .frame(minHeight: 44)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            if let item = queue.first {
                step(item)
            } else if loaded {
                finish
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .padding(.bottom, 20)
        .background(Color(.systemBackground))
        .sensoryFeedback(.success, trigger: tick)
        .onAppear(perform: load)
    }

    private func load() {
        guard !loaded else { return }
        var items = includeAll ? Payday.pending(in: month) : Payday.due(in: month)
        if items.isEmpty { items = Payday.pending(in: month) }
        queue = items
        total = items.count
        loaded = true
    }

    private func step(_ item: MonthItem) -> some View {
        VStack(spacing: 14) {
            Spacer(minLength: 0)
            IconTile(style: PocketStyle.of(item: item), size: 72)
            Text(item.systemRole == Roles.purchase ? "Set aside for \(item.name)" : Payday.title(for: item))
                .font(.title3.weight(.semibold))
                .multilineTextAlignment(.center)
            Text(Money.aed(item.planned))
                .font(.system(size: 56, weight: .bold, design: .rounded))
                .monospacedDigit()
                .minimumScaleFactor(0.5)
                .lineLimit(1)
            HStack(spacing: 8) {
                Text("Current account")
                Image(systemName: "arrow.right").accessibilityLabel("to")
                Text(destination(item))
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
            if item.planCut > 0.004 {
                Text("\(Money.aed(item.planCut)) less than usual · back-on-track plan")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Button {
                UIPasteboard.general.string = copyText(item.planned)
                copied = true
            } label: {
                Label(copied ? "Copied" : "Copy amount", systemImage: copied ? "checkmark" : "doc.on.doc")
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 50)
            }
            .buttonStyle(.bordered)
            .padding(.top, 8)
            Spacer(minLength: 0)
            BigButton(title: doneTitle(item), systemImage: "checkmark") { markDone(item) }
            HStack {
                Button("Skip for now") { skip() }
                    .font(.subheadline.weight(.semibold))
                    .frame(minHeight: 44)
                Spacer()
                if queue.count > 1 {
                    Text("Next: \(queue[1].name)")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
        .id(item.uid)
        .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity),
                                removal: .move(edge: .leading).combined(with: .opacity)))
    }

    private var finish: some View {
        let remaining = Payday.pending(in: month)
        return VStack(spacing: 16) {
            Spacer()
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 72))
                .foregroundStyle(Color.pfGood)
                .accessibilityHidden(true)
            Text(remaining.isEmpty ? "Your month is set" : "Done for now")
                .font(.title2.weight(.bold))
            Text(remaining.isEmpty
                 ? "Everything has a home. The Month screen now shows what you can spend each day."
                 : "\(remaining.count == 1 ? "1 transfer waits" : "\(remaining.count) transfers wait") for later. The Month screen will remind you.")
                .font(.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Spacer()
            BigButton(title: "Done") { dismiss() }
        }
    }

    private func destination(_ item: MonthItem) -> String {
        switch item.systemRole {
        case Roles.refillBuffer, Roles.purchase: return "Buffer account"
        case Roles.refillSavings: return "Savings"
        default: break
        }
        switch item.kind.role {
        case .pocket: return "\(item.name) account"
        case .savings: return "Savings"
        default: return item.name
        }
    }

    private func doneTitle(_ item: MonthItem) -> String {
        switch item.kind.role {
        case .bill: return "Done, it’s paid"
        case .savings: return "Done, it’s moved"
        default: return "Done, it’s sent"
        }
    }

    private func copyText(_ value: Double) -> String {
        if abs(value.rounded() - value) < 0.005 { return String(Int(value.rounded())) }
        return String(format: "%.2f", value)
    }

    private func markDone(_ item: MonthItem) {
        Payday.markSent(item, context: context)
        lastEntry = Payday.recordSent(item, context: context, showBar: false)
        withAnimation(.snappy) {
            lastItem = item
            queue.removeFirst()
            doneCount += 1
        }
        copied = false
        tick += 1
    }

    /// Puts the last one back as not done and shows it again.
    private func undoLast() {
        guard let item = lastItem else { return }
        if let entry = lastEntry {
            History.undo(entry, context: context)
        } else {
            Bills.undo(item, context: context)
        }
        withAnimation(.snappy) {
            queue.insert(item, at: 0)
            doneCount = max(doneCount - 1, 0)
            lastItem = nil
            lastEntry = nil
        }
    }

    private func skip() {
        withAnimation(.snappy) {
            let first = queue.removeFirst()
            // Skipping the last one leaves it for later.
            if !queue.isEmpty { queue.append(first) } else { total = max(total - 1, doneCount) }
        }
        copied = false
    }
}
