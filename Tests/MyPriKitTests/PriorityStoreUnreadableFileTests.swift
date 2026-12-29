import XCTest
@testable import MyPriKit

private final class FlakyIO: PriorityStoreIO {
    var data: Data?
    var canRead = true
    var canCreateFile = false
    var writeCount = 0

    init(_ items: [PriorityItem]?) { data = items.flatMap(PriorityStore.encode) }

    func read() -> Data? { canRead ? data : nil }
    func write(_ newData: Data) {
        writeCount += 1
        data = newData
    }
    var titles: Set<String> { Set((data.flatMap(PriorityStore.decode) ?? []).map(\.title)) }
}

final class PriorityStoreUnreadableFileTests: XCTestCase {
    /// The dangerous case: unreadable at launch, so the list looks empty,
    /// then the user adds something.
    func testFileUnreadableAtLaunchIsNotOverwritten() {
        let io = FlakyIO([PriorityItem(title: "Existing")])
        io.canRead = false
        let store = PriorityStore(io: io)
        XCTAssertTrue(store.items.isEmpty)
        XCTAssertTrue(store.isFileUnavailable)

        store.addItem(title: "New")
        store.saveNow()
        XCTAssertEqual(io.writeCount, 0)
        XCTAssertTrue(store.hasUnsavedChanges)

        io.canRead = true
        store.refresh()
        XCTAssertEqual(io.titles, ["Existing", "New"])
        XCTAssertEqual(Set(store.items.map(\.title)), ["Existing", "New"])
        XCTAssertFalse(store.isFileUnavailable)
        XCTAssertFalse(store.hasUnsavedChanges)
    }

    func testCorruptFileIsNotOverwritten() {
        let io = FlakyIO(nil)
        io.data = Data("not json".utf8)
        let store = PriorityStore(io: io)
        store.addItem(title: "New")
        store.saveNow()
        XCTAssertEqual(io.data, Data("not json".utf8))
        XCTAssertTrue(store.hasUnsavedChanges)
    }

    func testNewFileIsCreated() {
        let io = FlakyIO(nil)
        io.canCreateFile = true
        let store = PriorityStore(io: io)
        XCTAssertFalse(store.isFileUnavailable)
        store.addItem(title: "First")
        store.saveNow()
        XCTAssertEqual(io.titles, ["First"])
    }

    func testRefreshWithoutChangesDoesNotWrite() {
        let io = FlakyIO([PriorityItem(title: "Existing")])
        io.canRead = false
        let store = PriorityStore(io: io)
        io.canRead = true
        store.refresh()
        XCTAssertEqual(store.items.map(\.title), ["Existing"])
        XCTAssertEqual(io.writeCount, 0)
    }

    func testLocalFileCanOnlyBeCreatedInAnExistingFolder() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let io = LocalFileIO(url: folder.appendingPathComponent("priorities.json"))
        XCTAssertFalse(io.canCreateFile, "missing folder, such as a cloud drive that isn't running")

        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        XCTAssertTrue(io.canCreateFile)

        io.write(Data("[]".utf8))
        XCTAssertFalse(io.canCreateFile)
    }
}
