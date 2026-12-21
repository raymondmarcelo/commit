import Foundation
import UserNotifications

@MainActor final class PlannerNotifications: NSObject, UNUserNotificationCenterDelegate {
    static let shared = PlannerNotifications()
    private let center = UNUserNotificationCenter.current()
    override init() { super.init(); center.delegate = self }
    func request() async throws -> Bool { try await center.requestAuthorization(options: [.alert, .sound]) }
    func clear() { center.removeAllPendingNotificationRequests() }
    func refresh(_ events: [ScheduleEvent]) {
        clear()
        for event in events.filter({ $0.start > .now }).sorted(by: { $0.start < $1.start }).prefix(48) {
            let content = UNMutableNotificationContent()
            content.title = event.title
            content.body = event.commitmentID == nil ? "Your scheduled block is beginning." : "Ready to focus? Open Commit and start your timer."
            content.sound = .default
            let components = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: event.start)
            center.add(UNNotificationRequest(identifier: event.id.uuidString, content: content, trigger: UNCalendarNotificationTrigger(dateMatching: components, repeats: false)))
        }
    }
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions { [.banner, .sound] }
}
