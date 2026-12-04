import SwiftUI
import SwiftData

// MARK: - Something unexpected

/// "I took money from the buffer or savings." Noted, then a small plan wins it back.
struct SlipSheet: View {
    var presetSource = "buffer"
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @State private var source = "buffer"
    @State private var amount: Double = 0
    @State private var note = ""
    @State private var loaded = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("It happens. Note it here, and the Month screen helps you win it back.")
                        .foregroundStyle(.secondary)
                }
                Section("Where did the money come from?") {
                    Picker("From", selection: $source) {
                        Text("Buffer").tag("buffer")
                        Text("Savings").tag("savings")
                        Text("Current account").tag("current")
                    }
                    .pickerStyle(.segmented)
                }
                Section {
                    HStack {
                        Text("Amount")
                        Spacer()
                        AmountField(value: $amount, width: 150)
                    }
                    TextField("What for? (optional)", text: $note)
                }
            }
            .navigationTitle("Something unexpected")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .safeAreaInset(edge: .bottom) {
                BigButton(title: "Save") { save() }
                    .disabled(amount <= 0)
                    .opacity(amount <= 0 ? 0.5 : 1)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
            }
            .onAppear {
                guard !loaded else { return }
                loaded = true
                source = presetSource
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func save() {
        let text = note.trimmingCharacters(in: .whitespacesAndNewlines)
        let label = text.isEmpty
            ? (source == "savings" ? "Taken from savings" : source == "current" ? "Extra from the current account" : "Taken from the buffer")
            : text
        var steps: [UndoStep] = []
        let slip = Slip(amount: amount, source: source, note: label)
        context.insert(slip)
        steps.append(.deleteSlip(slip.uid))
        if source == "buffer" {
            let entry = BufferEntry(amount: -amount, note: label, kind: "cover")
            entry.slipUID = slip.uid
            context.insert(entry)
            steps.append(.deleteBufferEntry(entry.uid))
        }
        try? context.save()
        History.record("\(label): \(Money.aed(amount))", icon: "exclamationmark.bubble", steps: steps, context: context)
        dismiss()
    }
}

// MARK: - Back on track

