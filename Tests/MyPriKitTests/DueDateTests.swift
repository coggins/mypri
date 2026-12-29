import XCTest
@testable import MyPriKit

final class DueDateTests: XCTestCase {
    private var calendar: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/New_York")!
        return cal
    }()

    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12, _ min: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    // MARK: - DueStatus

    func testStatusCountsCalendarDaysNotHours() {
        // 11 PM tonight to noon tomorrow is only 13 hours, but it's tomorrow.
        let now = date(2026, 12, 3, 23)
        XCTAssertEqual(DueStatus(dueDate: date(2026, 12, 4), now: now, calendar: calendar), .tomorrow)
    }

    func testStatusBuckets() {
        let now = date(2026, 12, 3, 8)
        XCTAssertEqual(DueStatus(dueDate: date(2026, 12, 2), now: now, calendar: calendar), .overdue(days: 1))
        XCTAssertEqual(DueStatus(dueDate: date(2026, 12, 3), now: now, calendar: calendar), .today)
        XCTAssertEqual(DueStatus(dueDate: date(2026, 12, 4), now: now, calendar: calendar), .tomorrow)
        XCTAssertEqual(DueStatus(dueDate: date(2026, 12, 5), now: now, calendar: calendar), .soon(days: 2))
        XCTAssertEqual(DueStatus(dueDate: date(2026, 12, 6), now: now, calendar: calendar), .soon(days: 3))
        XCTAssertEqual(DueStatus(dueDate: date(2026, 12, 7), now: now, calendar: calendar), .upcoming(days: 4))
    }

    func testOnlyUpcomingSkipsAttention() {
        XCTAssertFalse(DueStatus.upcoming(days: 10).needsAttention)
        XCTAssertTrue(DueStatus.soon(days: 3).needsAttention)
        XCTAssertTrue(DueStatus.tomorrow.needsAttention)
        XCTAssertTrue(DueStatus.today.needsAttention)
        XCTAssertTrue(DueStatus.overdue(days: 2).needsAttention)
    }

    func testNormalizedDueDateIsLocalNoon() {
        let normalized = PriorityItem.normalizedDueDate(date(2026, 12, 10, 0, 5), calendar: calendar)
        XCTAssertEqual(normalized, date(2026, 12, 10, 12))
    }

    func testDueDateFromSpokenComponents() {
        let now = date(2026, 12, 14, 9) // a Monday
        func due(_ c: DateComponents) -> Date? { PriorityItem.dueDate(from: c, now: now, calendar: calendar) }

        XCTAssertEqual(due(DateComponents(year: 2026, month: 12, day: 18, hour: 17)), date(2026, 12, 18))
        XCTAssertEqual(due(DateComponents(month: 3, day: 3)), date(2027, 3, 3))
        XCTAssertEqual(due(DateComponents(weekday: 6)), date(2026, 12, 18))
        XCTAssertEqual(due(DateComponents(weekday: 2)), date(2026, 12, 14))
        XCTAssertEqual(due(DateComponents(hour: 17)), date(2026, 12, 14))
        XCTAssertNil(due(DateComponents()))
    }

    // MARK: - Reminder planning

    func testPlansThreeRemindersAtNineAM() {
        let item = PriorityItem(title: "Ship it", dueDate: date(2026, 12, 20))
        let reminders = DueDateNotifier.plannedReminders(for: [item], now: date(2026, 12, 3), calendar: calendar)

        XCTAssertEqual(reminders.map(\.daysBefore), [3, 1, 0])
        XCTAssertEqual(reminders.map(\.fireDate), [
            date(2026, 12, 17, 9),
            date(2026, 12, 19, 9),
            date(2026, 12, 20, 9),
        ])
        XCTAssertEqual(reminders.map(\.title), [
            "Due in 3 days: Ship it",
            "Due tomorrow: Ship it",
            "Due today: Ship it",
        ])
    }

    func testSkipsRemindersWhoseTimeHasPassed() {
        // Due in 2 days at 10 AM: the 3-day reminder is already gone.
        let item = PriorityItem(title: "Soon", dueDate: date(2026, 12, 5))
        let reminders = DueDateNotifier.plannedReminders(for: [item], now: date(2026, 12, 3, 10), calendar: calendar)
        XCTAssertEqual(reminders.map(\.daysBefore), [1, 0])
    }

    func testSameDayReminderStillFiresBeforeNineAM() {
        let item = PriorityItem(title: "Today", dueDate: date(2026, 12, 3))
        let early = DueDateNotifier.plannedReminders(for: [item], now: date(2026, 12, 3, 7), calendar: calendar)
        XCTAssertEqual(early.map(\.daysBefore), [0])

        let late = DueDateNotifier.plannedReminders(for: [item], now: date(2026, 12, 3, 10), calendar: calendar)
        XCTAssertTrue(late.isEmpty)
    }

    func testNoRemindersForClosedDeletedOrUndatedItems() {
        let now = date(2026, 12, 3)
        let due = date(2026, 12, 20)
        let items = [
            PriorityItem(title: "No date"),
            PriorityItem(title: "Closed", closedAt: now, dueDate: due),
            PriorityItem(title: "Deleted", deletedAt: now, dueDate: due),
        ]
        XCTAssertTrue(DueDateNotifier.plannedReminders(for: items, now: now, calendar: calendar).isEmpty)
    }

    func testRemindersAreSoonestFirstAndCapped() {
        let now = date(2026, 12, 3)
        let items = (0..<30).map { offset in
            PriorityItem(title: "Item \(offset)", dueDate: date(2026, 12, 10).addingTimeInterval(Double(29 - offset) * 86_400))
        }
        let reminders = DueDateNotifier.plannedReminders(for: items, now: now, calendar: calendar)

        XCTAssertEqual(reminders.count, DueDateNotifier.maxPending)
        XCTAssertEqual(reminders.map(\.fireDate), reminders.map(\.fireDate).sorted())
        XCTAssertEqual(reminders.first?.fireDate, date(2026, 12, 7, 9))
    }

    func testReminderIdentifiersAreUniquePerItemAndOffset() {
        let item = PriorityItem(title: "Ship it", dueDate: date(2026, 12, 20))
        let ids = DueDateNotifier.plannedReminders(for: [item], now: date(2026, 12, 3), calendar: calendar).map(\.identifier)
        XCTAssertEqual(Set(ids).count, 3)
        XCTAssertTrue(ids.allSatisfy { $0.hasPrefix("mypri.due.\(item.id.uuidString).") })
    }

    // MARK: - Persistence

    func testDueDateRoundTripsAndOlderFilesStillLoad() throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        let item = PriorityItem(title: "Dated", dueDate: date(2026, 12, 20))
        let roundTripped = try decoder.decode(PriorityItem.self, from: encoder.encode(item))
        XCTAssertEqual(roundTripped.dueDate, item.dueDate)

        let legacy = """
        {"id":"\(UUID().uuidString)","title":"Old","assignees":[],"notes":"","links":[],
         "priority":2,"createdAt":"2026-01-01T00:00:00Z","updatedAt":"2026-01-01T00:00:00Z"}
        """
        let decoded = try decoder.decode(PriorityItem.self, from: Data(legacy.utf8))
        XCTAssertNil(decoded.dueDate)
    }
}
