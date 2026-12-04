import SwiftUI
import SwiftData

/// One pocket: what's in it, its pace, its card and how it refills.
struct PocketDetailView: View {
    @Environment(\.modelContext) private var context
    @Bindable var item: MonthItem
    @Query(sort: \PlanItem.order) private var plan: [PlanItem]
    @Query private var moves: [Move]
    @Query private var bufferEntries: [BufferEntry]
    @State private var draft: ExpenseDraft?
    @State private var updating = false
    @State private var toppingUp = false
    @State private var editing: Ledger.Line?
    @State private var paying: Expense?

    private var planItem: PlanItem? { plan.first { $0.uid == item.planItemID } }

    var body: some View {
        let style = PocketStyle.of(item.name)
        List {
            if let month = item.month {
                Section {
                    summary(month, style: style)
                }
            }

            Section {
                HStack(spacing: 10) {
                    Button {
                        updating = true
                    } label: {
                        Text("Update balance")
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: 48)
                    }
                    .buttonStyle(.borderedProminent)
                    Button {
                        draft = ExpenseDraft(presetItem: item)
                    } label: {
                        Text("Add a payment")
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: 48)
                    }
                    .buttonStyle(.bordered)
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
                Button {
                    toppingUp = true
                } label: {
                    Label("Top it up", systemImage: "arrow.up.circle")
                }
            } footer: {
                Text("No need to log every payment. Every couple of days, tap Update balance and type what the account shows.")
            }

            if let planItem {
                PocketSettingsSections(plan: planItem)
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

            if let planItemID = item.planItemID {
                let lines = Ledger.pocketHistory(planItemID: planItemID, context: context)
                    .first { $0.id == item.month?.uid }?.lines ?? []
                Section {
                    if lines.isEmpty {
                        Text("Nothing yet this month.").foregroundStyle(.secondary)
                    }
                    ForEach(lines.prefix(10)) { line in
                        LedgerLineButton(line: line, accountName: item.name, editing: $editing, paying: $paying)
                    }
                    NavigationLink {
                        PocketHistoryView(planItemID: planItemID, name: item.name)
                    } label: {
                        Label("All months", systemImage: "clock.arrow.circlepath")
                    }
                } header: {
                    Text("History")
                } footer: {
                    Text("Tap a line to adjust it, or swipe it to remove it. The balance updates, and you can always undo.")
                }
            }
        }
        .navigationTitle(item.name)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $draft) { d in
            if let month = item.month {
                AddExpenseView(month: month, existing: d.existing, presetItem: d.presetItem)
            }
        }
        .sheet(isPresented: $updating) {
            UpdateBalanceSheet(item: item)
        }
        .sheet(isPresented: $toppingUp) {
            TopUpSheet(item: item)
        }
        .sheet(item: $editing) { line in
            LineEditSheet(line: line, accountName: item.name)
        }
        .sheet(item: $paying) { expense in
            if let month = expense.item?.month {
                AddExpenseView(month: month, existing: expense)
            }
        }
    }

    private func summary(_ month: BudgetMonth, style: PocketStyle) -> some View {
        let pace = Pockets.pace(of: item, in: month)
        let days = Pockets.daysLeft(in: month)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Left in the pocket").font(.subheadline).foregroundStyle(.secondary)
                    Text(Money.aed(item.pocketLeft))
                        .font(.system(size: 40, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .minimumScaleFactor(0.6)
                        .lineLimit(1)
                        .foregroundStyle(item.pocketLeft < -0.004 ? Color.pfBad : Color.primary)
                }
                Spacer()
                PaceChip(pace: pace)
            }
            PocketBar(share: Pockets.share(of: item),
                      mark: pace == .notSent ? nil : Pockets.expectedShare(in: month),
                      color: style.bar, height: 16)
            Text(pace == .notSent
                 ? "\(Money.aed(item.planned)) goes in on payday"
                 : "\(days == 1 ? "Last day" : "\(days) days left") · about \(Money.aed(Pockets.perDay(item, in: month))) a day")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Divider()
            line("Kept from last month", Money.aed(item.carriedIn))
            line(sentLabel, item.isDone ? "+ \(Money.aed(item.planned))" : "not yet")
            if abs(item.extraIn) > 0.004 {
                line(item.extraIn > 0 ? "Topped up" : "Given to another pocket",
                     (item.extraIn > 0 ? "+ " : "− ") + Money.aed(abs(item.extraIn)))
            }
            line("Spent so far", "− \(Money.aed(item.logged))")
            Divider()
            HStack {
                Text("Left").font(.headline)
                Spacer()
                Text(Money.aed(item.pocketLeft)).font(.headline).monospacedDigit()
            }
        }
        .padding(.vertical, 6)
    }

    private var sentLabel: String {
        guard item.isDone else { return "Payday transfer" }
        guard let date = item.paidAt else { return "Sent" }
        return "Sent \(date.formatted(.dateTime.day().month(.abbreviated)))"
    }

    private func line(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).foregroundStyle(.secondary)
            Spacer()
            Text(value).monospacedDigit()
        }
        .font(.subheadline)
    }
}

