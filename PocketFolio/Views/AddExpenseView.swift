import SwiftUI
import SwiftData

/// Add a payment by hand, or sort / edit one that's already logged.
struct AddExpenseView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    let month: BudgetMonth
    var existing: Expense? = nil
    var presetItem: MonthItem? = nil

    @State private var amountText = ""
    @State private var merchant = ""
    @State private var date = Date()
    @State private var note = ""
    @State private var selectedID: UUID?
    @State private var remember = true
    @State private var loaded = false
    @State private var filled: Set<String> = []
    @FocusState private var amountFocused: Bool

    private var amount: Double { Money.parse(amountText) }
    private var trimmedMerchant: String { merchant.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var spendingItems: [MonthItem] { month.sortedItems.filter { $0.kind.isFlexible } }
    private var otherItems: [MonthItem] { month.sortedItems.filter { !$0.kind.isFlexible } }
    private var selectedItem: MonthItem? { month.sortedItems.first { $0.uid == selectedID } }

    private var title: String {
        guard let existing else { return "Add spending" }
        return existing.item == nil ? "Sort payment" : "Edit payment"
    }

    var body: some View {
        NavigationStack {
            Form {
                if existing == nil {
                    Section {
                        FillFromSource(forSubscription: false) { result in fill(from: result) }
                    } header: {
                        Text("Fill it in for me")
                    } footer: {
                        Text(filled.isEmpty
                             ? "Paste a bank message or invoice, pick a photo or screenshot, or scan a receipt. It’s read on this iPhone; nothing is sent."
                             : "Filled in from what you gave. The tinted fields are guesses: check them, then Save.")
                    }
                }

                Section {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("AED")
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(.secondary)
                        TextField("0", text: $amountText)
                            .font(.system(size: 44, weight: .bold, design: .rounded))
                            .keyboardType(.decimalPad)
                            .focused($amountFocused)
                            .accessibilityLabel("Amount in AED")
                    }
                    .filledHighlight(filled.contains("amount"))
                    if let existing, let source = PaymentSource(raw: existing.sourceRaw) {
                        Label(existing.card.isEmpty ? source.label : "\(source.label) · \(existing.card)",
                              systemImage: source.icon)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }

                Section {
                    TextField("Where", text: $merchant)
                        .textInputAutocapitalization(.words)
                        .filledHighlight(filled.contains("where"))
                    DatePicker("Date", selection: $date, displayedComponents: [.date, .hourAndMinute])
                        .filledHighlight(filled.contains("date"))
                    TextField("Note (optional)", text: $note)
                }

                Section("Put it in") {
                    chips(spendingItems)
                }

                if !otherItems.isEmpty {
                    Section("Bills and savings") {
                        chips(otherItems)
                    }
                }

                if let item = selectedItem, !trimmedMerchant.isEmpty {
                    Section {
                        Toggle(isOn: $remember) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Always put \(trimmedMerchant) in \(item.name)")
                                Text("The next \(trimmedMerchant) payment sorts itself.")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }

                if existing != nil {
                    Section {
                        Button("Delete payment", role: .destructive, action: delete)
                    }
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                        .disabled(amount <= 0)
                }
            }
            .onAppear(perform: load)
        }
    }

    /// Puts what was read into the form. The user checks it and saves.
    private func fill(from result: ReadResult) {
        var got: Set<String> = []
        if let amount = result.amount {
            amountText = Money.plain(amount)
            got.insert("amount")
        }
        if let name = result.name {
            merchant = name
            got.insert("where")
            if selectedID == nil, let item = Budget.ruleItem(for: name, in: month, context: context) {
                selectedID = item.uid
            }
        }
        if let paid = result.date {
            date = paid
            got.insert("date")
        }
        // The bank says which account it came from: that's its pocket.
        if selectedID == nil, let account = result.account,
           let item = spendingItems.first(where: { $0.name.localizedCaseInsensitiveCompare(account) == .orderedSame }) {
            selectedID = item.uid
        }
        if !result.note.isEmpty && note.isEmpty { note = result.note }
        amountFocused = false
        withAnimation(.snappy) { filled = got }
    }

    private func chips(_ items: [MonthItem]) -> some View {
        FlowLayout(spacing: 8) {
            ForEach(items) { item in
                Chip(title: item.name, selected: item.uid == selectedID) {
                    selectedID = item.uid
                }
            }
        }
        .padding(.vertical, 4)
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        if let e = existing {
            amountText = e.amount > 0 ? Money.plain(e.amount) : ""
            merchant = e.merchant
            date = e.date
            note = e.note
            selectedID = e.item?.uid ?? Budget.ruleItem(for: e.merchant, in: month, context: context)?.uid
        } else {
            if let preset = presetItem { selectedID = preset.uid }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { amountFocused = true }
        }
    }

    private func save() {
        let value = amount
        guard value > 0 else { return }
        var steps: [UndoStep] = []
        let expense: Expense
        if let existing {
            expense = existing
            steps.append(.restoreExpense(ExpenseSnapshot(existing)))
            // A pocket in a closed month passes the change on to later months or the buffer.
            if let oldItem = existing.item {
                steps += Ledger.propagate(oldItem, delta: existing.amount, context: context)
            }
        } else {
            expense = Expense(amount: value, merchant: trimmedMerchant, date: date)
            context.insert(expense)
            steps.append(.deleteExpense(expense.uid))
        }
        if let item = selectedItem, item.kind.isOneOff, !item.isDone {
            steps.append(.setItemDone(item.uid, false, nil))
        }
        let label = trimmedMerchant.isEmpty ? "" : " at \(trimmedMerchant)"
        let title = existing == nil
            ? "Added \(Money.aed(value))\(label)"
            : (existing?.item == nil && selectedItem != nil ? "Sorted \(Money.aed(value))\(label)" : "Changed a payment\(label)")
        expense.amount = value
        expense.merchant = trimmedMerchant
        expense.note = note
        expense.date = date
        expense.item = selectedItem
        if let item = selectedItem, item.kind.isOneOff { Bills.markPaid(item, on: date) }
        if remember, let item = selectedItem, !trimmedMerchant.isEmpty {
            Budget.remember(merchant: trimmedMerchant, item: item, context: context)
        }
        if let newItem = expense.item {
            steps += Ledger.propagate(newItem, delta: -expense.amount, context: context)
        }
        try? context.save()
        History.record(title, icon: "creditcard", steps: steps, context: context)
        dismiss()
    }

    private func delete() {
        if let existing {
            History.deletedPayment(existing, context: context)
            context.delete(existing)
            try? context.save()
        }
        dismiss()
    }
}

/// One item: its plan for this month and the payments logged against it.
struct ItemDetailView: View {
    @Environment(\.modelContext) private var context
    @Bindable var item: MonthItem
    @State private var draft: ExpenseDraft?

    var body: some View {
        List {
            Section {
                HStack {
                    Text("Planned this month")
                    Spacer()
                    AmountField(value: $item.planned)
                }
                LabeledContent("Spent", value: Money.aed(item.spent))
                LabeledContent("Left", value: Money.aed(item.left))
                if item.kind.isOneOff {
                    Toggle(item.kind == .savings ? "Moved" : "Paid", isOn: Binding(
                        get: { item.isDone },
                        set: { isOn in
                            if isOn { Bills.markPaid(item) } else { Bills.undo(item, context: context) }
                        }))
                }
            } footer: {
                Text("Changing the plan here only affects this month. Change it in the Plan tab for the months after.")
            }

            if Subscriptions.isSubscriptionsName(item.name) {
                Section {
                    NavigationLink {
                        SubscriptionsScreen()
                    } label: {
                        Label("Subscriptions", systemImage: "repeat")
                    }
                }
            }

            Section("Payments") {
                let payments = item.sortedExpenses
                if payments.isEmpty {
                    Text("Nothing logged yet.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(payments) { expense in
                        Button {
                            draft = ExpenseDraft(existing: expense)
                        } label: {
                            PaymentRow(expense: expense)
                        }
                        .buttonStyle(.plain)
                    }
                    .onDelete { offsets in
                        for index in offsets {
                            History.deletedPayment(payments[index], context: context)
                            context.delete(payments[index])
                        }
                        try? context.save()
                    }
                }
            }
        }
        .navigationTitle(item.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    draft = ExpenseDraft(presetItem: item)
                } label: {
                    Label("Add payment", systemImage: "plus")
                }
            }
        }
        .sheet(item: $draft) { d in
            if let month = item.month {
                AddExpenseView(month: month, existing: d.existing, presetItem: d.presetItem)
            }
        }
    }
}

struct PaymentRow: View {
    let expense: Expense

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(expense.merchant.isEmpty ? "Payment" : expense.merchant)
                    .font(.body.weight(.medium))
                Text(expense.date.formatted(date: .abbreviated, time: .shortened)
                     + (expense.note.isEmpty ? "" : " · \(expense.note)"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            if let source = PaymentSource(raw: expense.sourceRaw) {
                Image(systemName: source.icon)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel(source.label)
            }
            Text(Money.aed(expense.amount)).monospacedDigit()
        }
        .contentShape(Rectangle())
    }
}

/// Where an automatically logged payment came from.
struct PaymentSource {
    let label: String
    let icon: String

    init?(raw: String) {
        switch raw {
        case "applePay": label = "From Apple Pay"; icon = "creditcard"
        case "bankAlert": label = "From a bank alert"; icon = "bell.badge"
        case "statement": label = "From your statement"; icon = "doc.text"
        case "billPay": label = "Marked paid in the app"; icon = "checkmark.circle"
        case "untracked", "balanceCheck": label = "From a balance check"; icon = "building.columns"
        case "pocketUpdate": label = "From updating the balance"; icon = "arrow.triangle.2.circlepath"
        default: return nil
        }
    }
}
