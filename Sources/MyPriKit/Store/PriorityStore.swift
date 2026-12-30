import Foundation
import Combine
import SwiftUI

/// Cross-platform priority list + JSON persistence. Actual byte I/O is
/// delegated to a `PriorityStoreIO`, so the same store, mutation logic, and
/// SwiftUI views work identically on macOS and iOS.
public final class PriorityStore: ObservableObject {
    @Published public var items: [PriorityItem] = []

    /// True while the data file can't be read. Nothing is written to it
    /// until it can be, and the store keeps trying.
    @Published public private(set) var isFileUnavailable = false
    /// True while there are changes that couldn't be saved for that reason.
    @Published public private(set) var hasUnsavedChanges = false

    static let retryInterval: TimeInterval = 15
    private var retryWorkItem: DispatchWorkItem?

    /// Held for a whole read-merge-write of the data file, so a save here
    /// and a `PendingItemInbox` flush can't overwrite each other's changes.
    static let fileLock = NSLock()

    private var io: PriorityStoreIO
    private var saveWorkItem: DispatchWorkItem?

    public init(io: PriorityStoreIO) {
        self.io = io
        load()
    }

    /// Every distinct assignee name used across all (non-deleted) items,
    /// sorted alphabetically — powers the "Assigned To" autocomplete in
    /// `DetailView`.
    public var allAssigneeNames: [String] {
        Array(Set(items.filter { !$0.isDeleted }.flatMap(\.assignees))).sorted()
    }

    /// Points the store at a new backing file, optionally reloading its
    /// contents (pass `reload: false` right after writing a brand-new file
    /// so an empty read doesn't wipe out what was just written).
    public func setIO(_ newIO: PriorityStoreIO, reload: Bool = true) {
        io = newIO
        hasUnsavedChanges = false
        setFileUnavailable(false)
        if reload {
            load()
        }
    }

    public func load() {
        guard let decoded = readFile() else {
            items = []
            return
        }
        items = decoded
    }

    /// The items in the file, or nil if there aren't any to be had. Also
    /// updates `isFileUnavailable`.
    private func readFile() -> [PriorityItem]? {
        let onDisk = io.read().flatMap(Self.decode)
        setFileUnavailable(onDisk == nil && !io.canCreateFile)
        return onDisk
    }

