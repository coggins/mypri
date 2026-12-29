import Foundation

/// How close an item is to its due date, counted in calendar days (not
/// 24-hour periods), so "tomorrow" means the next calendar day no matter
/// what time it is now.
public enum DueStatus: Equatable, Sendable {
    /// More than `DueStatus.soonThreshold` days away.
    case upcoming(days: Int)
    /// Within `DueStatus.soonThreshold` days (but not today or tomorrow).
    case soon(days: Int)
    case tomorrow
    case today
    case overdue(days: Int)

    /// Items due within this many days count as "due soon", matching the
    /// earliest reminder (3 days before).
    public static let soonThreshold = 3

    public init(dueDate: Date, now: Date = Date(), calendar: Calendar = .current) {
        let days = DueStatus.daysUntil(dueDate, from: now, calendar: calendar)
        switch days {
        case ..<0: self = .overdue(days: -days)
        case 0: self = .today
        case 1: self = .tomorrow
        case 2...DueStatus.soonThreshold: self = .soon(days: days)
        default: self = .upcoming(days: days)
        }
    }

    /// Whole calendar days from `now`'s day to `date`'s day (negative if past).
    public static func daysUntil(_ date: Date, from now: Date, calendar: Calendar = .current) -> Int {
        let start = calendar.startOfDay(for: now)
        let end = calendar.startOfDay(for: date)
        return calendar.dateComponents([.day], from: start, to: end).day ?? 0
    }

    /// True when the due date is close enough (or past) to call out visually.
    public var needsAttention: Bool {
        if case .upcoming = self { return false }
        return true
    }

    /// Short label for a row's due chip.
    public func label(dueDate: Date) -> String {
        switch self {
        case .upcoming:
            return "Due \(dueDate.formatted(.dateTime.month(.abbreviated).day()))"
        case .soon(let days):
            return "Due in \(days) days"
        case .tomorrow:
            return "Due tomorrow"
        case .today:
            return "Due today"
        case .overdue(let days):
            return days == 1 ? "Overdue 1 day" : "Overdue \(days) days"
        }
    }
}

public extension PriorityItem {
    /// The item's due status, or nil when it has no due date.
    func dueStatus(now: Date = Date(), calendar: Calendar = .current) -> DueStatus? {
        guard let dueDate else { return nil }
        return DueStatus(dueDate: dueDate, now: now, calendar: calendar)
    }
}
