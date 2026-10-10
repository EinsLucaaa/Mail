import Foundation
import UserNotifications
import MailCore
actor NotificationService {
    static let shared = NotificationService()
    func requestPermission() async throws { _ = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) }
    func notify(messages: [MailMessage], account: Account) async {
        guard UserDefaults.standard.bool(forKey: "notificationsEnabled"), account.notifications else { return }
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        guard settings.authorizationStatus == .authorized else { return }
        for message in messages.prefix(5) {
            let content = UNMutableNotificationContent(); content.title = message.sender
            content.body = UserDefaults.standard.bool(forKey: "notificationPreview") ? message.subject : String(localized: "New message")
            content.userInfo = ["messageID": message.id]; content.sound = .default
            try? await center.add(UNNotificationRequest(identifier: message.id, content: content, trigger: nil))
        }
    }
}
