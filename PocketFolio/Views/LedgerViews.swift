import SwiftUI
import SwiftData

/// One line in an account's history.
struct LedgerRow: View {
    let line: Ledger.Line

    var body: some View {
        let isIn = line.amount >= 0
        HStack(spacing: 12) {
            Image(systemName: line.icon)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(isIn ? Color.pfGood : Color.secondary)
                .frame(width: 30, height: 30)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color(.tertiarySystemFill)))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(line.title).lineLimit(1)
                Text(detail).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            Text((isIn ? "+ " : "− ") + Money.aed(abs(line.amount)))
                .monospacedDigit()
                .foregroundStyle(isIn ? Color.pfGood : Color.primary)
            if !isInfo {
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var isInfo: Bool {
        if case .info = line.kind { return true }
        return false
    }

    private var detail: String {
        let date = line.date.formatted(.dateTime.day().month(.abbreviated))
        return line.detail.isEmpty ? date : "\(date) · \(line.detail)"
    }
}

/// Swipe-to-remove for history lines, each with its own undo.
enum LedgerActions {
    static func removeTitle(_ kind: Ledger.Kind) -> String? {
        switch kind {
        case .payment, .move, .bufferEntry: return "Delete"
        case .sent: return "Not sent"
        case .carried, .olderTopUps: return "Remove"
        case .info: return nil
        }
    }

    static func remove(_ line: Ledger.Line, accountName: String, context: ModelContext) {
        var steps: [UndoStep] = []
        switch line.kind {
        case let .payment(expense):
            History.deletedPayment(expense, context: context)
            context.delete(expense)
            try? context.save()
            return
        case let .move(move):
            steps = Ledger.deleteMove(move, context: context)
        case let .sent(item):
            steps = Ledger.unsend(item, context: context)
        case let .bufferEntry(entry):
            steps = Ledger.deleteBufferEntry(entry, context: context)
        case let .carried(item):
            steps = Ledger.setCarried(item, to: 0, context: context)
        case let .olderTopUps(item):
            steps = Ledger.setOlderTopUps(item, to: 0, current: line.amount, context: context)
        case .info:
            return
        }
        try? context.save()
        History.record("Removed “\(line.title)” from \(accountName)", icon: "trash", steps: steps, context: context)
    }
}

/// Adjust one history line: its amount (and for some, the date and a note). The balance follows.
struct LineEditSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    let line: Ledger.Line
    let accountName: String

    @State private var amount: Double = 0
    @State private var isOut = false
    @State private var note = ""
    @State private var date = Date()
    @State private var loaded = false

    private var hasDirection: Bool {
        switch line.kind {
        case .carried, .olderTopUps, .bufferEntry: return true
        default: return false
        }
    }

    private var hasDateAndNote: Bool {
        switch line.kind {
        case .move, .bufferEntry: return true
        default: return false
        }
    }

    private var directionLabels: (String, String) {
        switch line.kind {
        case .carried: return ("Kept", "Short")
        case .olderTopUps: return ("Came in", "Went out")
        default: return ("Money in", "Money out")
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        Text("Amount")
                        Spacer()
                        AmountField(value: $amount, width: 150)
                    }
                    if hasDirection {
                        Picker("Direction", selection: $isOut) {
                            Text(directionLabels.0).tag(false)
                            Text(directionLabels.1).tag(true)
                        }
                        .pickerStyle(.segmented)
                    }
                    if hasDateAndNote {
                        DatePicker("Date", selection: $date, displayedComponents: [.date, .hourAndMinute])
                        TextField("Note (optional)", text: $note)
                    }
                } header: {
                    Text(line.title)
                } footer: {
                    Text(footer)
                }