/// How fast, what to refill first, and which pockets give a bit each month.
struct BackPlanView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Query(sort: \Slip.date, order: .reverse) private var slips: [Slip]
    @Query(sort: \PlanItem.order) private var plan: [PlanItem]
    @Query(sort: \IncomeSource.order) private var incomes: [IncomeSource]
    @Query private var subscriptions: [SubscriptionItem]
    @Query private var plans: [RecoveryPlan]

    @State private var months = 3
    @State private var bufferFirst = true
    @State private var useUnplanned = true
    @State private var cuts: [UUID: Double] = [:]
    @State private var loaded = false

    private var openSlips: [Slip] { slips.filter { $0.planUID == nil && !$0.isDismissed } }
    private var active: RecoveryPlan? { plans.first(where: \.isActive) }
    private var carried: Double { active.map { Recovery.remaining($0, context: context) } ?? 0 }
    private var newTotal: Double { openSlips.reduce(0) { $0 + $1.amount } }
    private var total: Double { newTotal + carried }
    private var bufferPart: Double {
        let fresh = openSlips.filter { $0.sourceRaw != "savings" }.reduce(0) { $0 + $1.amount }
        let owed = active.map { max($0.bufferPart - Recovery.paidToBuffer($0, context: context), 0) } ?? 0
        return min(fresh + owed, total)
    }
    private var savingsPart: Double { max(total - bufferPart, 0) }
    private var monthly: Double { total / Double(max(months, 1)) }
    private var unplanned: Double {
        max(incomes.reduce(0) { $0 + $1.amount } - plan.reduce(0) { $0 + $1.amount }, 0)
    }
    private var fromUnplanned: Double { useUnplanned ? min(unplanned, monthly) : 0 }
    private var covered: Double { fromUnplanned + cuts.values.reduce(0, +) }
    private var flexible: [PlanItem] { plan.filter { $0.kind.isFlexible && $0.amount > 0 } }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text("\(Money.aed(total)) to win back. Pick how fast, then where it comes from.")
                        .foregroundStyle(.secondary)

                    whatHappened
                    speed
                    if bufferPart > 0.5 && savingsPart > 0.5 { order }
                    sources
                    coveredMeter
                    Button("I’ll leave it this time") { letItGo() }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .padding(16)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Get back on track")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .safeAreaInset(edge: .bottom) {
                BigButton(title: "Start the plan") { start() }
                    .disabled(total < 0.5)
                    .opacity(total < 0.5 ? 0.5 : 1)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
            }
            .onAppear {
                guard !loaded else { return }
                loaded = true
                suggest()
            }
            .onChange(of: months) { _, _ in suggest() }
        }
    }

    // MARK: Pieces

    private var whatHappened: some View {
        VStack(alignment: .leading, spacing: 8) {
            heading("What happened")
            VStack(spacing: 0) {
                ForEach(openSlips) { slip in
                    HStack(spacing: 12) {
                        IconTile(style: style(for: slip.sourceRaw), size: 36)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(slip.note.isEmpty ? "Off plan" : slip.note).font(.body.weight(.medium)).lineLimit(1)
                            Text("\(sourceName(slip.sourceRaw)) · \(slip.date.formatted(.dateTime.day().month(.abbreviated)))")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 8)
                        Text(Money.aed(slip.amount)).monospacedDigit()
                        Button {
                            withAnimation(.snappy) { remove(slip) }
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.title3)
                                .foregroundStyle(.tertiary)
                                .frame(width: 36, height: 44)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Remove \(slip.note.isEmpty ? "this" : slip.note) from what to win back")
                    }
                    .padding(.leading, 14)
                    .padding(.trailing, 6)
                    .frame(minHeight: 60)
                    Divider().padding(.leading, 62)
                }
                if carried > 0.5 {
                    HStack(spacing: 12) {
                        IconTile(style: .teal.withIcon("arrow.uturn.backward"), size: 36)
                        Text("Still to go from your current plan").font(.body.weight(.medium))
                        Spacer(minLength: 8)
                        Text(Money.aed(carried)).monospacedDigit()
                    }
                    .padding(.horizontal, 14)
                    .frame(minHeight: 60)
                }
            }
            .card()
        }
    }

    private var speed: some View {
        VStack(alignment: .leading, spacing: 8) {
            heading("How fast")
            HStack(spacing: 8) {
                ForEach(1...3, id: \.self) { count in
                    Button {
                        months = count
                    } label: {
                        VStack(spacing: 2) {
                            Text(count == 1 ? "1 month" : "\(count) months").font(.body.weight(.semibold))
                            Text("\(Money.aed(total / Double(count))) /mo")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .minimumScaleFactor(0.7)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, minHeight: 60)
                        .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(months == count ? Color.pfAccent.opacity(0.1) : Color(.secondarySystemGroupedBackground)))
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(months == count ? Color.pfAccent : Color(.separator).opacity(0.5),
                                    lineWidth: months == count ? 1.5 : 0.5))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(months == count ? .isSelected : [])
                }
            }
            Text("Slower means smaller cuts each month.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private var order: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                heading("Refill in this order")
                Spacer()
                Button("Swap") { withAnimation(.snappy) { bufferFirst.toggle() } }
                    .font(.subheadline.weight(.semibold))
                    .frame(minHeight: 44)
            }
            VStack(spacing: 0) {
                orderRow(1, bufferFirst ? "Buffer" : "Savings", bufferFirst ? "Safety net first" : "Put savings back first",
                         bufferFirst ? bufferPart : savingsPart)
                Divider().padding(.leading, 48)
                orderRow(2, bufferFirst ? "Savings" : "Buffer", bufferFirst ? "Put back after" : "Safety net after",
                         bufferFirst ? savingsPart : bufferPart)
            }
            .card()
        }
    }

    private func orderRow(_ number: Int, _ title: String, _ subtitle: String, _ amount: Double) -> some View {
        HStack(spacing: 12) {
            Text("\(number)").font(.title3.weight(.bold)).foregroundStyle(.secondary).frame(width: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.body.weight(.semibold))
                Text(subtitle).font(.footnote).foregroundStyle(.secondary)
            }
            Spacer()
            Text(Money.aed(amount)).monospacedDigit()
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 58)
    }

    private var sources: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                heading("Each month it comes from")
                Spacer()
                Text("Suggested")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.pfAccent)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Color.pfAccent.opacity(0.12)))
            }
            VStack(spacing: 0) {
                if unplanned > 0.5 {
                    HStack(spacing: 12) {
                        IconTile(style: .currentAccount, size: 36)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Money with no job").font(.body.weight(.semibold))
                            Text("\(Money.aed(min(unplanned, monthly))) a month that the plan doesn’t use")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 8)
                        Toggle("Use money with no job", isOn: $useUnplanned).labelsHidden()
                    }
                    .padding(.horizontal, 14)
                    .frame(minHeight: 64)
                    Divider().padding(.leading, 62)
                }
                ForEach(flexible) { item in
                    CutRow(name: item.name, style: PocketStyle.of(item.name), planned: item.amount,
                           cut: Binding(get: { cuts[item.uid] ?? 0 }, set: { cuts[item.uid] = $0 }))
                    Divider().padding(.leading, 62)
                }
                HStack(spacing: 12) {
                    Image(systemName: "lock")
                        .foregroundStyle(.secondary)
                        .frame(width: 36)
                        .accessibilityHidden(true)
                    Text("Bills and transfers stay as they are")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(.horizontal, 14)
                .frame(minHeight: 52)
            }
            .card()
        }
    }

    private var coveredMeter: some View {
        let full = covered >= monthly - 0.5
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Covered each month").font(.body.weight(.semibold))
                Spacer()
                Label(full ? "Fully covered" : "\(Money.aed(monthly - covered)) still to find",
                      systemImage: full ? "checkmark" : "exclamationmark")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(full ? Color.pfGood : Color.pfWarn)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3)
                    .background(Capsule().fill((full ? Color.pfGood : Color.pfWarn).opacity(0.12)))
            }
            ProgressBar(value: covered, total: monthly, tint: full ? Color.pfGood : Color.pfWarn, height: 10)
            Text("\(Money.aed(min(covered, monthly))) of \(Money.aed(monthly)) · done in \(months == 1 ? "1 month" : "\(months) months")")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .padding(16)
        .card()
    }

    private func heading(_ text: String) -> some View {
        Text(text)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 4)
    }

    private func style(for source: String) -> PocketStyle {
        switch source {
        case "savings": return .green
        case "current": return .currentAccount
        default: return .buffer
        }
    }

    private func sourceName(_ source: String) -> String {
        switch source {
        case "savings": return "From savings"
        case "current": return "Extra from the current account"
        default: return "From the buffer"
        }
    }

    // MARK: Actions

    private func suggest() {
        let subsMonthly = subscriptions.filter(\.isActive).reduce(0) { $0 + $1.monthlyCost }
        let result = Recovery.suggest(monthly: monthly, unplanned: unplanned, plan: plan,
                                      subscriptionsMonthly: subsMonthly)
        useUnplanned = result.unplanned > 0.5 || unplanned <= 0.5
        cuts = result.cuts
    }

    private func start() {
        let made = Recovery.start(total: newTotal, months: months, bufferPart: bufferPart, bufferFirst: bufferFirst,
                                  cuts: cuts, unplannedPerMonth: fromUnplanned, context: context)
        var steps: [UndoStep] = [.removePlan(made.plan.uid)]
        steps += made.slips.map { UndoStep.setSlipPlan($0, nil) }
        if let folded = made.folded { steps.append(.setPlanActive(folded, true)) }
        History.record("Started a \(months)-month back-on-track plan", icon: "arrow.uturn.backward",
                       steps: steps, context: context)
        dismiss()
    }

    /// Not something to win back after all (a mistake, or it was undone elsewhere).
    private func remove(_ slip: Slip) {
        let label = slip.note.isEmpty ? "off plan" : slip.note
        let steps = Ledger.removeSlip(slip, context: context)
        try? context.save()
        History.record("Removed “\(label)” from what to win back",
                       icon: "xmark", steps: steps, context: context)
        if openSlips.isEmpty && carried < 0.5 { dismiss() }
    }

    private func letItGo() {
        let ids = openSlips.map(\.uid)
        for slip in openSlips { slip.isDismissed = true }
        try? context.save()
        History.record("Let \(Money.aed(newTotal)) go without a plan", icon: "xmark",
                       steps: ids.map { UndoStep.setSlipDismissed($0, false) }, context: context)
        dismiss()
    }
}

