import SwiftUI
import SwiftData

/// The Plan tab: the template each new month starts from.
struct PlanScreen: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \PlanItem.order) private var items: [PlanItem]
    @Query(sort: \IncomeSource.order) private var incomes: [IncomeSource]
    @Query(sort: \BudgetMonth.startDate, order: .reverse) private var months: [BudgetMonth]
    @State private var confirmApply = false
    @State private var appliedNote = false

    private var incomeTotal: Double { incomes.reduce(0) { $0 + $1.amount } }
    private var plannedTotal: Double { items.reduce(0) { $0 + $1.amount } }

    private func total(_ group: ItemGroup) -> Double {
        items.filter { $0.group == group }.reduce(0) { $0 + $1.amount }
    }

    private func groupItems(_ group: ItemGroup) -> [PlanItem] {
        items.filter { $0.group == group }
    }

    private var currentMonth: BudgetMonth? {
        let now = Date()
        return months.first { $0.startDate <= now && now < $0.endDate }
    }

    var body: some View {
        List {
            if let month = currentMonth, abs(month.carryIn) > 0.004 {
                Section {
                    Label {
                        Text(month.carryIn < 0
                             ? "\(Budget.title(for: month)) started \(Money.aed(-month.carryIn)) short \(month.carryNote). It comes out of this month’s buffer."
                             : "\(Budget.title(for: month)) started with \(Money.aed(month.carryIn)) extra \(month.carryNote). It’s added to this month’s buffer.")
                    } icon: {
                        Image(systemName: month.carryIn < 0 ? "arrow.down.right.circle.fill" : "arrow.up.right.circle.fill")
                            .foregroundStyle(month.carryIn < 0 ? Color.pfWarn : Color.pfGood)
                    }
                    .font(.subheadline)
                }
            }

            Section {
                PlanSummary(income: incomeTotal, planned: plannedTotal,
                            parts: ItemGroup.allCases.map { (Color.group($0), total($0)) })
            }

            Section {
                ForEach(incomes) { source in
                    IncomeSourceRow(source: source)
                }
                .onDelete { offsets in
                    for index in offsets { context.delete(incomes[index]) }
                    try? context.save()
                }
                Button {
                    let next = (incomes.map(\.order).max() ?? -1) + 1
                    context.insert(IncomeSource(name: "New income", amount: 0, expectedDay: 1, order: next))
                } label: {
                    Label("Add income", systemImage: "plus")
                }
            } header: {
                HStack {
                    Text("Income")
                    Spacer()
                    Text(Money.aed(incomeTotal)).monospacedDigit()
                }
            }

            ForEach(ItemGroup.allCases) { group in
                Section {
                    let list = groupItems(group)
                    ForEach(list) { item in
                        PlanItemRow(item: item)
                    }
                    .onDelete { offsets in
                        for index in offsets {
                            let item = list[index]
                            History.record("Removed \(item.name) from the plan", icon: "trash",
                                           steps: [.restorePlanItem(PlanSnapshot(item))], context: context)
                            context.delete(item)
                        }
                        try? context.save()
                    }
                    Button {
                        let next = (items.map(\.order).max() ?? -1) + 1
                        context.insert(PlanItem(name: "New item", group: group, kind: group.kinds[0], amount: 0, order: next))
                    } label: {
                        Label("Add item", systemImage: "plus")
                    }
                } header: {
                    HStack(spacing: 6) {
                        GroupDot(group: group)
                        Text(group.title)
                        Spacer()
                        Text("\(Money.aed(total(group))) · \(Money.percent(total(group), of: incomeTotal))")
                            .monospacedDigit()
                    }
                }
            }

            Section {
                Button("Use this plan for the current month") { confirmApply = true }
                    .disabled(currentMonth == nil)
            } footer: {
                Text(appliedNote
                     ? "Done. This month now uses these amounts. Payments you logged are kept."
                     : "Changes here are used from the next month. Tap above to also update this month; payments you logged are kept.")
            }
        }
        .navigationTitle("Plan")
        .scrollDismissesKeyboard(.interactively)
        .confirmationDialog("Update this month’s planned amounts to match the plan?",
                            isPresented: $confirmApply, titleVisibility: .visible) {
            Button("Update this month") {
                if let month = currentMonth {
                    Budget.applyPlan(to: month, context: context)
                    appliedNote = true
                }
            }
            Button("Cancel", role: .cancel) {}
        }
        .onDisappear { try? context.save() }
    }
}

struct PlanSummary: View {
    let income: Double
    let planned: Double
    let parts: [(Color, Double)]

