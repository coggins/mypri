import Foundation

/// Holds items added outside the app's UI (by Siri) until they're safely in
/// the shared data file.
///
/// Siri can run while the phone is locked or offline, when the Google Drive
/// file may not be readable. So a new item is first saved here, on the
/// device, and only removed once it's confirmed to be in the shared file.
/// If the file can't be read, nothing is written to it: writing without
/// first reading would replace the whole list with just the new item.
public final class PendingItemInbox: @unchecked Sendable {
    public static let shared = PendingItemInbox()

    private let defaults: UserDefaults
    private let key = "MyPri.pendingItems"
    /// Guards the saved list. Held only briefly, never during file access.
    private let listLock = NSLock()

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public var items: [PriorityItem] {
        listLock.lock()
        defer { listLock.unlock() }
        return load()
    }

    /// Saves `item` on the device, tidying its title.
    @discardableResult
    public func add(_ item: PriorityItem) -> PriorityItem {
        var item = item
        item.title = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
        listLock.lock()
        defer { listLock.unlock() }
        save(load() + [item])
        return item
    }

    /// Moves waiting items into the shared file. Blocks on file access, so
    /// call it off the main thread. Returns true if nothing is left waiting.
    @discardableResult
    public func flush(to io: PriorityStoreIO) -> Bool {
        PriorityStore.fileLock.lock()
        defer { PriorityStore.fileLock.unlock() }

        let pending = items
        guard !pending.isEmpty else { return true }
        guard let data = io.read(), var list = PriorityStore.decode(data) else { return false }

        let existing = Set(list.map(\.id))
        for var item in pending where !existing.contains(item.id) {
            // Top of its tier, the same as items added in the app.
            let top = list.filter { $0.priority == item.priority && !$0.isDeleted }.map(\.order).min()
            item.order = (top ?? 0) - 1
            list.append(item)
        }
        if list.count > existing.count {
            guard let updated = PriorityStore.encode(list) else { return false }
            io.write(updated)
        }

        // Writes don't report failure, so read back before letting go.
        guard let check = io.read(), let written = PriorityStore.decode(check) else { return false }
        let saved = Set(written.map(\.id))
        listLock.lock()
        defer { listLock.unlock() }
        let remaining = load().filter { !saved.contains($0.id) }
        save(remaining)
        return remaining.isEmpty
    }

    private func load() -> [PriorityItem] {
        defaults.data(forKey: key).flatMap(PriorityStore.decode) ?? []
    }

    private func save(_ items: [PriorityItem]) {
        if items.isEmpty {
            defaults.removeObject(forKey: key)
        } else if let data = PriorityStore.encode(items) {
            defaults.set(data, forKey: key)
        }
    }
}