/// A pocket's card, how it refills and what happens at month end. Saved on the plan, so it carries on.
struct PocketSettingsSections: View {
    @Bindable var plan: PlanItem
    @AppStorage(Prefs.todayPocketKey) private var todayPocketID = ""

    var body: some View {
        Section {
            HStack {
                Text("Card")
                Spacer()
                TextField("Last 4 digits", text: $plan.cardMatch)
                    .keyboardType(.numbersAndPunctuation)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 150)
            }
        } header: {
            Text("Its card")
        } footer: {
            Text("Payments from this card go straight into \(plan.name), from bank alerts or Apple Pay. Only the last 4 digits are kept.")
        }

        Section {
            Picker("Each payday", selection: $plan.refillsToLimit) {
                Text("Send the full amount").tag(false)
                Text("Top up to the limit").tag(true)
            }
            Picker("At month end", selection: $plan.leftoverToBuffer) {
                Text("Leftovers stay here").tag(false)
                Text("Leftovers go to the buffer").tag(true)
            }
            Toggle("Show its daily amount on Month", isOn: Binding(
                get: { todayPocketID == plan.uid.uuidString },
                set: { isOn in todayPocketID = isOn ? plan.uid.uuidString : "" }))
        } header: {
            Text("How it refills")
        } footer: {
            Text(plan.refillsToLimit
                 ? "Payday sends only what tops it back up to \(Money.aed(plan.amount))."
                 : "Payday always sends \(Money.aed(plan.amount)). Anything kept builds up in the pocket.")
        }
    }
}

