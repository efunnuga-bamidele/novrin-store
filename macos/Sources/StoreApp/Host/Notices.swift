import StoreCore
import UserNotifications

/// Tells about updates while the window is not in front. Clicking a notice opens the Installed page.
@MainActor final class Notices: NSObject, UNUserNotificationCenterDelegate {
    private let open: () -> Void
    /// What was already said, so that a check every six hours does not say it again.
    private var told: Set<String> = []
    init(open: @escaping () -> Void) {
        self.open = open
        super.init()
        UNUserNotificationCenter.current().delegate = self
    }

    static func texts(_ report: UpdateReport, told: inout Set<String>) -> [(title: String, body: String)] {
        var all: [(String, String)] = []
        let names = { (items: [UpdateReport.Item]) in items.map { "\($0.name) \($0.version)" }.joined(separator: ", ") }
        if !report.updated.isEmpty { all.append((report.updated.count == 1 ? "\(report.updated[0].name) updated" : "\(report.updated.count) apps updated", names(report.updated))) }
        let new = report.waiting.filter { told.insert("\($0.id) \($0.version)").inserted }
        if !new.isEmpty { all.append((new.count == 1 ? "Update available: \(new[0].name)" : "\(new.count) updates available", names(new))) }
        if let store = report.store, told.insert("store \(store)").inserted { all.append(("Novrin Store update", "Version \(store) is ready to install.")) }
        return all
    }
    /// macOS asks for permission at the first one.
    func show(_ report: UpdateReport) async {
        let texts = Self.texts(report, told: &told), center = UNUserNotificationCenter.current()
        guard !texts.isEmpty, (try? await center.requestAuthorization(options: [.alert])) == true else { return }
        for text in texts {
            let content = UNMutableNotificationContent()
            content.title = text.title; content.body = text.body
            try? await center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
        }
    }
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler done: @escaping () -> Void) {
        Task { @MainActor in open() }
        done()
    }
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void) { done([.banner, .list]) }
}
