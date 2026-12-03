import AppIntents
import SwiftData

/// Used by a Shortcuts automation (Wallet / Transaction trigger) to log tap-to-pay payments.
/// Note: App Store Connect rejects intent titles and descriptions that contain the word "Apple".
struct LogPaymentIntent: AppIntent {
    static var title: LocalizedStringResource = "Log Payment"
    static var description = IntentDescription(
        "Adds a payment to Pocket Folio. Use it in a Shortcuts automation that runs when you pay with your phone or watch in a shop.")
    static var openAppWhenRun: Bool = false

    @Parameter(title: "Amount")
    var amount: Double

    @Parameter(title: "Merchant")
    var merchant: String

    @Parameter(title: "Card")
    var card: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Log \(\.$amount) at \(\.$merchant)") {
            \.$card
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        let context = PocketStore.container.mainContext
        // A bank alert for the same purchase may already have logged it.
        Budget.logPayment(amount: amount, merchant: merchant, card: card ?? "",
                          date: Date(), source: "applePay", context: context,
                          duplicateWindow: 15 * 60)
        return .result()
    }
}

/// Used by a Shortcuts automation on the bank app's notifications (or SMS).
/// Reads the amount and store from the alert; the alert text itself isn't kept.
struct LogBankAlertIntent: AppIntent {
    static var title: LocalizedStringResource = "Log Bank Alert"
    static var description = IntentDescription(
        "Reads the amount and store from a bank payment alert and adds it to Pocket Folio. Only the amount, store and time are kept.")
    static var openAppWhenRun: Bool = false

    @Parameter(title: "Alert text")
    var text: String

    static var parameterSummary: some ParameterSummary {
        Summary("Log the payment in \(\.$text)")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        guard UserDefaults.standard.bool(forKey: Prefs.bankAlertsKey) else { return .result() }
        let context = PocketStore.container.mainContext
        if let salary = BankAlertParser.salary(in: text) {
            Budget.markIncomeReceived(amount: salary, date: Date(), context: context)
            // Time for payday: say how many transfers are waiting.
            let month = Budget.ensureCurrentMonth(context)
            let due = Payday.due(in: month)
            let name = due.first.flatMap { Payday.income(for: $0, in: month)?.name } ?? "Your salary"
            Payday.notifyArrived(incomeName: name, count: due.count)
            return .result()
        }
        guard let payment = BankAlertParser.parse(text) else { return .result() }
        // The Wallet automation may already have logged the same purchase.
        // The card's last 4 digits send it to its pocket.
        Budget.logPayment(amount: payment.amount, merchant: payment.merchant, card: payment.card,
                          date: Date(), source: "bankAlert", context: context,
                          duplicateWindow: 15 * 60, note: payment.note)
        return .result()
    }
}

struct PocketFolioShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: LogPaymentIntent(),
                    phrases: ["Log a payment in \(.applicationName)"],
                    shortTitle: "Log Payment",
                    systemImageName: "creditcard")
    }
}
