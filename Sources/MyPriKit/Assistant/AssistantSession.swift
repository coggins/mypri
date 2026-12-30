import Foundation

/// The conversation with the assistant. Kept only while the app is open.
public final class AssistantSession: ObservableObject {
    public struct Message: Identifiable {
        public let id = UUID()
        public var turn: ChatTurn
        public var isComplete = true
        public var error: String?
        /// Changes applied from this message, by segment position.
        public var applied: [Int: AppliedChanges] = [:]

        public var segments: [AssistantSegment] { AssistantSegment.parse(turn.text, isComplete: isComplete) }
    }

    @Published public private(set) var messages: [Message] = []
    @Published public private(set) var isResponding = false
    /// Items marked in the workspace, from the latest answer.
    @Published public private(set) var highlight: AssistantHighlight?
    public let settings: AssistantSettings
    public let store: PriorityStore

    private let client: AIClient
    private var task: Task<Void, Never>?

    public init(store: PriorityStore, settings: AssistantSettings = AssistantSettings(), client: AIClient = AIClient()) {
        self.store = store
        self.settings = settings
        self.client = client
    }

    @MainActor
    public func send(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isResponding else { return }
        messages.append(Message(turn: ChatTurn(role: .user, text: text)))
        respond()
    }

    /// Asks again after a failure.
    @MainActor
    public func retry() {
        guard !isResponding, let last = messages.last, last.turn.role == .assistant else { return }
        messages.removeLast()
        respond()
    }

    @MainActor
    private func respond() {
        let turns = Self.history(messages)
        let system = AssistantPrompt.system(items: store.items, includeNotes: settings.includeNotes)
        let connection = settings.connection

        let answer = Message(turn: ChatTurn(role: .assistant, text: ""), isComplete: false)
        messages.append(answer)
        isResponding = true

        task = Task { @MainActor [weak self, client] in
            var failure: String?
            do {
                for try await piece in client.stream(turns, system: system, over: connection) {
                    self?.update(answer.id) { $0.turn.text += piece }
                }
            } catch is CancellationError {
            } catch {
                failure = error.localizedDescription
            }
            // After Clear, a newer answer may already be under way.
            guard let self, self.messages.contains(where: { $0.id == answer.id }) else { return }
            self.update(answer.id) {
                $0.isComplete = true
                $0.error = failure
                if failure == nil && $0.turn.text.isEmpty { $0.error = Task.isCancelled ? "Stopped." : "The model sent an empty answer." }
            }
            self.isResponding = false
            // Even if it was stopped or cut off, as what arrived is still shown.
            let text = self.messages.first { $0.id == answer.id }?.turn.text ?? ""
            if !text.isEmpty { self.highlight = AssistantHighlight(answer: text, items: self.store.items) }
        }
    }

    /// Turns to send: answers that failed or are empty are left out, and
    /// neighbouring user turns joined, as services expect them to alternate.
    static func history(_ messages: [Message]) -> [ChatTurn] {
        var turns: [ChatTurn] = []
        for message in messages where message.error == nil && !message.turn.text.isEmpty {
            if let last = turns.last, last.role == message.turn.role {
                turns[turns.count - 1].text += "\n\n" + message.turn.text
            } else {
                turns.append(message.turn)
            }
        }
        return turns
    }

    /// Marks these items in the workspace, or none.
    @MainActor
    public func show(_ highlight: AssistantHighlight?) { self.highlight = highlight }

    @MainActor
    public func stop() { task?.cancel() }

    @MainActor
    public func clear() {
        task?.cancel()
        messages = []
        highlight = nil
        isResponding = false
    }

    @MainActor
    public func apply(_ changes: [AssistantChange], messageID: UUID, segment: Int) {
        guard let message = messages.first(where: { $0.id == messageID }), message.applied[segment] == nil else { return }
        let result = store.apply(changes)
        update(messageID) { $0.applied[segment] = result }
    }

    @MainActor
    public func undo(messageID: UUID, segment: Int) {
        guard let applied = messages.first(where: { $0.id == messageID })?.applied[segment] else { return }
        store.undo(applied)
        update(messageID) { $0.applied[segment] = nil }
    }

    private func update(_ id: UUID, _ change: (inout Message) -> Void) {
        guard let index = messages.firstIndex(where: { $0.id == id }) else { return }
        change(&messages[index])
    }
}
