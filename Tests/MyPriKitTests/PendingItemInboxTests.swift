import XCTest
@testable import MyPriKit

private final class FakeIO: PriorityStoreIO {
    var data: Data?
    var canRead = true
    var canWrite = true
    var writeCount = 0

    init(_ items: [PriorityItem]) { data = PriorityStore.encode(items) }

    func read() -> Data? { canRead ? data : nil }
    func write(_ newData: Data) {
        writeCount += 1
        if canWrite { data = newData }
    }
    var items: [PriorityItem] { data.flatMap(PriorityStore.decode) ?? [] }
}

final class PendingItemInboxTests: XCTestCase {
    private var defaults: UserDefaults!
    private let suite = "PendingItemInboxTests"

    override func setUp() {
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
    }

    func testFlushAddsToTopOfTierAndKeepsExistingItems() {
        let existing = PriorityItem(title: "Existing", order: 5)
        let io = FakeIO([existing])
        let inbox = PendingItemInbox(defaults: defaults)
        inbox.add(PriorityItem(title: "  Call the dentist "))

        XCTAssertTrue(inbox.flush(to: io))
        XCTAssertEqual(io.items.sorted { $0.order < $1.order }.map(\.title), ["Call the dentist", "Existing"])
        XCTAssertTrue(inbox.items.isEmpty)
    }

    /// The important one: an unreadable file must never be overwritten.
    func testUnreadableFileIsNotWrittenAndItemKeepsWaiting() {
        let io = FakeIO([PriorityItem(title: "Existing")])
        io.canRead = false
        PendingItemInbox(defaults: defaults).add(PriorityItem(title: "Later"))

        // A fresh instance, as after the app is relaunched.
        let inbox = PendingItemInbox(defaults: defaults)
        XCTAssertFalse(inbox.flush(to: io))
        XCTAssertEqual(io.writeCount, 0)
        XCTAssertEqual(inbox.items.map(\.title), ["Later"])

        io.canRead = true
        XCTAssertTrue(inbox.flush(to: io))
        XCTAssertEqual(Set(io.items.map(\.title)), ["Existing", "Later"])
    }

    func testCorruptFileIsNotWritten() {
        let io = FakeIO([])
        io.data = Data("not json".utf8)
        let inbox = PendingItemInbox(defaults: defaults)
        inbox.add(PriorityItem(title: "Keep me"))
        XCTAssertFalse(inbox.flush(to: io))
        XCTAssertEqual(io.writeCount, 0)
        XCTAssertEqual(inbox.items.count, 1)
    }

    func testFailedWriteKeepsItemWaitingAndRetryDoesNotDuplicate() {
        let io = FakeIO([])
        io.canWrite = false
        let inbox = PendingItemInbox(defaults: defaults)
        inbox.add(PriorityItem(title: "Once"))
        XCTAssertFalse(inbox.flush(to: io))

        io.canWrite = true
        XCTAssertTrue(inbox.flush(to: io))
        XCTAssertTrue(inbox.flush(to: io))
        XCTAssertEqual(io.items.map(\.title), ["Once"])
    }
}
