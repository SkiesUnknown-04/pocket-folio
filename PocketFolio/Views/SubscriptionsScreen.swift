import SwiftUI
import SwiftData

struct SubscriptionDraft: Identifiable {
    let id = UUID()
    var existing: SubscriptionItem? = nil
}

/// The Subscriptions tab: what's due, what's coming, and whether each one is still worth paying.
/// Separate from sending money to Cyber: this is about each renewal being paid on time or cancelled.
struct SubscriptionsScreen: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \SubscriptionItem.nextRenewal) private var subscriptions: [SubscriptionItem]
    @Query(sort: \BudgetMonth.startDate, order: .reverse) private var months: [BudgetMonth]
    @Query private var expenses: [Expense]
    @AppStorage(Prefs.remindRenewalsKey) private var remind = false
    @State private var draft: SubscriptionDraft?
    @State private var topUp: MonthItem?

    private var active: [SubscriptionItem] { subscriptions.filter(\.isActive) }
    private var cancelled: [SubscriptionItem] { subscriptions.filter { !$0.isActive } }
    private var failed: [SubscriptionItem] { active.filter { $0.failedAt != nil } }
    private var due: [SubscriptionItem] { active.filter { $0.failedAt == nil && Subscriptions.isDue($0) } }
    private var deciding: [SubscriptionItem] { active.filter { Subscriptions.needsDecision($0) } }
    private var comingUp: [SubscriptionItem] {
        active.filter { $0.failedAt == nil && !Subscriptions.isDue($0) && !Subscriptions.needsDecision($0) }
    }

    private var month: BudgetMonth? {
        let now = Date()
        return months.first { $0.startDate <= now && now < $0.endDate } ?? months.first
    }

    var body: some View {
        List {
            Section {
                SubscriptionsSummary(active: active, month: month, expenseCount: expenses.count) { item in topUp = item }
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            }

            if active.isEmpty && cancelled.isEmpty {
                Section {
                    Text("Add your subscriptions to see what’s due, pay each one on time, and cancel the ones that aren’t worth it. Tap + and paste a bank message or pick a screenshot.")
                        .foregroundStyle(.secondary)
                }
            }

            if !failed.isEmpty || !due.isEmpty {
                Section {
                    ForEach(failed + due) { sub in row(sub, mode: .due) }
                } header: {
                    Text("Needs you")
                } footer: {
                    Text("Paid takes the money from its pocket. If the pocket goes below zero, that’s the amount to pay back.")
                }
            }

            if !deciding.isEmpty {
                Section {
                    ForEach(deciding) { sub in row(sub, mode: .decide) }
                } header: {
                    Text("Renewing soon: keep or cancel?")
                } footer: {
                    Text("Cancelling here stops tracking it. Cancel it with the service too, before the renewal date.")
                }
            }

            if !comingUp.isEmpty {
                Section("Coming up") {
                    ForEach(comingUp) { sub in row(sub, mode: .plain) }
                }
            }

            if !cancelled.isEmpty {
                Section("Cancelled") {
                    ForEach(cancelled) { sub in row(sub, mode: .plain) }
                        .onDelete { offsets in
                            for index in offsets { context.delete(cancelled[index]) }
                            save()
                        }
                }
            }

            Section {
                Toggle("Remind me before a renewal", isOn: $remind)
            } footer: {
                Text("Two notifications at 10:00: “keep or cancel?” three days before, and a nudge the day before.")
            }
        }
        .navigationTitle("Subscriptions")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { draft = SubscriptionDraft() } label: { Label("Add subscription", systemImage: "plus") }
            }
        }
        .sheet(item: $draft, onDismiss: save) { d in
            SubscriptionEditor(existing: d.existing)
        }
        .sheet(item: $topUp) { item in
            TopUpSheet(item: item)
        }
        .onAppear(perform: save)
        .onChange(of: remind) { _, isOn in
            if isOn {
                RenewalReminders.requestPermission { granted in
                    if !granted { remind = false }
                    RenewalReminders.reschedule(subscriptions, enabled: granted)
                }
            } else {
                RenewalReminders.reschedule(subscriptions, enabled: false)
            }
        }
    }

    private func row(_ sub: SubscriptionItem, mode: SubscriptionRow.Mode) -> some View {
        SubscriptionRow(sub: sub, mode: mode,
                        edit: { draft = SubscriptionDraft(existing: sub) },
                        paid: { paid(sub) },
                        skip: { act("Skipped \(sub.name) this time", "forward", Subscriptions.skip(sub)) },
                        keep: { act("Keeping \(sub.name)", "hand.thumbsup", Subscriptions.keep(sub)) },
                        cancel: { act("Cancelled \(sub.name)", "xmark.circle", Subscriptions.setActive(sub, false)) },
                        resume: { act("Resumed \(sub.name)", "arrow.clockwise", Subscriptions.setActive(sub, true)) },
                        failed: { act("\(sub.name): payment failed", "exclamationmark.triangle", Subscriptions.setFailed(sub, true)) })
    }

    private func paid(_ sub: SubscriptionItem) {
        let steps = withAnimation(.snappy) { Subscriptions.markPaid(sub, context: context) }
        History.record("Paid \(sub.name)", icon: "checkmark.circle", steps: steps, context: context)
        save()
    }

    private func act(_ title: String, _ icon: String, _ steps: [UndoStep]) {
        History.record(title, icon: icon, steps: steps, context: context)
        save()
    }

    private func save() {
        try? context.save()
        RenewalReminders.reschedule(subscriptions, enabled: remind)
    }
}