                if let title = LedgerActions.removeTitle(line.kind) {
                    Section {
                        Button(title == "Not sent" ? "Mark as not sent" : title, role: .destructive) {
                            LedgerActions.remove(line, accountName: accountName, context: context)
                            dismiss()
                        }
                    } footer: {
                        Text("You can undo it from the Undo bar or Recent changes.")
                    }
                }
            }
            .navigationTitle("Adjust")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                }
            }
            .onAppear(perform: load)
        }
        .presentationDetents([.medium, .large])
    }

    private var footer: String {
        switch line.kind {
        case .move:
            return "Both sides update: \(accountName) and where the money came from."
        case .bufferEntry:
            return "The buffer’s balance updates."
        default:
            return "\(accountName)’s balance updates. If that month is closed, the change carries into the months after it, or into the buffer if its leftover went there."
        }
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        amount = abs(line.amount)
        isOut = line.amount < 0
        date = line.date
        switch line.kind {
        case let .move(move):
            amount = move.amount
            note = move.note
            date = move.date
        case let .bufferEntry(entry):
            note = entry.note
        case let .sent(item):
            amount = item.planned
        default:
            break
        }
    }

    private func save() {
        let signed = isOut ? -amount : amount
        var steps: [UndoStep] = []
        switch line.kind {
        case let .carried(item):
            steps = Ledger.setCarried(item, to: signed, context: context)
        case let .sent(item):
            steps = Ledger.setSent(item, to: amount, context: context)
        case let .move(move):
            steps = Ledger.editMove(move, amount: amount, note: note, date: date, context: context)
        case let .olderTopUps(item):
            steps = Ledger.setOlderTopUps(item, to: signed, current: line.amount, context: context)
        case let .bufferEntry(entry):
            steps = Ledger.editBufferEntry(entry, amount: signed, note: note, date: date, context: context)
        case .payment, .info:
            break
        }
        try? context.save()
        if !steps.isEmpty {
            History.record("Adjusted “\(line.title)” in \(accountName) to \(Money.aed(amount))",
                           icon: "slider.horizontal.3", steps: steps, context: context)
        }
        dismiss()
    }
}

/// A pocket's full history, month by month. Tap a line to adjust it, swipe to remove it.
struct PocketHistoryView: View {
    @Environment(\.modelContext) private var context
    let planItemID: UUID
    let name: String
    @Query private var months: [BudgetMonth]
    @Query private var moves: [Move]
    @Query private var expenses: [Expense]
    @Query private var entries: [BufferEntry]
    @State private var editing: Ledger.Line?
    @State private var paying: Expense?

    var body: some View {
        let sections = Ledger.pocketHistory(planItemID: planItemID, context: context)
        List {
            if sections.isEmpty {
                Text("Nothing yet.").foregroundStyle(.secondary)
            }
            ForEach(sections) { section in
                Section {
                    if section.lines.isEmpty {
                        Text("Nothing this month.").foregroundStyle(.secondary)
                    }
                    ForEach(section.lines) { line in
                        LedgerLineButton(line: line, accountName: name, editing: $editing, paying: $paying)
                    }
                } header: {
                    HStack {
                        Text(section.title)
                        Spacer()
                        if let closing = section.closing {
                            Text("Left \(Money.aed(closing))").monospacedDigit()
                        }
                    }
                }
            }
        }
        .navigationTitle("\(name) history")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editing) { line in
            LineEditSheet(line: line, accountName: name)
        }
        .sheet(item: $paying) { expense in
            if let month = expense.item?.month {
                AddExpenseView(month: month, existing: expense)
            }
        }
    }
}

/// A tappable history line with swipe-to-remove. Payments open the payment editor; the rest open Adjust.
struct LedgerLineButton: View {
    @Environment(\.modelContext) private var context
    let line: Ledger.Line
    let accountName: String
    @Binding var editing: Ledger.Line?
    @Binding var paying: Expense?

    var body: some View {
        Button {
            switch line.kind {
            case let .payment(expense): paying = expense
            case .info: break
            default: editing = line
            }
        } label: {
            LedgerRow(line: line)
        }
        .buttonStyle(.plain)
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if let title = LedgerActions.removeTitle(line.kind) {
                Button(title, role: .destructive) {
                    withAnimation(.snappy) {
                        LedgerActions.remove(line, accountName: accountName, context: context)
                    }
                }
            }
        }
    }
}
