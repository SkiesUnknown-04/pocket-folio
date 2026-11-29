import AppIntents
import SwiftData

/// Used by a Shortcuts automation (Wallet / Transaction trigger) to log Apple Pay payments.
struct LogPaymentIntent: AppIntent {
    static var title: LocalizedStringResource = "Log Payment"
    static var description = IntentDescription(
        "Adds a payment to Pocket Folio. Use it in a Shortcuts automation that runs when you pay with Apple Pay.")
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
        Budget.logPayment(amount: amount, merchant: merchant, card: card ?? "",
                          date: Date(), source: "applePay", context: context)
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