/// The top of the Subscriptions tab: what the pocket has, what's still due, and what's left after.
struct SubscriptionsSummary: View {
    let active: [SubscriptionItem]
    let month: BudgetMonth?
    /// Only here so the numbers refresh when a payment is added.
    let expenseCount: Int
    let cover: (MonthItem) -> Void

    var body: some View {
        let monthly = active.reduce(0) { $0 + $1.monthlyCost }
        let cyber = month.flatMap { Subscriptions.cyberItem(in: $0) }
        VStack(alignment: .leading, spacing: 14) {
            if let cyber, let month {
                let fromCyber = active.filter { Subscriptions.monthItem(for: $0, in: month)?.uid == cyber.uid }
                let dueList = fromCyber.filter { $0.nextRenewal < month.endDate }
                let dueTotal = dueList.reduce(0) { $0 + $1.price }
                let incoming = cyber.isDone ? 0 : cyber.planned
                let after = cyber.pocketLeft + incoming - dueTotal
                let reserve = fromCyber.filter { $0.nextRenewal >= month.endDate }.reduce(0) { $0 + Subscriptions.reserve($1) }
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(cyber.name) after this month’s renewals")
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.75))
                    Text(Money.aed(after))
                        .font(.system(size: 40, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .minimumScaleFactor(0.5)
                        .lineLimit(1)
                        .foregroundStyle(after < -0.004 ? Color(UIColor(hex: 0xF5A397)) : Color.white)
                }
                VStack(spacing: 6) {
                    line("\(cyber.name) has now", Money.aed(cyber.pocketLeft), warn: cyber.pocketLeft < -0.004)
                    if incoming > 0.004 { line("Still to send on payday", "+ \(Money.aed(incoming))") }
                    line(dueList.count == 1 ? "1 renewal still due" : "\(dueList.count) renewals still due", "− \(Money.aed(dueTotal))")
                    if reserve > 0.5 {
                        line("Kept for yearly renewals", "− \(Money.aed(reserve))")
                        line("Free after that", Money.aed(after - reserve), warn: after - reserve < -0.004)
                    }
                }
                if cyber.pocketLeft < -0.004 {
                    notice("\(cyber.name) is \(Money.aed(-cyber.pocketLeft)) below zero. That’s what needs paying back.",
                           button: "Cover it") { cover(cyber) }
                } else if after < -0.004 {
                    notice("Short by \(Money.aed(-after)) for what’s still due. Top it up, or cancel something before it renews.",
                           button: "Top up") { cover(cyber) }
                }
                Rectangle().fill(Color.white.opacity(0.15)).frame(height: 1)
            }
            HStack(alignment: .top, spacing: 12) {
                stat("A month", Money.aed(monthly))
                stat("A year", Money.aed(monthly * 12))
                stat("Active", "\(active.count)")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(.white)
        .akFrame(FrameToken.container, Color.pfHero, force: true)
    }

    private func line(_ label: String, _ value: String, warn: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label).foregroundStyle(.white.opacity(0.75))
            Spacer(minLength: 8)
            Text(value)
                .foregroundStyle(warn ? Color(UIColor(hex: 0xF5A397)) : Color.white)
                .monospacedDigit()
        }
        .font(.subheadline)
    }

    private func stat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption).foregroundStyle(.white.opacity(0.75))
            Text(value)
                .font(.headline)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func notice(_ text: String, button: String, action: @escaping () -> Void) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Text(text)
                .font(.footnote)
                .foregroundStyle(Color(UIColor(hex: 0xF5A397)))
            Spacer(minLength: 4)
            Button(button, action: action)
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
                .tint(.pfHeroMint)
                .foregroundStyle(Color.pfHero)
        }
    }
}

