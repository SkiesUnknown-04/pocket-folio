import SwiftUI
import SwiftData

struct SubscriptionDraft: Identifiable {
    let id = UUID()
    var existing: SubscriptionItem? = nil
}

/// Subscriptions paid from Cyber: what they cost a month and when each renews.
struct SubscriptionsScreen: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \SubscriptionItem.nextRenewal) private var subscriptions: [SubscriptionItem]
    @Query(sort: \PlanItem.order) private var plan: [PlanItem]
    @AppStorage(Prefs.remindRenewalsKey) private var remind = false
    @State private var draft: SubscriptionDraft?

    private var active: [SubscriptionItem] { subscriptions.filter(\.isActive) }
    private var cancelled: [SubscriptionItem] { subscriptions.filter { !$0.isActive } }
    private var monthlyTotal: Double { active.reduce(0) { $0 + $1.monthlyCost } }
    private var cyber: PlanItem? { Subscriptions.planItem(in: plan) }

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text("\(Money.aed(monthlyTotal)) a month")
                        .font(.title2.weight(.bold))
                        .monospacedDigit()
                    Text(active.count == 1 ? "1 active subscription" : "\(active.count) active subscriptions")
                        .foregroundStyle(.secondary)
                    if let cyber {
                        let gap = cyber.amount - monthlyTotal
                        Text(gap >= 0
                             ? "\(Money.aed(gap)) under the \(cyber.name) plan of \(Money.aed(cyber.amount))."
                             : "\(Money.aed(-gap)) over the \(cyber.name) plan of \(Money.aed(cyber.amount)).")
                            .font(.footnote)
                            .foregroundStyle(gap >= 0 ? Color.secondary : Color.pfBad)
                    }
                }
                .padding(.vertical, 4)
            }

            Section("Active") {
                if active.isEmpty {
                    Text("Add the subscriptions you pay from Cyber to see what they cost each month and when they renew.")
                        .foregroundStyle(.secondary)
                }
                ForEach(active) { sub in
                    Button { draft = SubscriptionDraft(existing: sub) } label: { SubscriptionRow(sub: sub) }
                        .buttonStyle(.plain)
                }
                .onDelete { offsets in
                    for index in offsets { context.delete(active[index]) }
                    save()
                }
            }

            if !cancelled.isEmpty {
                Section("Cancelled") {
                    ForEach(cancelled) { sub in
                        Button { draft = SubscriptionDraft(existing: sub) } label: { SubscriptionRow(sub: sub) }
                            .buttonStyle(.plain)
                    }
                    .onDelete { offsets in
                        for index in offsets { context.delete(cancelled[index]) }
                        save()
                    }
                }
            }

            Section {
                Toggle("Remind me the day before a renewal", isOn: $remind)
            } footer: {
                Text("A notification at 10:00 the day before each renewal, so you can cancel anything you don’t use.")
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
        .onAppear {
            Subscriptions.rollForward(subscriptions)
            save()
        }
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

    private func save() {
        try? context.save()
        RenewalReminders.reschedule(subscriptions, enabled: remind)
    }
}

struct SubscriptionRow: View {
    let sub: SubscriptionItem

    private var renewText: String {
        let cal = Budget.calendar
        let days = cal.dateComponents([.day], from: cal.startOfDay(for: Date()), to: cal.startOfDay(for: sub.nextRenewal)).day ?? 0
        if !sub.isActive { return "Cancelled" }
        if days <= 0 { return "Renews today" }
        if days == 1 { return "Renews tomorrow" }
        if days <= 14 { return "Renews in \(days) days" }
        return "Renews \(sub.nextRenewal.formatted(.dateTime.day().month(.abbreviated)))"
    }

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(sub.name.isEmpty ? "Subscription" : sub.name).font(.body.weight(.medium))
                Text(renewText).font(.footnote).foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(Money.aed(sub.price)).monospacedDigit()
                Text("a \(sub.cycle.shortLabel)").font(.footnote).foregroundStyle(.secondary)
            }
        }
        .contentShape(Rectangle())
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
        sub.isActive = isActive
        sub.note = note
        Subscriptions.rollForward([sub])
        try? context.save()
        dismiss()
    }
}