    private func setFileUnavailable(_ unavailable: Bool) {
        if isFileUnavailable != unavailable { isFileUnavailable = unavailable }
        retryWorkItem?.cancel()
        retryWorkItem = nil
        guard unavailable else { return }
        let work = DispatchWorkItem { [weak self] in self?.refresh() }
        retryWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.retryInterval, execute: work)
    }

    /// Pulls in any changes written by another client (e.g. the other
    /// platform's app, synced through the same Google Drive file) without
    /// discarding local changes that haven't been saved yet — it merges
    /// disk into memory using the same last-write-wins rule as `saveNow()`,
    /// it just doesn't necessarily write anything back. Safe to call
    /// anytime, e.g. when the app returns to the foreground or the user
    /// taps a refresh button.
    public func refresh() {
        if let onDisk = readFile() {
            items = Self.merge(local: items, remote: onDisk)
        }
        if hasUnsavedChanges && !isFileUnavailable {
            saveNow()
        }
    }

    public func scheduleSave() {
        saveWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.saveNow()
        }
        saveWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    /// Merges our in-memory changes with whatever is currently on disk
    /// before writing, so a second device that saved since we last loaded
    /// doesn't get its changes clobbered. This matters because the backing
    /// file is often a Google Drive (or iCloud Drive)-synced file that more
    /// than one device writes to independently and asynchronously — without
    /// this, two devices editing around the same time would just overwrite
    /// each other's whole-file snapshot, silently dropping data.
    ///
    /// If the file exists but can't be read, nothing is written: our copy
    /// may be missing items (it's empty if the file was unreadable at
    /// launch), so writing it could wipe out the list. The changes stay in
    /// memory and are saved once the file can be read again.
    public func saveNow() {
        Self.fileLock.lock()
        defer { Self.fileLock.unlock() }

        let onDisk = readFile()
        guard !isFileUnavailable else {
            hasUnsavedChanges = true
            return
        }
        let merged = onDisk.map { Self.merge(local: items, remote: $0) } ?? items
        items = merged
        hasUnsavedChanges = false

        guard let data = Self.encode(merged) else { return }
        io.write(data)
    }

    /// Per-item last-write-wins merge, keyed by id. An item present on only
    /// one side is kept (so a concurrent add elsewhere is never lost); an
    /// item present on both sides keeps whichever copy has the newer
    /// `updatedAt`. Deletion is just another field change (`deletedAt`
    /// timestamp) under this same rule, so a delete only "wins" over an
    /// edit made after it — never over one made before it — and a stale
    /// device can't resurrect something another device already removed.
    static func merge(local: [PriorityItem], remote: [PriorityItem]) -> [PriorityItem] {
        var byId: [UUID: PriorityItem] = [:]
        for item in remote {
            byId[item.id] = item
        }
        for item in local {
            if let existing = byId[item.id] {
                byId[item.id] = item.updatedAt >= existing.updatedAt ? item : existing
            } else {
                byId[item.id] = item
            }
        }
        return Array(byId.values)
    }

    public static func decode(_ data: Data) -> [PriorityItem]? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        do {
            return try decoder.decode([PriorityItem].self, from: data)
        } catch {
            print("MyPriKit: failed to decode data file: \(error)")
            return nil
        }
    }

    static func encode(_ items: [PriorityItem]) -> Data? {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            return try encoder.encode(items)
        } catch {
            print("MyPriKit: failed to encode data file: \(error)")
            return nil
        }
    }

    // MARK: - Mutations

    @discardableResult
    public func addItem(title: String = "New Priority", priority: PriorityLevel = .p2) -> UUID {
        var item = PriorityItem(priority: priority)
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        item.title = trimmed.isEmpty ? "New Priority" : trimmed
        item.order = topOrder(for: item.priority)
        items.insert(item, at: 0)
        scheduleSave()
        return item.id
    }

    /// The order value that places an item above everything currently in
    /// the given priority tier.
    private func topOrder(for priority: PriorityLevel, excluding excludedId: UUID? = nil) -> Double {
        let minExisting = items
            .filter { $0.priority == priority && !$0.isDeleted && $0.id != excludedId }
            .map(\.order)
            .min()
        return (minExisting ?? 0) - 1
    }

    /// Soft-delete: marks the item as deleted (tombstone) rather than
    /// removing it from the array outright, so the deletion itself can
    /// propagate to other devices through the normal merge instead of
    /// getting lost or undone by a concurrent stale write. Deleted items
    /// are filtered out of the UI (see `PriorityItem.isDeleted`).
    public func delete(id: UUID) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        items[idx].deletedAt = Date()
        items[idx].updatedAt = Date()
        scheduleSave()
    }

    public func setPriority(id: UUID, to priority: PriorityLevel) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        if items[idx].priority != priority {
            items[idx].order = topOrder(for: priority, excluding: id)
        }
        items[idx].priority = priority
        items[idx].updatedAt = Date()
        scheduleSave()
    }

    /// Closes or reopens an item. Unlike `delete`, this is a fully
    /// user-visible, reversible state — closed items stay findable in the
    /// UI's collapsed "Closed" section rather than disappearing.
    public func setClosed(id: UUID, closed: Bool) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        items[idx].closedAt = closed ? Date() : nil
        items[idx].updatedAt = Date()
        scheduleSave()
    }

    public func index(of id: UUID) -> Int? {
        items.firstIndex { $0.id == id }
    }

    /// A live, two-way binding into the store's array, so edits made in a
    /// detail view autosave immediately without a separate copy/merge step.
    public func binding(for id: UUID) -> Binding<PriorityItem> {
        Binding<PriorityItem>(
            get: { [weak self] in
                self?.items.first { $0.id == id } ?? PriorityItem(id: id)
            },
            set: { [weak self] newValue in
                guard let self, let idx = self.index(of: id) else { return }
                var updated = newValue
                if updated.priority != self.items[idx].priority {
                    updated.order = self.topOrder(for: updated.priority, excluding: id)
                }
                updated.updatedAt = Date()
                self.items[idx] = updated
                self.scheduleSave()
            }
        )
    }

    /// Reorders items within a single priority tier (drag-to-reorder).
    /// `source`/`destination` follow `Array.move(fromOffsets:toOffset:)`
    /// semantics over that tier's own items sorted by `order` — the same
    /// array a `List` section for this tier would be displaying, so this is
    /// meant to be called directly from a `.onMove` handler.
    public func moveItems(priority: PriorityLevel, fromOffsets source: IndexSet, toOffset destination: Int) {
        var group = openItems(in: priority)
        group.move(fromOffsets: source, toOffset: destination)
        renumber(group)
    }

    /// The open items of a tier in the order they're displayed. Closed items
    /// are listed separately, so they don't count towards positions here.
    public func openItems(in priority: PriorityLevel) -> [PriorityItem] {
        items
            .filter { $0.priority == priority && !$0.isDeleted && !$0.isClosed }
            .sorted { $0.order < $1.order }
    }

    /// Moves an item into a tier, just above `targetID`, or to the end of
    /// the tier if that's nil or not in it. Used for dragging between and
    /// within the workspace's columns. A closed item is reopened.
    public func move(id: UUID, to priority: PriorityLevel, before targetID: UUID?) {
        guard id != targetID, let idx = index(of: id), !items[idx].isDeleted else { return }
        if items[idx].priority != priority || items[idx].isClosed {
            items[idx].priority = priority
            items[idx].closedAt = nil
            items[idx].updatedAt = Date()
            scheduleSave()
        }
        var group = openItems(in: priority).filter { $0.id != id }
        let position = targetID.flatMap { target in group.firstIndex { $0.id == target } } ?? group.count
        group.insert(items[idx], at: position)
        renumber(group)
    }

    /// Puts the given open items first in a tier, in this order, moving in
    /// any that are in another tier. The tier's other items keep their order
    /// after them.
    public func setOrder(in priority: PriorityLevel, ids: [UUID]) {
        for id in ids {
            guard let idx = index(of: id), !items[idx].isDeleted, !items[idx].isClosed,
                  items[idx].priority != priority else { continue }
            items[idx].priority = priority
            items[idx].updatedAt = Date()
            scheduleSave()
        }
        let current = openItems(in: priority)
        let listed = ids.compactMap { id in current.first { $0.id == id } }
        renumber(listed + current.filter { !ids.contains($0.id) })
    }

    private func renumber(_ group: [PriorityItem]) {
        var didChange = false
        for (position, groupItem) in group.enumerated() {
            let newOrder = Double(position)
            guard let idx = index(of: groupItem.id), items[idx].order != newOrder else { continue }
            items[idx].order = newOrder
            items[idx].updatedAt = Date()
            didChange = true
        }
        if didChange {
            scheduleSave()
        }
    }
}
