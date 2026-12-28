import AppKit
import TroublemakerReport
import UserNotifications

@MainActor final class Outcome: NSObject, UNUserNotificationCenterDelegate {
    private let center = UNUserNotificationCenter.current()

    func start() {
        center.delegate = self
        Task { _ = try? await center.requestAuthorization(options: [.alert, .sound]) }
    }

    func show(_ outcome: Sender.Outcome, id: UUID) async {
        let content = UNMutableNotificationContent()
        switch outcome {
        case .created(let url):
            content.title = "Issue создан"
            content.body = url.absoluteString
            content.userInfo = ["url": url.absoluteString]
        case .failed(let text):
            content.title = "Ошибка обработки репорта"
            content.body = text
        case .unknown:
            content.title = "Репорт принят, результат неизвестен"
        }
        try? await center.add(UNNotificationRequest(identifier: id.uuidString, content: content, trigger: nil))
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        guard let text = response.notification.request.content.userInfo["url"] as? String, let url = URL(string: text) else { return }
        await MainActor.run { _ = NSWorkspace.shared.open(url) }
    }
}
