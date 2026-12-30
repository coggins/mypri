import Foundation

/// Items the assistant is talking about, as it lists them in an answer.
public struct HighlightGroup: Decodable, Equatable, Sendable {
    public var label: String?
    /// Titles, which models copy more reliably than ids. Both are accepted
    /// in either place.
    public var titles: [String]?
    public var ids: [String]?
}

/// The items to mark in the workspace, in sets such as pairs of duplicates.
public struct AssistantHighlight: Equatable, Sendable {
    public struct Group: Equatable, Sendable {
        public var label: String
        public var ids: [UUID]
    }

    public struct Mark: Equatable, Sendable {
        /// Position of the item's group, which decides its color.
        public var group: Int
        public var label: String
    }

    public let groups: [Group]
    private let marks: [UUID: Mark]

    /// Nil if there's nothing to highlight.
    init?(groups: [Group]) {
        var seen: Set<UUID> = []
        let groups = groups.compactMap { group -> Group? in
            // An item gets one mark, from the first group it's in.
            let ids = group.ids.filter { seen.insert($0).inserted }
            return ids.isEmpty ? nil : Group(label: group.label, ids: ids)
        }
        guard !groups.isEmpty else { return nil }
        self.groups = groups
        var marks: [UUID: Mark] = [:]
        for (index, group) in groups.enumerated() {
            // Numbered, so sets can be told apart without relying on color.
            let label = groups.count == 1 ? group.label : "\(index + 1) · \(group.label)"
            for id in group.ids { marks[id] = Mark(group: index, label: label) }
        }
        self.marks = marks
    }

    public init?(_ listed: [HighlightGroup], items: [PriorityItem]) {
        self.init(groups: listed.map { group in
            let label = (group.label ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return Group(label: label.isEmpty ? "Related" : String(label.prefix(40)),
                         ids: ((group.titles ?? []) + (group.ids ?? [])).flatMap { Self.find($0, in: items) })
        })
    }

    /// What an answer refers to: the items it lists, or if it doesn't list
    /// any, those it names or suggests changing.
    public init?(answer: String, items: [PriorityItem]) {
        let segments = AssistantSegment.parse(answer, isComplete: true)
        let listed = segments.flatMap { segment -> [HighlightGroup] in
            if case .highlight(let groups) = segment { return groups }
            return []
        }
        if let highlight = AssistantHighlight(listed, items: items) {
            self = highlight
            return
        }

        var ids: [UUID] = []
        for segment in segments {
            switch segment {
            case .text(let text):
                ids += items.filter { !$0.isDeleted && Self.mentions($0.title, in: text) }.map(\.id)
            case .changes(let changes):
                ids += changes.flatMap { [$0.id].compactMap { $0 } + ($0.ids ?? []) }.compactMap { items.item(ref: $0)?.id }
            default: break
            }
        }
        self.init(groups: [Group(label: "Mentioned", ids: ids)])
    }

    /// Items with this title, open ones if there are any, or with this id.
    private static func find(_ name: String, in items: [PriorityItem]) -> [UUID] {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let named = items.filter {
            !$0.isDeleted && $0.title.trimmingCharacters(in: .whitespacesAndNewlines)
                .compare(name, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
        }
        if !named.isEmpty {
            let open = named.filter { !$0.isClosed }
            return (open.isEmpty ? named : open).map(\.id)
        }
        return [items.item(ref: name)].compactMap { $0 }.filter { !$0.isDeleted }.map(\.id)
    }

    public func mark(for id: UUID) -> Mark? { marks[id] }
    public var count: Int { marks.count }

    /// True if the title appears as whole words. Very short titles are too
    /// likely to turn up by chance.
    static func mentions(_ title: String, in text: String) -> Bool {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard title.count >= 4 else { return false }
        let pattern = "(?<![\\p{L}\\p{N}])" + NSRegularExpression.escapedPattern(for: title) + "(?![\\p{L}\\p{N}])"
        return text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }
}