    var body: some View {
        let buffer = income - planned
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Planned out").font(.caption).foregroundStyle(.secondary)
                    Text(Money.aed(planned)).font(.title3.weight(.bold)).monospacedDigit()
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text("Surplus buffer").font(.caption).foregroundStyle(.secondary)
                    Text(Money.aed(buffer)).font(.title3.weight(.bold)).monospacedDigit()
                        .foregroundStyle(buffer < 0 ? Color.pfBad : Color.primary)
                }
            }
            AllocationBar(parts: parts + [(Color.pfGood.opacity(0.45), max(buffer, 0))],
                          total: max(income, planned))
            Text("\(Money.percent(max(buffer, 0), of: income)) of income left as buffer")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
    }
}

struct AllocationBar: View {
    let parts: [(Color, Double)]
    let total: Double

    var body: some View {
        GeometryReader { geo in
            HStack(spacing: 2) {
                ForEach(parts.indices, id: \.self) { index in
                    let width = total > 0 ? geo.size.width * parts[index].1 / total : 0
                    if width > 2 {
                        Rectangle()
                            .fill(parts[index].0)
                            .frame(width: width - 2)
                    }
                }
                Spacer(minLength: 0)
            }
            .clipShape(Capsule())
        }
        .frame(height: 10)
        .background(Capsule().fill(Color(.systemGray5)))
        .accessibilityHidden(true)
    }
}

struct PlanItemRow: View {
    @Bindable var item: PlanItem
    @State private var showingSettings = false

    var body: some View {
        HStack(spacing: 10) {
            TextField("Name", text: $item.name)
            Menu {
                ForEach(ItemKind.choices) { kind in
                    Button {
                        withAnimation(.snappy) { item.kind = kind }
                    } label: {
                        if kind == item.kind.role {
                            Label(kind.label, systemImage: "checkmark")
                        } else {
                            Text(kind.label)
                        }
                    }
                }
            } label: {
                KindChip(kind: item.kind)
            }
            .accessibilityLabel("Type: \(item.kind.label)")
            AmountField(value: $item.amount, width: 96)
            Button {
                showingSettings = true
            } label: {
                Image(systemName: "info.circle")
                    .foregroundStyle(Color.pfAccent)
                    .frame(width: 32, height: 44)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Settings for \(item.name)")
        }
        .sheet(isPresented: $showingSettings) {
            PlanItemSettingsView(item: item)
        }
    }
}

/// One plan item: its kind, which income pays it, and (for pockets) its card and how it refills.
struct PlanItemSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var item: PlanItem
    @Query(sort: \IncomeSource.order) private var incomes: [IncomeSource]

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $item.name)
                    HStack {
                        Text("Each month")
                        Spacer()
                        AmountField(value: $item.amount, width: 140)
                    }
                }

                Section {
                    Picker("Kind", selection: Binding(get: { item.kind.role }, set: { item.kind = $0 })) {
                        ForEach(ItemKind.choices) { kind in
                            Text(kind.label).tag(kind)
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                } header: {
                    Text("Kind")
                } footer: {
                    Text(item.kind.explanation)
                }

                if item.kind.isSent && !incomes.isEmpty {
                    Section {
                        Picker("Paid from", selection: $item.payFrom) {
                            Text("\(incomes.first?.name ?? "First income") (usual)").tag("")
                            ForEach(incomes.dropFirst()) { income in
                                Text(income.name).tag(income.name)
                            }
                        }
                    } footer: {
                        Text("On payday, it shows up when this income arrives.")
                    }
                }

                if item.kind.isSent {
                    Section {
                        Toggle("Can skip in a tight month", isOn: Binding(get: { item.isOptional }, set: { item.canSkip = $0 }))
                    } footer: {
                        Text(item.isOptional
                             ? "Optional: it’s counted, but shown apart from what you must pay, and you can skip it for a month."
                             : "Must pay: it counts in the main number on the Month screen.")
                    }
                }

                if item.kind.isPocket {
                    PocketSettingsSections(plan: item)
                }
            }
            .navigationTitle(item.name.isEmpty ? "Item" : item.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

struct IncomeSourceRow: View {
    @Bindable var source: IncomeSource

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                TextField("Name", text: $source.name)
                AmountField(value: $source.amount, width: 96)
            }
            Picker("Usually arrives on the", selection: $source.expectedDay) {
                ForEach(1...31, id: \.self) { day in
                    Text(Ordinal.string(day)).tag(day)
                }
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
    }
}