/// A pocket or limit giving a bit each month: − and + buttons.
struct CutRow: View {
    let name: String
    let style: PocketStyle
    let planned: Double
    @Binding var cut: Double

    private var step: Double { planned >= 1_000 ? 50 : 10 }

    var body: some View {
        HStack(spacing: 10) {
            IconTile(style: style, size: 36)
            VStack(alignment: .leading, spacing: 1) {
                Text(name).font(.body.weight(.semibold)).lineLimit(1)
                Text("\(Money.aed(planned)) → \(Money.aed(max(planned - cut, 0))) a month")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            Spacer(minLength: 4)
            HStack(spacing: 2) {
                Button {
                    cut = max(cut - step, 0)
                } label: {
                    Image(systemName: "minus").frame(width: 30, height: 32)
                }
                .buttonStyle(.bordered)
                .accessibilityLabel("Take less from \(name)")
                Text(Money.plain(cut))
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                    .frame(minWidth: 48)
                Button {
                    cut = min(cut + step, planned)
                } label: {
                    Image(systemName: "plus").frame(width: 30, height: 32)
                }
                .buttonStyle(.bordered)
                .accessibilityLabel("Take more from \(name)")
            }
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 66)
    }
}

/// On the Month screen while a plan runs.
struct PlanProgressCard: View {
    @Environment(\.modelContext) private var context
    let plan: RecoveryPlan

