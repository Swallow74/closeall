import Foundation
import UserNotifications

/// Single place that posts user notifications. Call on the main thread.
enum Notifier {
    private static var lastPosted: [String: Date] = [:]

    /// `cooldown`: minimum seconds between two notifications with the same id.
    static func post(id: String, title: String, body: String, cooldown: TimeInterval = 600) {
        guard AppSettings.shared.notificationsEnabled else { return }
        let now = Date()
        if let last = lastPosted[id], now.timeIntervalSince(last) < cooldown { return }
        lastPosted[id] = now

        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            guard granted else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.sound = .default
            center.add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
        }
    }
}
