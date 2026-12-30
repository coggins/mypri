import Foundation

/// A change to the list suggested by the assistant. Nothing happens until
/// the user applies it. Deleting isn't offered; closing can be undone.
public struct AssistantChange: Decodable, Equatable, Sendable {
    public enum Action: String, Decodable, Sendable { case add, update, close, reopen, reorder }

    public var action: Action
    public var id: String?
    public var ids: [String]?
    public var title: String?
    public var priority: String?
    public var notes: String?
    /// "yyyy-MM-dd", or empty to remove the date.
    public var due: String?
    public var assignees: [String]?

    var level: PriorityLevel? {
        PriorityLevel.allCases.first { $0.label == priority?.uppercased() }
    }

    static let dateFormat: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.isLenient = false
        return formatter
    }()

    /// Outer nil: leave the date alone. Inner nil: remove it.
    var dueDate: Date?? {
        guard let due else { return nil }
        if due.isEmpty { return .some(nil) }
        guard let date = Self.dateFormat.date(from: due) else { return nil }
        return .some(PriorityItem.normalizedDueDate(date))
    }

    private var isWellFormed: Bool {
        if let priority, !priority.isEmpty, level == nil { return false }
        if let due, !due.isEmpty, Self.dateFormat.date(from: due) == nil { return false }
        return true
    }

    /// True if the change can be carried out on the current list.
    func isValid(in items: [PriorityItem]) -> Bool {
        guard isWellFormed else { return false }
        switch action {
        case .add: return !(title ?? "").trimmingCharacters(in: .whitespaces).isEmpty
        case .update, .close, .reopen: return id.flatMap { items.item(ref: $0) } != nil
        case .reorder: return level != nil && !(ids ?? []).isEmpty && (ids ?? []).allSatisfy { items.item(ref: $0)?.isClosed == false }
        }
    }
}

public extension PriorityItem {
    /// The short id the assistant uses for this item.
    var ref: String { String(id.uuidString.prefix(8)) }
}

extension Array where Element == PriorityItem {
    func item(ref: String) -> PriorityItem? {
        guard ref.count >= 8 else { return nil }
        let matches = filter { !$0.isDeleted && $0.id.uuidString.hasPrefix(ref.uppercased()) }
        return matches.count == 1 ? matches[0] : nil
    }
}

/// An answer split into the text to show, the changes it suggests and the
/// items it points out.
public enum AssistantSegment: Equatable, Sendable {
    case text(String)
    case changes([AssistantChange])
    case highlight([HighlightGroup])
    /// A list of changes that's still arriving.
    case pendingChanges
    /// A list of changes that couldn't be understood.
    case unreadableChanges

    static let fence = "```mypri-changes"
    static let highlightFence = "```mypri-highlight"

    public static func parse(_ answer: String, isComplete: Bool) -> [AssistantSegment] {
        var segments: [AssistantSegment] = []
        func addText(_ text: Substring) {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { segments.append(.text(trimmed)) }
        }

        // Some models think out loud in their answer.
        var answer = answer.replacingOccurrences(of: "(?s)<think>.*?(</think>|$)", with: "", options: .regularExpression)
        if !isComplete {
            // The start of a block that's still arriving.
            answer = answer.replacingOccurrences(of: "`{1,3}[a-z-]*$", with: "", options: .regularExpression)
        }
        var rest = Substring(answer)
        while let start = rest.range(of: "\(fence)|\(highlightFence)", options: .regularExpression) {
            addText(rest[..<start.lowerBound])
            let isHighlight = rest[start] == highlightFence
            let body = rest[start.upperBound...]
            // JSON escapes line breaks, so this can't match inside a string.
            guard let end = body.range(of: "\n```") else {
                if isHighlight {
                    // Only an aid, so not worth reporting if it's broken.
                    if isComplete, let groups = decodeHighlight(body) { segments.append(groups) }
                } else if !isComplete {
                    segments.append(.pendingChanges)
                } else {
                    segments.append(decode(body) ?? .unreadableChanges)
                }
                return segments
            }
            if isHighlight {
                if let groups = decodeHighlight(body[..<end.lowerBound]) { segments.append(groups) }
            } else {
                segments.append(decode(body[..<end.lowerBound]) ?? .unreadableChanges)
            }
            rest = body[end.upperBound...]
        }
        addText(rest)
        return segments
    }

