import BackgroundTasks
import ReadCore
import SwiftUI
import UserNotifications

/// What the number on the app icon counts.
enum IconBadge: String, CaseIterable, Identifiable {
    case unread, today, five, off
    static let key = "badge"
    var id: String { rawValue }

    static var selected: IconBadge {
        UserDefaults.standard.string(forKey: key).flatMap(IconBadge.init) ?? .unread
    }

    var name: LocalizedStringKey {
        switch self {
        case .unread: "Alle ungelesenen"
        case .today: "Heute"
        case .five: "Deine 5"
        case .off: "Aus"
        }
    }

    func count(_ snapshot: ReadSnapshot, extra: [Int]) -> Int {
        switch self {
        case .unread: snapshot.selection(.unread).count
        case .today: snapshot.selection(.today).filter { !$0.read }.count
        case .five:
            { $0.total - $0.done }(snapshot.fiveProgress(extra: extra))
        case .off: 0
        }
    }

    /// iOS asks once. Without permission nothing is shown.
    static func show(_ count: Int) {
        Task {
            let center = UNUserNotificationCenter.current()
            if count > 0, await center.notificationSettings().authorizationStatus == .notDetermined {
                _ = try? await center.requestAuthorization(options: .badge)
            }
            try? await center.setBadgeCount(count)
        }
    }
}

enum BackgroundRefresh {
    static let identifier = Bundle.main.bundleIdentifier! + ".refresh"

    /// iOS decides when, depending on use and battery.
    static func schedule() {
        guard IconBadge.selected != .off else {
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: identifier)
            return
        }
        let request = BGAppRefreshTaskRequest(identifier: identifier)
        request.earliestBeginDate = .now.addingTimeInterval(30 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }
}
