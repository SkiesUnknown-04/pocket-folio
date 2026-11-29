import SwiftUI
import SwiftData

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
    @Query private var rules: [MerchantRule]
    @Query private var subscriptions: [SubscriptionItem]
    @State private var backup: BackupLink?
    @State private var backupError = false

    var body: some View {
        Form {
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
                    RulesView()
                } label: {
                    LabeledContent("Merchant rules", value: "\(rules.count)")
                }
                NavigationLink {
                    SubscriptionsScreen()
                } label: {
                    LabeledContent("Subscriptions in Cyber", value: "\(subscriptions.filter(\.isActive).count)")
                }
            }

            Section {
                Stepper(value: $bufferWarn, in: 1...30, step: 1) {
                    Text("Warn when buffer is under \(Int(bufferWarn))%")
                }
                Toggle("Written monthly review", isOn: $writtenReview)
                    .disabled(!MonthWriter.isAvailable)
                Toggle("Sunday balance check reminder", isOn: $balanceReminder)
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
            } header: {
                Text("Privacy and data")
            } footer: {
                Text("No bank login. Your budget stays on this iPhone and in its iCloud backup. The backup file has all your months, payments and plan.")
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

/// Everything in the app as a JSON file you can keep.
enum Backup {
    struct Payment: Codable {
        var amount: Double
        var merchant: String
        var note: String
        var date: Date
        var source: String
    }

    struct Item: Codable {
        var name: String
        var group: String
        var kind: String
        var amount: Double
        var done: Bool?
        var payments: [Payment]?
    }

    struct Income: Codable {
        var name: String
        var amount: Double
        var day: Int
        var received: Bool?
    }

    struct Month: Codable {
        var title: String
        var start: Date
        var end: Date
        var closed: Bool
        var items: [Item]
        var incomes: [Income]
    }

    struct File: Codable {
        var app = "Pocket Folio"
        var exportedAt: Date
        var plan: [Item]
        var incomes: [Income]
        var months: [Month]
        var unsortedPayments: [Payment]
    }

    static func payment(_ e: Expense) -> Payment {
        Payment(amount: e.amount, merchant: e.merchant, note: e.note, date: e.date, source: e.sourceRaw)
    }

    static func write(context: ModelContext) throws -> URL {
        let plan = Budget.planItems(context).map {
            Item(name: $0.name, group: $0.groupRaw, kind: $0.kindRaw, amount: $0.amount, done: nil, payments: nil)
        }
        let incomes = Budget.incomeSources(context).map {
            Income(name: $0.name, amount: $0.amount, day: $0.expectedDay, received: nil)
        }
        let months = Budget.allMonths(context).map { m in
            Month(title: Budget.title(for: m), start: m.startDate, end: m.endDate, closed: m.isClosed,
                  items: m.sortedItems.map { i in
                      Item(name: i.name, group: i.groupRaw, kind: i.kindRaw, amount: i.planned,
                           done: i.isDone, payments: i.sortedExpenses.map(payment))
                  },
                  incomes: m.sortedIncomes.map { Income(name: $0.name, amount: $0.amount, day: $0.expectedDay, received: $0.received) })
        }
        let all = (try? context.fetch(FetchDescriptor<Expense>())) ?? []
        let file = File(exportedAt: Date(), plan: plan, incomes: incomes, months: months,
                        unsortedPayments: all.filter { $0.item == nil }.map(payment))

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(file)
        let stamp = Date().formatted(.iso8601.year().month().day())
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Pocket Folio backup \(stamp).json")
        try data.write(to: url, options: .atomic)
        return url
    }
}
