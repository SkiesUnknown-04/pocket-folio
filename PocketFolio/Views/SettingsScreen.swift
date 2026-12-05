import SwiftUI
import SwiftData
import UniformTypeIdentifiers

struct BackupLink: Identifiable {
    let id = UUID()
    let url: URL
}

/// The Settings tab.
struct SettingsScreen: View {
    @Environment(\.modelContext) private var context
    @AppStorage(Prefs.startDayKey) private var startDay = 25
    @AppStorage(Prefs.bufferWarnKey) private var bufferWarn: Double = 5
    @AppStorage(Prefs.faceIDKey) private var faceIDLock = false
    @AppStorage(Prefs.bankAlertsKey) private var bankAlerts = false
    @AppStorage(Prefs.writtenReviewKey) private var writtenReview = true
    @AppStorage(Prefs.balanceReminderKey) private var balanceReminder = false
    @AppStorage(Prefs.leaveOutNamesKey) private var leaveOutNames = true
    @AppStorage(Prefs.monthStyleKey) private var monthStyle = "simple"
    @AppStorage(Prefs.showDoneKey) private var showDone = true
    @AppStorage(Prefs.showSplitKey) private var showSplit = true
    @Query private var rules: [MerchantRule]
    @Query private var subscriptions: [SubscriptionItem]
    @Query private var plan: [PlanItem]
    @State private var backup: BackupLink?
    @State private var backupError = false
    @State private var importing = false
    @State private var pendingImport: URL?
    @State private var importMessage: String?

    var body: some View {
        Form {
            Section {
                Picker("Month screen", selection: $monthStyle) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Simple")
                        Text("What’s left to pay, what’s in the account, and the list")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    .tag("simple")
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Detailed")
                        Text("Every number on one screen: income, plan, sent, spent, buffer")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    .tag("detailed")
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Calm")
                        Text("One step at a time, details folded away")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    .tag("calm")
                }
                .pickerStyle(.inline)
                .labelsHidden()
                if monthStyle == "detailed" {
                    Toggle("Show done items", isOn: $showDone)
                    Toggle("Show the income bar in the summary", isOn: $showSplit)
                }
            } header: {
                Text("Month screen")
            } footer: {
                Text("Same data either way. Switch any time.")
            }

            Section {
                Picker("Month starts on the", selection: $startDay) {
                    ForEach(1...28, id: \.self) { day in
                        Text(Ordinal.string(day)).tag(day)
                    }
                }
            } header: {
                Text("Month")
            } footer: {
                Text("A new budget month starts on this day. Changing it takes effect from the next month, so the current one isn’t cut short.")
            }

            Section("Getting spending in") {
                NavigationLink {
                    ApplePaySetupView()
                } label: {
                    Label("Log Apple Pay payments", systemImage: "creditcard")
                }
                NavigationLink {
                    BankAlertsSetupView()
                } label: {
                    LabeledContent {
                        Text(bankAlerts ? "On" : "Off")
                    } label: {
                        Label("Bank alerts", systemImage: "bell.badge")
                    }
                }
                NavigationLink {
                    StatementImportView()
                } label: {
                    Label("Import a statement", systemImage: "doc.text")
                }
            }

            Section("Sorting") {
                NavigationLink {
                    CardsView()
                } label: {
                    LabeledContent("Pocket cards", value: "\(plan.filter { $0.kind.isPocket && !$0.cardMatch.isEmpty }.count)")
                }
                NavigationLink {
                    RulesView()
                } label: {
                    LabeledContent("Merchant rules", value: "\(rules.count)")
                }
            }

            Section {
                Stepper(value: $bufferWarn, in: 1...30, step: 1) {
                    Text("Warn when buffer is under \(Int(bufferWarn))%")
                }
                Toggle("Written monthly review", isOn: $writtenReview)
                    .disabled(!MonthWriter.isAvailable)
                Toggle("Sunday money check reminder", isOn: $balanceReminder)
            } header: {
                Text("Suggestions")
            } footer: {
                Text(MonthWriter.isAvailable
                     ? "A short review of each month, written by Apple Intelligence on this iPhone. Nothing is sent out."
                     : "The written review needs an iPhone with Apple Intelligence switched on. The suggestions work without it.")
            }

            Section {
                Toggle("Leave out names when asking Claude", isOn: $leaveOutNames)
            } header: {
                Text("Ask Claude")
            } footer: {
                Text("“Ask Claude about this month” in a review shows exactly what will be sent, then hands it to the Claude app only when you tap Send. Store names, card details, balances and bank alerts are never included.")
            }

            Section {
                Toggle("Lock with Face ID", isOn: $faceIDLock)
                Button {
                    exportBackup()
                } label: {
                    Label("Export a backup", systemImage: "square.and.arrow.up")
                }
                Button {
                    importing = true
                } label: {
                    Label("Import a backup", systemImage: "square.and.arrow.down")
                }
                NavigationLink {
                    RecentChangesView()
                } label: {
                    Label("Recent changes (undo)", systemImage: "clock.arrow.circlepath")
                }
            } header: {
                Text("Privacy and data")
            } footer: {
                Text("No bank login. Your budget stays on this iPhone and in its iCloud backup. The backup file has all your months, payments, plan, pockets, buffer and things to buy. Importing one replaces what’s in the app.")
            }
        }
        .navigationTitle("Settings")
        .sheet(item: $backup) { link in
            ShareSheet(items: [link.url])
        }
        .onChange(of: balanceReminder) { _, isOn in
            if isOn {
                RenewalReminders.requestPermission { granted in
                    if !granted { balanceReminder = false }
                    BalanceReminder.set(granted)
                }
            } else {
                BalanceReminder.set(false)
            }
        }
        .alert("Couldn’t make the backup", isPresented: $backupError) {
            Button("OK", role: .cancel) {}
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
            if case let .success(url) = result { pendingImport = url }
        }
        .confirmationDialog("Replace everything with this backup?", isPresented: Binding(
            get: { pendingImport != nil }, set: { if !$0 { pendingImport = nil } }), titleVisibility: .visible) {
            Button("Replace with the backup", role: .destructive) { runImport() }
            Button("Cancel", role: .cancel) { pendingImport = nil }
        } message: {
            Text("Everything in Pocket Folio now is swapped for what’s in the file. Export a backup first if you might want today’s data back.")
        }
        .alert(importMessage ?? "", isPresented: Binding(
            get: { importMessage != nil }, set: { if !$0 { importMessage = nil } })) {
            Button("OK", role: .cancel) {}
        }
    }

    private func runImport() {
        guard let url = pendingImport else { return }
        pendingImport = nil
        do {
            let count = try Backup.restore(from: url, context: context)
            importMessage = "Backup imported: \(count == 1 ? "1 month" : "\(count) months") of data."
        } catch {
            importMessage = "That file couldn’t be read as a Pocket Folio backup. Nothing was changed."
        }
    }

    private func exportBackup() {
        do {
            backup = BackupLink(url: try Backup.write(context: context))
        } catch {
            backupError = true
        }
    }
}

