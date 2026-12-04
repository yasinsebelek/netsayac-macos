import Foundation
import UserNotifications

/// Sends purely local macOS notifications for quota thresholds and auto-generated monthly CSV reports.
final class NotificationService: @unchecked Sendable {
    private let isAvailable: Bool

    init() {
        // UNUserNotificationCenter requires a proper .app bundle with a bundle identifier.
        self.isAvailable = Bundle.main.bundleIdentifier != nil && Bundle.main.bundleURL.pathExtension == "app"
    }

    func requestPermissionIfNeeded() {
        guard isAvailable else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    func send(title: String, body: String, identifier: String) {
        guard isAvailable else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default

        let request = UNNotificationRequest(identifier: identifier, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }
}