    private static func decodeHighlight(_ json: Substring) -> AssistantSegment? {
        struct Wrapper: Decodable { let groups: [HighlightGroup] }
        let data = Data(json.utf8)
        let decoder = JSONDecoder()
        let groups = (try? decoder.decode(Wrapper.self, from: data).groups)
            ?? (try? decoder.decode(HighlightGroup.self, from: data)).map { [$0] }
        return groups.map { .highlight($0) }
    }

    private static func decode(_ json: Substring) -> AssistantSegment? {
        struct Wrapper: Decodable { let changes: [AssistantChange] }
        let data = Data(json.utf8)
        let decoder = JSONDecoder()
        let changes = (try? decoder.decode(Wrapper.self, from: data).changes)
            ?? (try? decoder.decode([AssistantChange].self, from: data))
        guard let changes, !changes.isEmpty else { return nil }
        return .changes(changes)
    }
}

/// What applying a set of changes did, so it can be undone.
public struct AppliedChanges: Sendable {
    var before: [PriorityItem]
    var after: [PriorityItem]
    var addedIDs: [UUID]
    /// Changes that no longer fit the list, such as for a deleted item.
    public var skipped: Int
    /// The changes in words, as they were when applied.
    public var descriptions: [ChangeDescription]
}

public extension PriorityStore {
    func apply(_ changes: [AssistantChange]) -> AppliedChanges {
        let before = items
        let descriptions = changes.map { ChangeDescription($0, items: before) }
        var added: [UUID] = []
        var skipped = 0

        for change in changes {
            guard change.isValid(in: items) else { skipped += 1; continue }
            switch change.action {
            case .add:
                let id = addItem(title: change.title ?? "", priority: change.level ?? .p2)
                added.append(id)
                edit(id, with: change)
            case .update:
                if let item = items.item(ref: change.id ?? "") { edit(item.id, with: change) }
            case .close, .reopen:
                if let item = items.item(ref: change.id ?? "") { setClosed(id: item.id, closed: change.action == .close) }
            case .reorder:
                let ids = (change.ids ?? []).compactMap { items.item(ref: $0)?.id }
                if let level = change.level { setOrder(in: level, ids: ids) }
            }
        }

        let changed = items.filter { item in !before.contains(item) }
        let changedIDs = Set(changed.map(\.id))
        return AppliedChanges(
            before: before.filter { changedIDs.contains($0.id) }, after: changed, addedIDs: added, skipped: skipped,
            descriptions: descriptions)
    }

    private func edit(_ id: UUID, with change: AssistantChange) {
        let item = binding(for: id)
        var updated = item.wrappedValue
        if let title = change.title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty { updated.title = title }
        if let level = change.level { updated.priority = level }
        if let notes = change.notes { updated.notes = notes }
        if let due = change.dueDate { updated.dueDate = due }
        if let assignees = change.assignees { updated.assignees = assignees }
        if updated != item.wrappedValue { item.wrappedValue = updated }
    }

    /// Puts things back as they were. Items edited since are left alone;
    /// returns how many.
    @discardableResult
    func undo(_ applied: AppliedChanges) -> Int {
        var leftAlone = 0
        for after in applied.after {
            guard let index = index(of: after.id) else { continue }
            guard Self.sameContent(items[index], after) else { leftAlone += 1; continue }
            if applied.addedIDs.contains(after.id) {
                delete(id: after.id)
            } else if var original = applied.before.first(where: { $0.id == after.id }) {
                // A fresh timestamp, so this wins over the copy on disk.
                original.updatedAt = Date()
                items[index] = original
                scheduleSave()
            }
        }
        return leftAlone
    }

    /// Compares everything but the timestamps, which lose precision when
    /// the item goes through the data file.
    private static func sameContent(_ a: PriorityItem, _ b: PriorityItem) -> Bool {
        a.title == b.title && a.notes == b.notes && a.assignees == b.assignees && a.links == b.links
            && a.priority == b.priority && a.order == b.order && a.dueDate == b.dueDate
            && a.isClosed == b.isClosed && a.isDeleted == b.isDeleted
    }
}