struct ApplePaySetupView: View {
    var body: some View {
        List {
            Section {
                Text("When you pay with Apple Pay in a shop, a Shortcuts automation can send the store and amount to Pocket Folio. It shows up under “to sort” on the Month tab, or goes straight into its item if you’ve made a merchant rule.")
            }
            Section("Set it up once") {
                step(1, "Open the Shortcuts app, go to Automation and tap +.")
                step(2, "Choose Wallet (it may be called Transaction), pick your cards and choose Run Immediately.")
                step(3, "Tap New Blank Automation, then Add Action, and search for Pocket Folio. Choose Log Payment.")
                step(4, "Tap Amount, choose Shortcut Input, then Amount. Do the same for Merchant (Merchant) and Card (Card or Pass).")
                step(5, "Tap Done. Your next Apple Pay payment in a shop appears in Pocket Folio.")
            }
            Section {
                Text("Only payments where you tap your phone or watch in a shop trigger it. Online payments don’t, so add those by hand or sort them from your statement.")
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Apple Pay")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func step(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("\(number)")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(Color.pfAccent)
                .frame(width: 20)
            Text(text)
        }
    }
}

struct RulesView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \MerchantRule.merchantName) private var rules: [MerchantRule]

    var body: some View {
        List {
            if rules.isEmpty {
                Text("No rules yet. When you sort a payment, keep “Always put … in …” switched on and the next one from that store sorts itself.")
                    .foregroundStyle(.secondary)
            }
            ForEach(rules) { rule in
                HStack {
                    Text(rule.merchantName)
                    Image(systemName: "arrow.right").font(.caption).foregroundStyle(.secondary)
                    Text(rule.itemName).foregroundStyle(.secondary)
                }
            }
            .onDelete { offsets in
                for index in offsets { context.delete(rules[index]) }
                try? context.save()
            }
        }
        .navigationTitle("Merchant rules")
        .navigationBarTitleDisplayMode(.inline)
    }
}