    var body: some View {
        let remaining = Recovery.remaining(plan, context: context)
        let number = Recovery.monthNumber(plan, context: context)
        let doneMonths = Set(Recovery.refillItems(plan, context: context).filter(\.isDone).compactMap { $0.month?.uid }).count
        let end = Budget.calendar.date(byAdding: .month, value: plan.months, to: plan.createdAt) ?? plan.createdAt
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("Back on track").font(.body.weight(.semibold))
                Spacer()
                Text("Month \(number) of \(plan.months)").font(.footnote).foregroundStyle(.secondary)
            }
            StepDots(done: doneMonths, total: plan.months, current: doneMonths, height: 8)
            Text("\(Money.aed(remaining)) to go. Back to normal by \(end.formatted(.dateTime.month(.wide))).")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .padding(16)
        .card()
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

struct PlanProgressView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \PlanItem.order) private var planItems: [PlanItem]
    @Query(sort: \Slip.date, order: .reverse) private var slips: [Slip]
    let plan: RecoveryPlan
    @State private var confirmStop = false

    var body: some View {
        let remaining = Recovery.remaining(plan, context: context)
        let paid = Recovery.paid(plan, context: context)
        let cuts = Recovery.cuts(plan)
        List {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Text("\(Money.aed(remaining)) to go").font(.title2.weight(.bold))
                    ProgressBar(value: paid, total: plan.total, tint: .pfGood, height: 10)
                    Text("\(Money.aed(paid)) of \(Money.aed(plan.total)) won back · about \(Money.aed(Recovery.monthly(plan))) a month")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 6)
            }
            if !cuts.isEmpty || plan.unplannedPerMonth > 0.5 {
                Section("Each month it comes from") {
                    if plan.unplannedPerMonth > 0.5 {
                        LabeledContent("Money with no job", value: Money.aed(plan.unplannedPerMonth))
                    }
                    ForEach(planItems.filter { cuts[$0.uid] != nil }) { item in
                        LabeledContent(item.name, value: "− \(Money.aed(cuts[item.uid] ?? 0))")
                    }
                }
            }
            let covered = slips.filter { $0.planUID == plan.uid }
            if !covered.isEmpty {
                Section {
                    ForEach(covered) { slip in
                        LabeledContent(slip.note.isEmpty ? "Off plan" : slip.note, value: Money.aed(slip.amount))
                            .swipeActions {
                                Button("Remove", role: .destructive) { remove(slip) }
                            }
                            .contextMenu {
                                Button("Remove from the plan", systemImage: "xmark", role: .destructive) { remove(slip) }
                            }
                    }
                } header: {
                    Text("What it covers")
                } footer: {
                    Text("Swipe left on a line that shouldn’t be here. The plan gets smaller by that amount.")
                }
            }
            Section {
                Button("Stop the plan", role: .destructive) { confirmStop = true }
            } footer: {
                Text("Stopping puts lowered pockets back to normal from the next payday.")
            }
        }
        .navigationTitle("Back on track")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Stop the back-on-track plan?", isPresented: $confirmStop, titleVisibility: .visible) {
            Button("Stop it", role: .destructive) {
                Recovery.stop(plan, context: context)
                History.record("Stopped the back-on-track plan", icon: "stop.circle",
                               steps: [.setPlanActive(plan.uid, true)], context: context)
                dismiss()
            }
            Button("Keep going", role: .cancel) {}
        }
    }

    private func remove(_ slip: Slip) {
        let label = slip.note.isEmpty ? "off plan" : slip.note
        let steps = Ledger.removeSlip(slip, context: context)
        try? context.save()
        History.record("Removed “\(label)” from the back-on-track plan", icon: "xmark", steps: steps, context: context)
        if !plan.isActive { dismiss() }
    }
}

