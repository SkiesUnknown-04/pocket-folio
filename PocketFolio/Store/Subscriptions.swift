import Foundation
import SwiftData
import UserNotifications

enum Subscriptions {
    /// The plan item subscriptions are paid from: the first one named Cyber or Subscriptions.
    static func isSubscriptionsName(_ name: String) -> Bool {
        name.localizedCaseInsensitiveContains("cyber") || name.localizedCaseInsensitiveContains("subscription")
    }

    static func planItem(in plan: [PlanItem]) -> PlanItem? {
        plan.first { isSubscriptionsName($0.name) }
    }

    /// Moves renewal dates that have passed on to the next one.
    static func rollForward(_ subscriptions: [SubscriptionItem], now: Date = Date()) {
        let cal = Budget.calendar
        let today = cal.startOfDay(for: now)
        for sub in subscriptions {
            var next = sub.nextRenewal
            var steps = 0
            while next < today && steps < 600 {
                next = cal.date(byAdding: sub.cycle.component, value: sub.cycle.step, to: next)
                    ?? next.addingTimeInterval(30 * 86_400)
                steps += 1
            }
            if next != sub.nextRenewal { sub.nextRenewal = next }
        }
    }

    /// Active subscriptions renewing within `days` days.
    static func upcoming(_ subscriptions: [SubscriptionItem], within days: Int, now: Date = Date()) -> [SubscriptionItem] {
        let cal = Budget.calendar
        let today = cal.startOfDay(for: now)
        guard let limit = cal.date(byAdding: .day, value: days + 1, to: today) else { return [] }
        return subscriptions
            .filter { $0.isActive && $0.nextRenewal >= today && $0.nextRenewal < limit }
            .sorted { $0.nextRenewal < $1.nextRenewal }
    }
}

/// Local notifications the day before each renewal, at 10:00.
enum RenewalReminders {
    private struct Entry {
        let id: String
        let name: String
        let price: Double
        let date: Date
    }

    static func requestPermission(_ done: @escaping (Bool) -> Void) {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { granted, _ in
            DispatchQueue.main.async { done(granted) }
        }
    }

    /// Replaces every scheduled renewal reminder. Pass `enabled: false` to remove them all.
    static func reschedule(_ subscriptions: [SubscriptionItem], enabled: Bool) {
        let entries = subscriptions.filter(\.isActive).map {
            Entry(id: "renewal-\($0.uid.uuidString)", name: $0.name, price: $0.price, date: $0.nextRenewal)
        }
        let center = UNUserNotificationCenter.current()
        center.getPendingNotificationRequests { requests in
            let old = requests.map(\.identifier).filter { $0.hasPrefix("renewal-") }
            center.removePendingNotificationRequests(withIdentifiers: old)
            guard enabled else { return }
            let cal = Budget.calendar
            for entry in entries {
                guard let dayBefore = cal.date(byAdding: .day, value: -1, to: entry.date) else { continue }
                var comps = cal.dateComponents([.year, .month, .day], from: dayBefore)
                comps.hour = 10
                comps.minute = 0
                guard let fire = cal.date(from: comps), fire > Date() else { continue }
                let content = UNMutableNotificationContent()
                content.title = "\(entry.name) renews tomorrow"
                content.body = "\(Money.aed(entry.price)) from Cyber. Still using it?"
                content.sound = .default
                let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
                center.add(UNNotificationRequest(identifier: entry.id, content: content, trigger: trigger))
            }
        }
    }
}
