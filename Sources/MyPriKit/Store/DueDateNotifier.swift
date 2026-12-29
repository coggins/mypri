import Foundation
import Combine
import UserNotifications

/// One local notification to schedule for an item's due date.
public struct DueReminder: Equatable, Sendable {
    public var itemId: UUID
    /// Days before the due date: 3, 1 or 0.
    public var daysBefore: Int
    public var fireDate: Date
    public var title: String
    public var body: String

    public var identifier: String {
        "\(DueDateNotifier.identifierPrefix)\(itemId.uuidString).\(daysBefore)"
    }
}

/// Keeps local notifications in step with the items' due dates: a reminder
/// 3 days before, the day before, and on the day, at 9 AM local time.
///
/// Every time the items change it removes all of its own pending reminders
/// and schedules them fresh from the current list. That one rule covers
/// every case: new or moved due dates, removed due dates, and items that
/// were closed, deleted or edited on another device.
public final class DueDateNotifier: NSObject {
    public static let shared = DueDateNotifier()

    static let identifierPrefix = "mypri.due."
    public static let reminderDaysBefore = [3, 1, 0]
    public static let reminderHour = 9
    /// iOS keeps at most 64 pending local notifications per app; stay under it.
    static let maxPending = 60

    private var cancellables: Set<AnyCancellable> = []
    private var authorizationRequested = false

    /// UNUserNotificationCenter crashes in a process with no app bundle
    /// (e.g. `swift run`), so notifications only work from a built .app.
    private var center: UNUserNotificationCenter? {
        guard Bundle.main.bundleIdentifier != nil, Bundle.main.bundleURL.pathExtension == "app" else {
            return nil
        }
        return UNUserNotificationCenter.current()
    }

    /// Starts watching `store`. Call it again with a new store to switch
    /// over (e.g. after picking a different data file).
    public func attach(to store: PriorityStore) {
        cancellables.removeAll()
        center?.delegate = self

        store.$items
            .debounce(for: .seconds(1), scheduler: DispatchQueue.main)
            .sink { [weak self] items in self?.reschedule(for: items) }
            .store(in: &cancellables)

        // At midnight, recompute the rows' "due in N days" chips and
        // reschedule (which drops reminders whose time has passed).
        NotificationCenter.default.publisher(for: .NSCalendarDayChanged)
            .receive(on: DispatchQueue.main)
            .sink { [weak self, weak store] _ in
                guard let store else { return }
                store.objectWillChange.send()
                self?.reschedule(for: store.items)
            }
            .store(in: &cancellables)
    }

    /// Stops watching and cancels every pending reminder (e.g. when the
    /// iOS app disconnects from its data file).
    public func detach() {
        cancellables.removeAll()
        reschedule(for: [])
    }

    public func reschedule(for items: [PriorityItem]) {
        guard let center else { return }
        let reminders = Self.plannedReminders(for: items)

        center.getPendingNotificationRequests { [weak self] pending in
            let ours = pending.map(\.identifier).filter { $0.hasPrefix(Self.identifierPrefix) }
            center.removePendingNotificationRequests(withIdentifiers: ours)

            guard !reminders.isEmpty else { return }
            self?.requestAuthorizationIfNeeded(center) {
                for reminder in reminders {
                    center.add(Self.request(for: reminder))
                }
            }
        }
    }

    private func requestAuthorizationIfNeeded(_ center: UNUserNotificationCenter, then schedule: @escaping () -> Void) {
        center.getNotificationSettings { [weak self] settings in
            switch settings.authorizationStatus {
            case .authorized, .provisional, .ephemeral:
                schedule()
            case .notDetermined:
                guard let self, !self.authorizationRequested else { return }
                self.authorizationRequested = true
                center.requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
                    if granted { schedule() }
                }
            default:
                break
            }
        }
    }

    private static func request(for reminder: DueReminder) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = reminder.title
        content.body = reminder.body
        content.sound = .default
        content.threadIdentifier = reminder.itemId.uuidString
        content.userInfo = ["itemId": reminder.itemId.uuidString]

        let components = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: reminder.fireDate)
        let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
        return UNNotificationRequest(identifier: reminder.identifier, content: content, trigger: trigger)
    }

    /// The reminders that should be pending right now: for every open,
    /// non-deleted item with a due date, each of its 3-day / 1-day / same-day
    /// reminders whose 9 AM time is still in the future, soonest first.
    public static func plannedReminders(
        for items: [PriorityItem],
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> [DueReminder] {
        var reminders: [DueReminder] = []
        for item in items where !item.isDeleted && !item.isClosed {
            guard let dueDate = item.dueDate else { continue }
            let dueDay = calendar.startOfDay(for: dueDate)
            let title = item.title.isEmpty ? "Untitled" : item.title

            for daysBefore in reminderDaysBefore {
                guard
                    let day = calendar.date(byAdding: .day, value: -daysBefore, to: dueDay),
                    let fireDate = calendar.date(bySettingHour: reminderHour, minute: 0, second: 0, of: day),
                    fireDate > now
                else { continue }

                let heading: String
                switch daysBefore {
                case 0: heading = "Due today"
                case 1: heading = "Due tomorrow"
                default: heading = "Due in \(daysBefore) days"
                }
                let dateText = dueDate.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())
                reminders.append(DueReminder(
                    itemId: item.id,
                    daysBefore: daysBefore,
                    fireDate: fireDate,
                    title: "\(heading): \(title)",
                    body: "\(item.priority.label) · due \(dateText)"
                ))
            }
        }
        reminders.sort { $0.fireDate < $1.fireDate }
        return Array(reminders.prefix(maxPending))
    }
}

extension DueDateNotifier: UNUserNotificationCenterDelegate {
    /// Show reminders even while the app is in front, since the Mac app is
    /// usually open all day.
    public func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list, .sound])
    }
}
