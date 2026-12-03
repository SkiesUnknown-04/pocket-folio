import Foundation

struct Suggestion: Identifiable {
    enum Tone { case watch, idea, good }
    enum Action {
        case raisePlan(planItemID: UUID, to: Double)
        case moveLeftovers(amount: Double)
        case addPlanItem(name: String, amount: Double)
    }

    let id = UUID()
    let tone: Tone
    let title: String
    let message: String
    var action: Action? = nil
    var actionTitle: String? = nil
}

/// Rule-based suggestions for a month. Every number comes straight from the month's data.
enum SuggestionEngine {
    static func suggestions(for month: BudgetMonth,
                            months: [BudgetMonth],
                            plan: [PlanItem],
                            incomePlan: Double,
                            unsortedCount: Int,
                            bufferWarnPercent: Double,
                            subscriptions: [SubscriptionItem] = []) -> [Suggestion] {
        var out: [Suggestion] = []

        let renewing = Subscriptions.upcoming(subscriptions, within: 7)
        if !renewing.isEmpty {
            let list = renewing.prefix(4).map {
                "\($0.name) (\(Money.aed($0.price)), \($0.nextRenewal.formatted(.dateTime.day().month(.abbreviated))))"
            }.joined(separator: ", ")
            let more = renewing.count > 4 ? " and \(renewing.count - 4) more" : ""
            out.append(Suggestion(tone: .idea, title: "Renewing this week",
                                  message: "\(list)\(more). Cancel any you don’t use before they renew."))
        }
        if let cyber = Subscriptions.planItem(in: plan) {
            let monthly = subscriptions.filter(\.isActive).reduce(0) { $0 + $1.monthlyCost }
            if monthly > cyber.amount + 0.5 {
                out.append(Suggestion(tone: .watch, title: "Subscriptions",
                                      message: "They cost \(Money.aed(monthly)) a month, \(Money.aed(monthly - cyber.amount)) more than the \(cyber.name) plan of \(Money.aed(cyber.amount))."))
            }
        }

        if unsortedCount > 0 {
            let noun = unsortedCount == 1 ? "payment still needs" : "payments still need"
            out.append(Suggestion(tone: .watch, title: "Payments to sort",
                                  message: "\(unsortedCount) \(noun) an item, so they aren’t counted yet."))
        }

        let unpaid = month.sortedItems.filter { $0.kind.role == .bill && !$0.isDone && $0.logged == 0 && $0.planned > 0 }
        if !unpaid.isEmpty {
            let names = unpaid.prefix(3).map(\.name).joined(separator: ", ")
            let more = unpaid.count > 3 ? " and \(unpaid.count - 3) more" : ""
            out.append(Suggestion(tone: .watch, title: "Bills not marked paid",
                                  message: "\(names)\(more)."))
        }

        for item in month.sortedItems where item.kind.isFlexible && item.planned > 0 && item.left < -0.5 {
            let limit = item.kind.isPocket ? item.cap : item.planned
            out.append(Suggestion(tone: .watch, title: item.name,
                                  message: "Went over by \(Money.aed(-item.left)): \(Money.aed(item.spent)) against \(Money.aed(limit))."))
        }

        // Averages over this month and up to two before it.
        let recent = Array(months.filter { $0.startDate <= month.startDate }
            .sorted { $0.startDate > $1.startDate }
            .prefix(3))
        if recent.count >= 2 {
            for p in plan where p.kind.isFlexible {
                let values = recent.compactMap { m in m.sortedItems.first(where: { $0.planItemID == p.uid })?.spent }
                guard values.count >= 2 else { continue }
                let average = values.reduce(0, +) / Double(values.count)
                if average > p.amount * 1.05 && average - p.amount >= 1 {
                    let target = (average / 50).rounded(.up) * 50
                    out.append(Suggestion(tone: .idea, title: p.name,
                                          message: "Averaged \(Money.aed(average)) over the last \(values.count) months against a plan of \(Money.aed(p.amount)).",
                                          action: .raisePlan(planItemID: p.uid, to: target),
                                          actionTitle: "Raise plan to \(Money.aed(target))"))
                }
            }
        }

        if month.carryIn < -0.5 {
            out.append(Suggestion(tone: .watch, title: "Started short",
                                  message: "This month started \(Money.aed(-month.carryIn)) short \(month.carryNote), so the buffer is that much smaller."))
        }

        let untrackedNow = BalanceEngine.untracked(in: month)
        if untrackedNow > 0.5 {
            out.append(Suggestion(tone: .watch, title: "Untracked spending",
                                  message: "\(Money.aed(untrackedNow)) went out this month without being logged (found by a balance check)."))
        }
        let untrackedMonths = recent.map { BalanceEngine.untracked(in: $0) }.filter { $0 > 0.5 }
        if untrackedMonths.count >= 2 && !plan.contains(where: { $0.name == "Other" }) {
            let average = untrackedMonths.reduce(0, +) / Double(untrackedMonths.count)
            let target = (average / 50).rounded(.up) * 50
            out.append(Suggestion(tone: .idea, title: "Plan for it",
                                  message: "Untracked spending showed up in \(untrackedMonths.count) of the last \(recent.count) months, about \(Money.aed(average)) each time. Plan it as an “Other” budget so it stops eating your buffer?",
                                  action: .addPlanItem(name: "Other", amount: target),
                                  actionTitle: "Add “Other” at \(Money.aed(target))"))
        }

        let totals = MonthTotals(month)
        if totals.leftovers >= 1 && month.movedToSavings == 0 {
            out.append(Suggestion(tone: .idea, title: "Leftovers",
                                  message: "\(Money.aed(totals.leftovers)) is left in your pockets and budgets. Move it to savings?",
                                  action: .moveLeftovers(amount: totals.leftovers),
                                  actionTitle: "Mark as moved to savings"))
        }

        let planOut = plan.reduce(0) { $0 + $1.amount }
        let buffer = incomePlan - planOut
        if incomePlan > 0 {
            if buffer < 0 {
                out.append(Suggestion(tone: .watch, title: "Plan is over income",
                                      message: "Your plan spends \(Money.aed(-buffer)) more than your income."))
            } else if buffer / incomePlan * 100 < bufferWarnPercent {
                out.append(Suggestion(tone: .watch, title: "Thin buffer",
                                      message: "Your plan leaves \(Money.aed(buffer)) (\(Money.percent(buffer, of: incomePlan))) as buffer, under your \(Int(bufferWarnPercent))% line."))
            }
        }

        if out.isEmpty {
            out.append(Suggestion(tone: .good, title: "On plan",
                                  message: "Nothing went over and your buffer is above your line."))
        }
        return out
    }
}