struct SubscriptionRow: View {
    enum Mode { case due, decide, plain }

    let sub: SubscriptionItem
    var mode: Mode = .plain
    let edit: () -> Void
    let paid: () -> Void
    let skip: () -> Void
    let keep: () -> Void
    let cancel: () -> Void
    let resume: () -> Void
    let failed: () -> Void

    private var status: (text: String, color: Color) {
        let day = sub.nextRenewal.formatted(.dateTime.day().month(.abbreviated))
        if !sub.isActive { return ("Cancelled", .secondary) }
        if sub.failedAt != nil { return ("Payment failed · try again", .pfBad) }
        let days = Subscriptions.daysUntil(sub)
        if days < 0 { return ("Was due \(day)", .pfBad) }
        if days == 0 { return ("Due today", .pfWarn) }
        if days == 1 { return ("Renews tomorrow", .pfWarn) }
        if days <= 14 { return ("Renews in \(days) days · \(day)", .secondary) }
        return ("Renews \(day)", .secondary)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button(action: edit) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(sub.name.isEmpty ? "Subscription" : sub.name).font(.body.weight(.medium))
                        Text(status.text).font(.footnote).foregroundStyle(status.color)
                        if let paidAt = sub.lastPaidAt, mode == .plain, sub.isActive {
                            Text("Last paid \(paidAt.formatted(.dateTime.day().month(.abbreviated)))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 8)
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(Money.aed(sub.price)).monospacedDigit()
                        Text("a \(sub.cycle.shortLabel)").font(.footnote).foregroundStyle(.secondary)
                        if sub.cycle != .yearly {
                            Text("\(Money.aed(sub.yearlyCost.rounded())) a year")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if mode == .due {
                HStack(spacing: 8) {
                    Button("Paid", action: paid)
                        .buttonStyle(.borderedProminent)
                        .tint(.pfAccent)
                    Button("Skip", action: skip)
                        .buttonStyle(.bordered)
                    Spacer(minLength: 0)
                    Menu {
                        if sub.failedAt == nil {
                            Button(action: failed) { Label("Payment failed", systemImage: "exclamationmark.triangle") }
                        }
                        Button(role: .destructive, action: cancel) { Label("Cancel it", systemImage: "xmark.circle") }
                        Button(action: edit) { Label("Edit", systemImage: "pencil") }
                    } label: {
                        Image(systemName: "ellipsis")
                            .frame(width: 36, height: 30)
                    }
                    .buttonStyle(.bordered)
                    .accessibilityLabel("More for \(sub.name)")
                }
                .buttonBorderShape(.capsule)
                .font(.subheadline.weight(.semibold))
            } else if mode == .decide {
                HStack(spacing: 8) {
                    Button("Keep", action: keep)
                        .buttonStyle(.borderedProminent)
                        .tint(.pfAccent)
                    Button("Cancel it", role: .destructive, action: cancel)
                        .buttonStyle(.bordered)
                    Spacer(minLength: 0)
                }
                .buttonBorderShape(.capsule)
                .font(.subheadline.weight(.semibold))
            }
        }
        .padding(.vertical, 2)
        .swipeActions(edge: .trailing) {
            if sub.isActive {
                Button("Cancel it", role: .destructive, action: cancel)
                Button("Paid", action: paid).tint(.pfAccent)
            } else {
                Button("Resume", action: resume).tint(.pfAccent)
            }
        }
        .contextMenu {
            if sub.isActive {
                Button(action: paid) { Label("Mark as paid", systemImage: "checkmark.circle") }
                Button(action: skip) { Label("Skip this time", systemImage: "forward") }
                if sub.failedAt == nil {
                    Button(action: failed) { Label("Payment failed", systemImage: "exclamationmark.triangle") }
                }
                Button(role: .destructive, action: cancel) { Label("Cancel it", systemImage: "xmark.circle") }
            } else {
                Button(action: resume) { Label("Resume", systemImage: "arrow.clockwise") }
            }
            Button(action: edit) { Label("Edit", systemImage: "pencil") }
        }
    }
}

struct SubscriptionEditor: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    var existing: SubscriptionItem?

    @State private var name = ""
    @State private var price: Double = 0
    @State private var cycle: BillingCycle = .monthly
    @State private var nextRenewal = Date()
    @State private var isActive = true
    @State private var note = ""
    @State private var loaded = false
    @State private var filled: Set<String> = []
    @State private var payFromID: UUID?
    @State private var saveUp = false
    @State private var failed = false
    @Query(sort: \PlanItem.order) private var plan: [PlanItem]

    var body: some View {
        NavigationStack {
            Form {
                if existing == nil {
                    Section {
                        FillFromSource(forSubscription: true) { result in fill(from: result) }
                    } header: {
                        Text("Fill it in for me")
                    } footer: {
                        Text(filled.isEmpty
                             ? "Paste the bank message or the invoice email, or pick a screenshot of the subscription page. It’s read on this iPhone; nothing is sent."
                             : "Filled in from what you gave. The tinted fields are guesses: check them, then Save.")
                    }
                }
                Section {
                    TextField("Name (Netflix, iCloud+…)", text: $name)
                        .textInputAutocapitalization(.words)
                        .filledHighlight(filled.contains("name"))
                    HStack {
                        Text("Price (AED)")
                        Spacer()
                        AmountField(value: $price)
                    }
                    .filledHighlight(filled.contains("price"))
                    Picker("Billed", selection: $cycle) {
                        ForEach(BillingCycle.allCases) { c in Text(c.label).tag(c) }
                    }
                    .filledHighlight(filled.contains("cycle"))
                    DatePicker("Next renewal", selection: $nextRenewal, displayedComponents: .date)
                        .filledHighlight(filled.contains("renewal"))
                }
                Section {
                    Picker("Paid from", selection: $payFromID) {
                        Text("Cyber").tag(UUID?.none)
                        ForEach(plan.filter { $0.kind.isFlexible && !Subscriptions.isSubscriptionsName($0.name) }) { item in
                            Text(item.name).tag(UUID?.some(item.uid))
                        }
                    }
                    .filledHighlight(filled.contains("from"))
                    if cycle == .yearly || cycle == .quarterly {
                        Toggle("Save up for it monthly", isOn: $saveUp)
                    }
                    Toggle("Last payment failed", isOn: $failed)
                        .filledHighlight(filled.contains("failed"))
                } footer: {
                    Text(cycle == .yearly || cycle == .quarterly
                         ? "Save up counts a month’s share as kept in the pocket each month, so the big renewal doesn’t empty it."
                         : "Marking it paid takes the money from this pocket.")
                }
                Section {
                    Toggle("Active", isOn: $isActive)
                    TextField("Note (optional)", text: $note)
                } footer: {
                    Text("Switch Active off when you cancel it. It stays in the list so you remember.")
                }
                if let existing {
                    Section {
                        Button("Delete subscription", role: .destructive) {
                            context.delete(existing)
                            try? context.save()
                            dismiss()
                        }
                    }
                }
            }
            .navigationTitle(existing == nil ? "New subscription" : "Subscription")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .onAppear(perform: load)
        }
    }

    /// Puts what was read into the form. The user checks it and saves.
    private func fill(from result: ReadResult) {
        var got: Set<String> = []
        if let value = result.name { name = value; got.insert("name") }
        if let value = result.amount { price = value; got.insert("price") }
        if let value = result.cycle { cycle = value; got.insert("cycle") }
        if let value = result.nextRenewal { nextRenewal = value; got.insert("renewal") }
        if !result.note.isEmpty && note.isEmpty { note = result.note }
        if result.failed { failed = true; got.insert("failed") }
        if let account = result.account, !Subscriptions.isSubscriptionsName(account),
           let item = plan.first(where: { $0.kind.isFlexible && $0.name.localizedCaseInsensitiveCompare(account) == .orderedSame }) {
            payFromID = item.uid
            got.insert("from")
        }
        withAnimation(.snappy) { filled = got }
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        guard let s = existing else { return }
        name = s.name
        price = s.price
        cycle = s.cycle
        nextRenewal = s.nextRenewal
        isActive = s.isActive
        note = s.note
        payFromID = s.payFromID
        saveUp = s.saveUpMonthly
        failed = s.failedAt != nil
    }

    private func save() {
        let sub: SubscriptionItem
        if let existing {
            sub = existing
        } else {
            sub = SubscriptionItem(name: name, price: price, cycle: cycle, nextRenewal: nextRenewal)
            context.insert(sub)
        }
        sub.name = name.trimmingCharacters(in: .whitespaces)
        sub.price = price
        sub.cycle = cycle
        sub.nextRenewal = nextRenewal
        if sub.isActive != isActive { sub.cancelledAt = isActive ? nil : Date() }
        sub.isActive = isActive
        sub.note = note
        sub.payFromID = payFromID
        sub.saveUpMonthly = saveUp && (cycle == .yearly || cycle == .quarterly)
        if failed != (sub.failedAt != nil) { sub.failedAt = failed ? Date() : nil }
        try? context.save()
        dismiss()
    }
}