/// "What does the account show now?" Works out what was spent without logging every payment.
struct UpdateBalanceSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    let item: MonthItem
    @State private var actual: Double = 0
    @State private var loaded = false

    var body: some View {
        let expected = item.pocketLeft
        let difference = expected - actual
        NavigationStack {
            Form {
                Section {
                    HStack {
                        Text("AED").font(.title3.weight(.semibold)).foregroundStyle(.secondary)
                        Spacer()
                        AmountField(value: $actual, width: 180)
                            .font(.title2.weight(.bold))
                    }
                } header: {
                    Text("The \(item.name) account shows now")
                } footer: {
                    Text("No need to log every payment. Just type the balance.")
                }

                Section {
                    LabeledContent("Pocket Folio expected", value: Money.aed(expected))
                    LabeledContent(difference >= 0 ? "Spent, not logged" : "More than expected",
                                   value: Money.aed(abs(difference)))
                        .font(.body.weight(.semibold))
                } footer: {
                    Text(difference >= 0
                         ? "It goes in as one \(item.name) spend dated today, so the bar and the pace stay right."
                         : "It goes in as a correction, so the pocket matches your bank.")
                }
            }
            .navigationTitle("Update \(item.name)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .safeAreaInset(edge: .bottom) {
                BigButton(title: "Save · \(Money.aed(actual)) left") { save(difference) }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
            }
            .onAppear {
                guard !loaded else { return }
                loaded = true
                actual = max(expected, 0)
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func save(_ difference: Double) {
        if abs(difference) >= 0.01 {
            let expense = Expense(amount: difference,
                                  merchant: difference >= 0 ? "Spending (balance update)" : "Correction (balance update)",
                                  note: "", date: Date(), source: "pocketUpdate")
            context.insert(expense)
            expense.item = item
            try? context.save()
            History.record("Updated \(item.name) to \(Money.aed(actual))", icon: "arrow.triangle.2.circlepath",
                           steps: [.deleteExpense(expense.uid)], context: context)
        }
        dismiss()
    }
}

/// A pocket running low: top it up from the buffer, another pocket or the current account.
struct TopUpSheet: View {
    enum Source: String, Hashable {
        case buffer, pocket, current
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    let item: MonthItem
    @State private var source: Source = .buffer
    @State private var fromPocket: UUID?
    @State private var amount: Double = 0

    var body: some View {
        let others = (item.month.map { Pockets.items(in: $0) } ?? []).filter { $0.uid != item.uid && $0.pocketLeft > 0.5 }
        let buffer = BufferLedger.balance(context)
        NavigationStack {
            Form {
                Section {
                    Text("\(Money.aed(max(item.pocketLeft, 0))) left in \(item.name)"
                         + (item.month.map { " with \(Pockets.daysLeft(in: $0)) days to go." } ?? "."))
                }
                Section("Top it up from") {
                    Picker("From", selection: $source) {
                        Text("Buffer · has \(Money.aed(buffer))").tag(Source.buffer)
                        if !others.isEmpty {
                            Text("Another pocket").tag(Source.pocket)
                        }
                        Text("Current account (extra this month)").tag(Source.current)
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                    if source == .pocket {
                        Picker("Pocket", selection: $fromPocket) {
                            ForEach(others) { other in
                                Text("\(other.name) · \(Money.aed(other.pocketLeft)) left").tag(Optional(other.uid))
                            }
                        }
                    }
                }
                Section {
                    HStack {
                        Text("Amount")
                        Spacer()
                        AmountField(value: $amount, width: 150)
                    }
                } footer: {
                    Text(footer + " Then move the money in your bank app. Or leave it, and \(item.name) just stops at zero this month.")
                }
            }
            .navigationTitle("Top up \(item.name)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .safeAreaInset(edge: .bottom) {
                BigButton(title: "Top up · \(Money.aed(amount))") { save(others) }
                    .disabled(amount <= 0)
                    .opacity(amount <= 0 ? 0.5 : 1)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
            }
            .onAppear {
                if fromPocket == nil { fromPocket = others.first?.uid }
            }
        }
    }

    private var footer: String {
        switch source {
        case .buffer: return "It comes out of the buffer. A back-on-track plan can win it back."
        case .pocket: return "Moved between pockets. Nothing to win back."
        case .current: return "It counts as extra this month. A back-on-track plan can win it back."
        }
    }

    private func save(_ others: [MonthItem]) {
        guard amount > 0 else { return }
        var steps: [UndoStep] = [.addToItem(item.uid, "extraIn", -amount)]
        var from = "the buffer"
        let move = Move(amount: amount, source: source.rawValue)
        move.toItemUID = item.uid
        switch source {
        case .buffer:
            item.extraIn += amount
            let entry = BufferEntry(amount: -amount, note: "Topped up \(item.name)", kind: "cover")
            let slip = Slip(amount: amount, source: "buffer", note: "Topped up \(item.name)")
            entry.slipUID = slip.uid
            context.insert(entry)
            context.insert(slip)
            move.bufferEntryUID = entry.uid
            move.slipUID = slip.uid
            steps += [.deleteBufferEntry(entry.uid), .deleteSlip(slip.uid)]
        case .pocket:
            guard let other = others.first(where: { $0.uid == fromPocket }) ?? others.first else { return }
            other.extraIn -= amount
            item.extraIn += amount
            move.fromItemUID = other.uid
            steps.append(.addToItem(other.uid, "extraIn", amount))
            from = other.name
        case .current:
            item.extraIn += amount
            item.extraFromCurrent += amount
            let slip = Slip(amount: amount, source: "current", note: "Extra for \(item.name)")
            context.insert(slip)
            move.slipUID = slip.uid
            steps += [.addToItem(item.uid, "extraFromCurrent", -amount), .deleteSlip(slip.uid)]
            from = "the current account"
        }
        context.insert(move)
        steps.append(.deleteMove(move.uid))
        try? context.save()
        History.record("Topped up \(item.name) with \(Money.aed(amount)) from \(from)", icon: "arrow.up.circle",
                       steps: steps, context: context)
        dismiss()
    }
}

/// The buffer account: its balance, what's set aside, and everything in and out.
struct BufferView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \BufferEntry.date, order: .reverse) private var entries: [BufferEntry]
    @Query private var months: [BudgetMonth]
    @Query private var wishes: [WishItem]
    @Query private var moves: [Move]
    @State private var setting = false
    @State private var takingOut = false
    @State private var editing: Ledger.Line?
    @State private var paying: Expense?

    var body: some View {
        let balance = BufferLedger.balance(context)
        let setAside = BufferLedger.setAside(context)
        let covered = BufferLedger.monthsCovered(context)
        let lines = Ledger.bufferHistory(context)
        List {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text("In the buffer").font(.subheadline).foregroundStyle(.secondary)
                    Text(Money.aed(balance))
                        .font(.system(size: 40, weight: .bold, design: .rounded))
                        .monospacedDigit()
                    Text("Covers \(BufferLedger.monthsText(covered)) of bills")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    if setAside > 0.5 {
                        Text("\(Money.aed(setAside)) of it is set aside for things to buy")
                            .font(.subheadline)
                            .foregroundStyle(PocketStyle.purple.ink)
                    }
                }
                .padding(.vertical, 6)
            }
            Section {
                Button {
                    setting = true
                } label: {
                    Label(entries.isEmpty ? "Set the starting balance" : "Match it to the bank", systemImage: "equal.circle")
                }
                Button {
                    takingOut = true
                } label: {
                    Label("I took money out", systemImage: "arrow.down.circle")
                }
            } footer: {
                Text("Month-end leftovers, back-on-track refills and money set aside for things to buy all land here.")
            }
            Section {
                if lines.isEmpty {
                    Text("Nothing yet.").foregroundStyle(.secondary)
                }
                ForEach(lines) { line in
                    LedgerLineButton(line: line, accountName: "the buffer", editing: $editing, paying: $paying)
                }
            } header: {
                Text("History")
            } footer: {
                Text("Tap a line to adjust it, or swipe it to remove it. The balance updates, and you can always undo.")
            }
        }
        .navigationTitle("Buffer")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $setting) {
            BufferSetSheet(current: balance, isFirst: entries.isEmpty)
        }
        .sheet(isPresented: $takingOut) {
            SlipSheet(presetSource: "buffer")
        }
        .sheet(item: $editing) { line in
            LineEditSheet(line: line, accountName: "the buffer")
        }
        .sheet(item: $paying) { expense in
            if let month = expense.item?.month {
                AddExpenseView(month: month, existing: expense)
            }
        }
    }
}

struct BufferSetSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    let current: Double
    let isFirst: Bool
    @State private var value: Double = 0

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        Text("AED").foregroundStyle(.secondary)
                        Spacer()
                        AmountField(value: $value, width: 180)
                    }
                } header: {
                    Text("The buffer account shows now")
                } footer: {
                    Text(isFirst ? "From here on, the app keeps it up to date."
                         : "Pocket Folio has \(Money.aed(current)). The difference is noted, not counted as spending.")
                }
            }
            .navigationTitle("Buffer balance")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        let difference = value - current
                        if abs(difference) >= 0.01 {
                            let entry = BufferEntry(amount: difference,
                                                    note: isFirst ? "Starting balance" : "Matched to the bank",
                                                    kind: isFirst ? "start" : "adjust")
                            context.insert(entry)
                            try? context.save()
                            History.record("Set the buffer to \(Money.aed(value))", icon: "equal.circle",
                                           steps: [.deleteBufferEntry(entry.uid)], context: context)
                        }
                        dismiss()
                    }
                }
            }
            .onAppear { value = max(current, 0) }
        }
        .presentationDetents([.medium])
    }
}