// MARK: - Things to buy

/// One at a time: the top one gets the money.
struct BuyListView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \WishItem.order) private var wishes: [WishItem]
    @Query private var months: [BudgetMonth]
    @State private var adding = false
    @State private var buying: WishItem?

    var body: some View {
        let openWishes = wishes.filter { $0.boughtAt == nil && $0.droppedAt == nil }
        let queue = openWishes.filter { $0.waitUntil == nil }
        let waiting = openWishes.filter { $0.waitUntil != nil }
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("One at a time. The top one gets the money.")
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)

                if let active = queue.first {
                    activeCard(active)
                } else {
                    VStack(spacing: 8) {
                        Image(systemName: "bag")
                            .font(.largeTitle)
                            .foregroundStyle(PocketStyle.purple.ink)
                            .accessibilityHidden(true)
                        Text("Nothing on the list").font(.headline)
                        Text("Add something you want to buy, and the app plans it into your paydays.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(24)
                    .card()
                }

                if queue.count > 1 {
                    heading("Next up")
                    VStack(spacing: 0) {
                        ForEach(Array(queue.dropFirst().enumerated()), id: \.element.uid) { index, wish in
                            queueRow(wish, number: index + 2)
                            Divider().padding(.leading, 16)
                        }
                    }
                    .card()
                }

                if !waiting.isEmpty {
                    heading("Thinking about it")
                    VStack(spacing: 0) {
                        ForEach(waiting) { wish in
                            waitingRow(wish)
                            Divider().padding(.leading, 16)
                        }
                    }
                    .card()
                }

                Label("How the order is picked: needs before wants, then the earliest date, then the cheapest for a quick win. Use ⋯ to move one.",
                      systemImage: "line.3.horizontal.decrease")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
            }
            .padding(16)
            .padding(.bottom, 80)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("Things to buy")
        .safeAreaInset(edge: .bottom) {
            BigButton(title: "Something to buy", systemImage: "plus") { adding = true }
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
        }
        .sheet(isPresented: $adding) {
            BuyAddView()
        }
        .confirmationDialog(buying.map { "Bought \($0.name)?" } ?? "", isPresented: Binding(
            get: { buying != nil }, set: { if !$0 { buying = nil } }), titleVisibility: .visible) {
            Button("Yes, I bought it") {
                if let wish = buying { bought(wish) }
                buying = nil
            }
            Button("Not yet", role: .cancel) { buying = nil }
        } message: {
            Text("What you set aside for it leaves the buffer, and the next thing on the list starts getting the money.")
        }
    }

    private func heading(_ text: String) -> some View {
        Text(text)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 4)
    }

    private func bought(_ wish: WishItem) {
        let entry = Wishes.markBought(wish, context: context)
        var steps: [UndoStep] = []
        if let entry { steps.append(.deleteBufferEntry(entry)) }
        steps.append(.setWishBought(wish.uid, nil))
        History.record("Bought \(wish.name)", icon: "bag", steps: steps, context: context)
    }

    private func letGo(_ wish: WishItem) {
        let before = wish.droppedAt
        Wishes.drop(wish, context: context)
        History.record("Let \(wish.name) go", icon: "xmark", steps: [.setWishDropped(wish.uid, before)], context: context)
    }

    private func keep(_ wish: WishItem) {
        let before = wish.waitUntil
        Wishes.keep(wish, context: context)
        History.record("Added \(wish.name) to the list", icon: "bag", steps: [.setWishWait(wish.uid, before)], context: context)
    }

    private func activeCard(_ wish: WishItem) -> some View {
        let saved = Wishes.saved(wish, context: context)
        let ready = saved >= wish.price - 0.5
        let date = Wishes.readyDate(remaining: max(wish.price - saved, 0), monthly: wish.monthly)
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(ready ? "Ready to buy" : "Saving now")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Color.pfHeroMint)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Color(UIColor(hex: 0x233A37))))
                Spacer()
                Text(wish.isNeed ? "Need" : "Want").font(.footnote).foregroundStyle(.white.opacity(0.75))
                Menu {
                    Button { buying = wish } label: { Label("I bought it", systemImage: "checkmark.circle") }
                    Button { Wishes.move(wish, by: 1, context: context); Wishes.refreshCurrentMonth(context) } label: {
                        Label("Move down", systemImage: "arrow.down")
                    }
                    Button(role: .destructive) { letGo(wish) } label: {
                        Label("Let it go", systemImage: "xmark")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.title3)
                        .foregroundStyle(Color.pfHeroMint)
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel("More for \(wish.name)")
            }
            HStack(alignment: .firstTextBaseline) {
                Text(wish.name).font(.title2.weight(.bold)).lineLimit(2)
                Spacer(minLength: 8)
                Text("\(Money.aed(saved)) of \(Money.aed(wish.price))")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.75))
                    .monospacedDigit()
            }
            ProgressBar(value: saved, total: wish.price, tint: .pfHeroMint, track: .white.opacity(0.15), height: 10)
            if ready {
                Button {
                    buying = wish
                } label: {
                    Text("I bought it")
                        .font(.headline)
                        .foregroundStyle(Color(UIColor(hex: 0x0F2E2A)))
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .concentricBackground(Color.pfHeroMint)
                }
                .buttonStyle(.plain)
            } else {
                Text((date.map { "Ready around \($0.formatted(.dateTime.day().month(.abbreviated))) · " } ?? "")
                     + "\(Money.aed(wish.monthly)) a month, kept in your buffer account")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.75))
            }
        }
        .foregroundStyle(.white)
        .akFrame(FrameToken.container, Color.pfHero, force: true)
    }

    private func tags(_ wish: WishItem) -> some View {
        HStack(spacing: 6) {
            Text(wish.isNeed ? "Need" : "Want")
                .font(.caption.weight(.semibold))
                .foregroundStyle(wish.isNeed ? Color.pfAccent : PocketStyle.purple.ink)
                .padding(.horizontal, 8)
                .padding(.vertical, 1)
                .background(Capsule().fill(wish.isNeed ? Color.pfAccent.opacity(0.12) : PocketStyle.purple.tint))
            Text(wish.dueDate.map { "by \($0.formatted(.dateTime.day().month(.abbreviated)))" } ?? "no rush")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private func queueRow(_ wish: WishItem, number: Int) -> some View {
        HStack(spacing: 12) {
            Text("\(number)").font(.headline).foregroundStyle(.secondary).frame(width: 20)
            VStack(alignment: .leading, spacing: 3) {
                Text(wish.name).font(.body.weight(.semibold)).lineLimit(1)
                tags(wish)
            }
            Spacer(minLength: 8)
            Text(Money.aed(wish.price)).monospacedDigit()
            Menu {
                Button { Wishes.move(wish, by: -100, context: context); Wishes.refreshCurrentMonth(context) } label: {
                    Label("Move to the top", systemImage: "arrow.up.to.line")
                }
                Button { Wishes.move(wish, by: -1, context: context); Wishes.refreshCurrentMonth(context) } label: {
                    Label("Move up", systemImage: "arrow.up")
                }
                Button { Wishes.move(wish, by: 1, context: context) } label: {
                    Label("Move down", systemImage: "arrow.down")
                }
                Button { buying = wish } label: { Label("I bought it", systemImage: "checkmark.circle") }
                Button(role: .destructive) { letGo(wish) } label: {
                    Label("Let it go", systemImage: "xmark")
                }
            } label: {
                Image(systemName: "ellipsis")
                    .foregroundStyle(.secondary)
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel("More for \(wish.name)")
        }
        .padding(.leading, 16)
        .padding(.trailing, 4)
        .frame(minHeight: 64)
    }

    private func waitingRow(_ wish: WishItem) -> some View {
        let decide = Wishes.needsDecision(wish)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Image(systemName: "clock")
                    .foregroundStyle(PocketStyle.purple.ink)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text("\(wish.name) · \(Money.aed(wish.price))").font(.body.weight(.semibold))
                    Text(decide ? "It’s been a week. Still want it?"
                         : "I’ll ask if you still want it on \((wish.waitUntil ?? Date()).formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)))")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            if decide {
                HStack(spacing: 10) {
                    Button {
                        keep(wish)
                    } label: {
                        Text("Yes, add it").font(.headline).frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.borderedProminent)
                    Button {
                        letGo(wish)
                    } label: {
                        Text("Let it go").font(.headline).frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.bordered)
                }
            } else {
                Menu("Decide now") {
                    Button("Add it to the list") { keep(wish) }
                    Button("Let it go", role: .destructive) { letGo(wish) }
                }
                .font(.subheadline.weight(.semibold))
                .frame(minHeight: 44)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
}

/// Plan something to buy: save up for it, or buy it now from the buffer.
struct BuyAddView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @State private var name = ""
    @State private var price: Double = 0
    @State private var isNeed = false
    @State private var hasDate = false
    @State private var due = Calendar.current.date(byAdding: .month, value: 2, to: Date()) ?? Date()
    @State private var wait = true
    @State private var buyNow = false
    @State private var monthly: Double = 0

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && price > 0
    }

    var body: some View {
        let waitUntil = Calendar.current.date(byAdding: .day, value: 7, to: Date()) ?? Date()
        let ready = Wishes.readyDate(remaining: price, monthly: monthly)
        let bufferNow = BufferLedger.balance(context)
        NavigationStack {
            Form {
                Section {
                    TextField("What is it? e.g. Headphones", text: $name)
                    HStack {
                        Text("Price")
                        Spacer()
                        AmountField(value: $price, width: 150)
                    }
                }
                Section {
                    Picker("Need or want?", selection: $isNeed) {
                        Text("Need").tag(true)
                        Text("Want").tag(false)
                    }
                    .pickerStyle(.segmented)
                    Toggle("Needed by a date", isOn: $hasDate)
                    if hasDate {
                        DatePicker("By", selection: $due, in: Date()..., displayedComponents: .date)
                    }
                }
                if !isNeed && !buyNow {
                    Section {
                        Toggle("Wait 7 days first", isOn: $wait)
                    } footer: {
                        Text("If you still want it on \(waitUntil.formatted(.dateTime.weekday(.wide).day().month(.wide))), it joins your list. Good for impulse buys.")
                    }
                }
                Section {
                    Picker("How to pay", selection: $buyNow) {
                        Text("Save up").tag(false)
                        Text("Buy now from the buffer").tag(true)
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                    if buyNow {
                        Text("The buffer goes from \(Money.aed(bufferNow)) to \(Money.aed(bufferNow - price)). Then the Month screen helps you make a plan to win it back.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    } else {
                        HStack {
                            Text("Each month")
                            Spacer()
                            AmountField(value: $monthly, width: 130)
                        }
                        if let ready, price > 0 {
                            Text("Ready around \(ready.formatted(.dateTime.month(.wide).year())). Set aside on payday, kept in your buffer account.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                } header: {
                    Text("How to pay for it")
                }
            }
            .navigationTitle("Something to buy")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .safeAreaInset(edge: .bottom) {
                BigButton(title: buyNow ? "Buy it now" : "Add to my list") { save(waitUntil: waitUntil) }
                    .disabled(!canSave)
                    .opacity(canSave ? 1 : 0.5)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
            }
            .onChange(of: price) { _, _ in suggestMonthly() }
            .onChange(of: hasDate) { _, _ in suggestMonthly() }
            .onChange(of: due) { _, _ in suggestMonthly() }
            .onChange(of: isNeed) { _, need in wait = !need }
        }
    }

    private func suggestMonthly() {
        monthly = Wishes.suggestedMonthly(price: price, due: hasDate ? due : nil)
    }

    private func save(waitUntil: Date) {
        let wish = WishItem(name: name.trimmingCharacters(in: .whitespacesAndNewlines), price: price, isNeed: isNeed)
        wish.dueDate = hasDate ? due : nil
        wish.monthly = monthly > 0 ? monthly : Wishes.suggestedMonthly(price: price, due: wish.dueDate)
        wish.order = 10_000
        context.insert(wish)
        if buyNow {
            let made = Wishes.buyNowFromBuffer(wish, context: context)
            History.record("Bought \(wish.name) from the buffer (\(Money.aed(wish.price)))", icon: "bag",
                           steps: [.deleteBufferEntry(made.entry), .deleteSlip(made.slip), .deleteWish(wish.uid)],
                           context: context)
        } else if !isNeed && wait {
            wish.waitUntil = waitUntil
            try? context.save()
            RenewalReminders.requestPermission { granted in
                if granted { Wishes.remind(wish) }
            }
            History.record("Added \(wish.name) to think about for 7 days", icon: "clock",
                           steps: [.deleteWish(wish.uid)], context: context)
        } else {
            Wishes.place(wish, context: context)
            Wishes.refreshCurrentMonth(context)
            History.record("Added \(wish.name) to things to buy", icon: "bag",
                           steps: [.deleteWish(wish.uid)], context: context)
        }
        try? context.save()
        dismiss()
    }
}
