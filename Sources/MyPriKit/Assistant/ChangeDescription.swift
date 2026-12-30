import Foundation

/// A suggested change in words, for the user to check before applying it.
public struct ChangeDescription: Equatable, Sendable {
    public var icon: String
    public var title: String
    public var detail: String
    public var isValid: Bool

    public init(_ change: AssistantChange, items: [PriorityItem]) {
        isValid = change.isValid(in: items)
        let item = change.id.flatMap { items.item(ref: $0) }
        let name = item.map { $0.title.isEmpty ? "Untitled" : $0.title } ?? "an item that's no longer in the list"
        var details: [String] = []

        switch change.action {
        case .add:
            icon = "plus.circle"
            title = "Add \"\(change.title ?? "")\" to \((change.level ?? .p2).label)"
        case .update:
            icon = "pencil.circle"
            title = "Change \"\(name)\""
            if let newTitle = change.title, !newTitle.isEmpty, newTitle != item?.title { details.append("Rename to \"\(newTitle)\"") }
            if let level = change.level, level != item?.priority {
                details.append(item.map { "Move from \($0.priority.label) to \(level.label)" } ?? "Move to \(level.label)")
            }
        case .close:
            icon = "checkmark.circle"
            title = "Close \"\(name)\""
        case .reopen:
            icon = "arrow.uturn.backward.circle"
            title = "Reopen \"\(name)\""
        case .reorder:
            icon = "arrow.up.arrow.down.circle"
            title = "Reorder \(change.level?.label ?? "items")"
            details = (change.ids ?? []).enumerated().map { index, ref in
                let item = items.item(ref: ref)
                let origin = item.flatMap { $0.priority == change.level ? nil : " (moved from \($0.priority.label))" } ?? ""
                return "\(index + 1). \(item?.title ?? "Unknown item")\(origin)"
            }
        }

        if change.action == .add || change.action == .update {
            if let due = change.dueDate {
                details.append(due.map { "Due \($0.formatted(date: .abbreviated, time: .omitted))" } ?? "Remove the due date")
            }
            if let assignees = change.assignees {
                details.append(assignees.isEmpty ? "Assign to no one" : "Assign to \(assignees.joined(separator: ", "))")
            }
            if let notes = change.notes, notes != item?.notes {
                let replaces = !(item?.notes ?? "").isEmpty
                details.append(notes.isEmpty ? "Remove the notes" : "\(replaces ? "Replace the notes with" : "Notes"): \(notes)")
            }
            if change.action == .update && details.isEmpty { details.append("No difference from now") }
        }
        if !isValid { details.append("Can't be applied") }
        detail = details.joined(separator: "\n")
    }
}
