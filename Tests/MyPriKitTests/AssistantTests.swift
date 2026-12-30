import XCTest
@testable import MyPriKit

private final class MemoryIO: PriorityStoreIO {
    var data: Data?
    func read() -> Data? { data }
    func write(_ newData: Data) { data = newData }
}

private final class MemorySecrets: SecretStore {
    var values: [String: String] = [:]
    func read(_ account: String) -> String? { values[account] }
    func save(_ secret: String, for account: String) { values[account] = secret.isEmpty ? nil : secret }
}

final class AIClientTests: XCTestCase {
    private let turns = [ChatTurn(role: .user, text: "Hi")]

    private func body(_ request: URLRequest) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
    }

    func testClaudeRequest() throws {
        let request = try AIClient.chatRequest(turns, system: "S", connection: AIConnection(provider: .anthropic, apiKey: "k"))
        XCTAssertEqual(request.url?.absoluteString, "https://api.anthropic.com/v1/messages")
        XCTAssertEqual(request.value(forHTTPHeaderField: "x-api-key"), "k")
        XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
        XCTAssertEqual(try body(request)["system"] as? String, "S")
    }

    func testOpenAIRequestIsNotStored() throws {
        let request = try AIClient.chatRequest(turns, system: "S", connection: AIConnection(provider: .openAI, model: "m", apiKey: "k"))
        XCTAssertEqual(request.url?.absoluteString, "https://api.openai.com/v1/responses")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer k")
        XCTAssertEqual(try body(request)["store"] as? Bool, false)
    }

    func testGeminiAndLocalRequests() throws {
        let gemini = try AIClient.chatRequest(turns, system: "S", connection: AIConnection(provider: .gemini, model: "m", apiKey: "k"))
        XCTAssertEqual(gemini.url?.absoluteString, "https://generativelanguage.googleapis.com/v1beta/openai/chat/completions")
        let local = try AIClient.chatRequest(turns, system: "S", connection: AIConnection(provider: .local, model: "m"))
        XCTAssertEqual(local.url?.absoluteString, "http://localhost:11434/v1/chat/completions")
        XCTAssertNil(local.value(forHTTPHeaderField: "Authorization"))
        XCTAssertEqual((try body(local)["messages"] as? [[String: String]])?.map { $0["role"] }, ["system", "user"])
    }

    func testGatewayHeadersAndPastedEndpoint() throws {
        let connection = AIConnection(provider: .gateway, baseURL: "https://gw.example.com/v1/chat/completions/", model: "m",
                                      extraHeaders: "X-Team: a:b\nbad line\nX-Other:c")
        let request = try AIClient.chatRequest(turns, system: "S", connection: connection)
        XCTAssertEqual(request.url?.absoluteString, "https://gw.example.com/v1/chat/completions")
        XCTAssertEqual(request.value(forHTTPHeaderField: "X-Team"), "a:b")
        XCTAssertEqual(request.value(forHTTPHeaderField: "X-Other"), "c")
    }

    func testPlainHTTPOnlyForLocalNetwork() {
        for address in ["http://localhost:1/v1", "http://192.168.1.5/v1", "http://mac.local/v1", "http://[::1]:1/v1"] {
            XCTAssertNoThrow(try AIClient.url(path: "models", baseURL: address), address)
        }
        for address in ["http://example.com/v1", "http://10.evil.com/v1", "http://192.168.1.5.evil.com/v1", "http://172.32.0.1/v1"] {
            XCTAssertThrowsError(try AIClient.url(path: "models", baseURL: address), address)
        }
        XCTAssertThrowsError(try AIClient.url(path: "models", baseURL: "file:///etc"))
        XCTAssertThrowsError(try AIClient.url(path: "models", baseURL: ""))
    }

    func testRefusalsAndErrorsAreReported() {
        XCTAssertThrowsError(try AIClient.parseEvent(#"{"type":"message_delta","delta":{"stop_reason":"refusal"}}"#, format: .anthropicMessages))
        XCTAssertThrowsError(try AIClient.parseEvent(#"{"error":{"message":"busy"}}"#, format: .openAIChat)) {
            XCTAssertEqual($0 as? AIError, .service("busy"))
        }
        XCTAssertEqual(try AIClient.parseEvent(#"{"error":null,"choices":[{"delta":{"content":"a"},"finish_reason":null}]}"#, format: .openAIChat), .text("a"))
        XCTAssertEqual(try AIClient.parseEvent(#"{"choices":[{"delta":{},"finish_reason":"length"}]}"#, format: .openAIChat), .cutOff(""))
    }

    func testModelList() throws {
        let data = Data(#"{"data":[{"id":"models/gemini-9"},{"id":"gemini-embedding-2"}]}"#.utf8)
        XCTAssertEqual(try AIClient.parseModels(data, provider: .gemini), ["gemini-9"])
        XCTAssertThrowsError(try AIClient.parseModels(Data("<html>".utf8), provider: .gateway))
    }
}

final class AssistantSettingsTests: XCTestCase {
    func testKeysStayOutOfPreferencesAndPerServiceSetupIsKept() throws {
        let suite = "MyPriTests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let secrets = MemorySecrets()
        let settings = AssistantSettings(defaults: defaults, secrets: secrets)
        XCTAssertNotNil(settings.connection.setupProblem)

        try settings.save(AIConnection(provider: .gateway, format: .anthropicMessages, baseURL: "https://gw/v1", model: "m",
                                       apiKey: " SECRET1 ", extraHeaders: "X-Auth: SECRET2"), includeNotes: false)
        try settings.save(AIConnection(provider: .local, model: "q"), includeNotes: false)

        let stored = defaults.dictionaryRepresentation().values.compactMap { $0 as? Data }.map { String(decoding: $0, as: UTF8.self) }.joined()
        XCTAssertTrue(stored.contains("gw"))
        XCTAssertFalse(stored.contains("SECRET"))

        let reloaded = AssistantSettings(defaults: defaults, secrets: secrets)
        XCTAssertEqual(reloaded.connection.provider, .local)
        XCTAssertFalse(reloaded.includeNotes)
        let gateway = reloaded.connection(for: .gateway)
        XCTAssertEqual(gateway.apiKey, "SECRET1")
        XCTAssertEqual(gateway.format, .anthropicMessages)
        XCTAssertNil(gateway.setupProblem)
        XCTAssertEqual(reloaded.connection(for: .anthropic).apiKey, "")
    }
}

final class AssistantChangesTests: XCTestCase {
    private func makeStore() -> PriorityStore { PriorityStore(io: MemoryIO()) }

    private func changes(_ json: String) throws -> [AssistantChange] {
        let segments = AssistantSegment.parse("```mypri-changes\n{\"changes\":[\(json)]}\n```", isComplete: true)
        guard case .changes(let changes)? = segments.first else { XCTFail("\(segments)"); return [] }
        return changes
    }

    func testSplitsTextAndChanges() {
        let answer = "Sure.\n```mypri-changes\n{\"changes\":[{\"action\":\"add\",\"title\":\"A ``` b\"}]}\n```\nDone?"
        let segments = AssistantSegment.parse(answer, isComplete: true)
        XCTAssertEqual(segments.count, 3)
        XCTAssertEqual(segments.first, .text("Sure."))
        XCTAssertEqual(segments.last, .text("Done?"))
        XCTAssertEqual(AssistantSegment.parse("Hm\n```mypri-changes\n{\"cha", isComplete: false), [.text("Hm"), .pendingChanges])
        XCTAssertEqual(AssistantSegment.parse("```mypri-changes\nnope\n```", isComplete: true), [.unreadableChanges])
        XCTAssertEqual(AssistantSegment.parse("<think>x</think>Hi", isComplete: true), [.text("Hi")])
        XCTAssertEqual(AssistantSegment.parse("```mypri-changes\n{\"changes\":[{\"action\":\"delete\",\"id\":\"1\"}]}\n```", isComplete: true), [.unreadableChanges])
    }

    func testApplyAndUndo() throws {
        let store = makeStore()
        let a = store.addItem(title: "A"), b = store.addItem(title: "B")
        let refA = try XCTUnwrap(store.items.first { $0.id == a }).ref
        let refB = try XCTUnwrap(store.items.first { $0.id == b }).ref

        let applied = store.apply(try changes("""
            {"action":"update","id":"\(refA)","priority":"P1","due":"2027-01-15","notes":"n"},
            {"action":"close","id":"\(refB)"},
            {"action":"add","title":"C","priority":"P3"},
            {"action":"close","id":"FFFFFFFF"},
            {"action":"update","id":"\(refA)","due":"soon"}
            """))
        XCTAssertEqual(applied.skipped, 2)
        XCTAssertEqual(store.openItems(in: .p1).map(\.title), ["A"])
        XCTAssertEqual(store.openItems(in: .p1).first?.notes, "n")
        XCTAssertNotNil(store.openItems(in: .p1).first?.dueDate)
        XCTAssertEqual(store.openItems(in: .p3).map(\.title), ["C"])

        store.saveNow() // Undo must still win over what's on disk.
        store.refresh()
        XCTAssertEqual(store.undo(applied), 0)
        store.saveNow()
        XCTAssertEqual(store.openItems(in: .p2).map(\.title), ["B", "A"])
        XCTAssertNil(store.items.first { $0.id == a }?.dueDate)
        XCTAssertTrue(store.openItems(in: .p3).isEmpty)
    }

    func testUndoLeavesLaterEditsAlone() throws {
        let store = makeStore()
        let a = store.addItem(title: "A")
        let ref = try XCTUnwrap(store.items.first).ref
        let applied = store.apply(try changes("{\"action\":\"update\",\"id\":\"\(ref)\",\"priority\":\"P1\"}"))
        store.binding(for: a).wrappedValue.title = "Edited"
        XCTAssertEqual(store.undo(applied), 1)
        XCTAssertEqual(store.openItems(in: .p1).map(\.title), ["Edited"])
    }

    func testReorderKeepsUnlistedItemsAfter() throws {
        let store = makeStore()
        ["A", "B", "C"].forEach { store.addItem(title: $0) } // C, B, A
        let ref = try XCTUnwrap(store.items.first { $0.title == "A" }).ref
        _ = store.apply(try changes("{\"action\":\"reorder\",\"priority\":\"P2\",\"ids\":[\"\(ref)\"]}"))
        XCTAssertEqual(store.openItems(in: .p2).map(\.title), ["A", "C", "B"])
    }

    /// Smaller models sometimes move an item by listing it in a reorder.
    func testReorderMovesItemsFromOtherTiers() throws {
        let store = makeStore()
        store.addItem(title: "Top", priority: .p1)
        store.addItem(title: "Moved")
        let ref = try XCTUnwrap(store.items.first { $0.title == "Moved" }).ref
        let change = try changes("{\"action\":\"reorder\",\"priority\":\"P1\",\"ids\":[\"\(ref)\"]}")
        XCTAssertEqual(ChangeDescription(change[0], items: store.items).detail, "1. Moved (moved from P2)")
        let applied = store.apply(change)
        XCTAssertEqual(store.openItems(in: .p1).map(\.title), ["Moved", "Top"])
        XCTAssertEqual(applied.descriptions.first?.detail, "1. Moved (moved from P2)")
        store.undo(applied)
        XCTAssertEqual(store.openItems(in: .p2).map(\.title), ["Moved"])
    }

    func testPromptRespectsNotesSettingAndHidesDeleted() {
        let store = makeStore()
        let a = store.addItem(title: "Keep")
        store.binding(for: a).wrappedValue.notes = "PRIVATE"
        store.delete(id: store.addItem(title: "Gone"))
        XCTAssertTrue(AssistantPrompt.system(items: store.items, includeNotes: true).contains("PRIVATE"))
        let without = AssistantPrompt.system(items: store.items, includeNotes: false)
        XCTAssertTrue(without.contains("Keep"))
        XCTAssertFalse(without.contains("PRIVATE"))
        XCTAssertFalse(without.contains("Gone"))
    }

    func testHistoryAlternatesAndSkipsFailures() {
        func message(_ role: ChatTurn.Role, _ text: String, error: String? = nil) -> AssistantSession.Message {
            var message = AssistantSession.Message(turn: ChatTurn(role: role, text: text))
            message.error = error
            return message
        }
        let turns = AssistantSession.history([message(.user, "1"), message(.assistant, "x", error: "e"), message(.user, "2"), message(.assistant, "3")])
        XCTAssertEqual(turns, [ChatTurn(role: .user, text: "1\n\n2"), ChatTurn(role: .assistant, text: "3")])
    }
}

final class AssistantHighlightTests: XCTestCase {
    private let items = ["Pay rent", "Pay the rent", "Call mom", "Tax", "Gone"].map { title -> PriorityItem in
        PriorityItem(title: title, deletedAt: title == "Gone" ? Date() : nil)
    }

    private func block(_ json: String) -> String { "Found some.\n```mypri-highlight\n\(json)\n```" }

    func testGroupsFromAnswer() throws {
        let answer = block("""
            {"groups":[{"label":"Same rent","ids":["\(items[0].ref)","\(items[1].ref)","FFFFFFFF"]},\
            {"ids":["\(items[2].ref)","\(items[0].ref)","\(items[4].ref)"]},{"label":"None","ids":[]}]}
            """)
        let highlight = try XCTUnwrap(AssistantHighlight(answer: answer, items: items))
        XCTAssertEqual(highlight.count, 3)
        XCTAssertEqual(highlight.mark(for: items[1].id), .init(group: 0, label: "1 · Same rent"))
        XCTAssertEqual(highlight.mark(for: items[2].id), .init(group: 1, label: "2 · Related"))
        XCTAssertEqual(highlight.mark(for: items[0].id)?.group, 0)
        XCTAssertNil(highlight.mark(for: items[4].id))
    }

    func testGroupsByTitle() throws {
        let highlight = try XCTUnwrap(AssistantHighlight(
            answer: block("{\"groups\":[{\"label\":\"Rent\",\"titles\":[\"pay rent \",\"Pay the rent\",\"Gone\",\"Unknown\"]}]}"), items: items))
        XCTAssertEqual(highlight.groups, [.init(label: "Rent", ids: [items[0].id, items[1].id])])
    }

    func testFallsBackToTitlesInText() throws {
        let highlight = try XCTUnwrap(AssistantHighlight(answer: "Do **pay rent** first, then tax. Gone is done.", items: items))
        XCTAssertEqual(highlight.count, 1)
        XCTAssertEqual(highlight.mark(for: items[0].id)?.label, "Mentioned")
        XCTAssertNil(AssistantHighlight(answer: "Prepay rental. Hello!", items: items))
    }

    func testBlockIsHiddenWhileStreamingAndWhenBroken() {
        XCTAssertEqual(AssistantSegment.parse("Hi\n```mypri-highlight\n{\"gro", isComplete: false), [.text("Hi")])
        XCTAssertEqual(AssistantSegment.parse("Hi\n```mypri-hi", isComplete: false), [.text("Hi")])
        XCTAssertEqual(AssistantSegment.parse(block("nope"), isComplete: true), [.text("Found some.")])
    }

    func testChangesAndHighlightTogether() {
        let answer = "```mypri-changes\n{\"changes\":[{\"action\":\"add\",\"title\":\"X\"}]}\n```\n" + block("{\"groups\":[]}")
        let segments = AssistantSegment.parse(answer, isComplete: true)
        XCTAssertEqual(segments.count, 3)
        guard case .changes = segments[0], case .highlight = segments[2] else { return XCTFail("\(segments)") }
    }
}

final class PriorityStoreMoveTests: XCTestCase {
    func testMoveBetweenAndWithinTiers() throws {
        let store = PriorityStore(io: MemoryIO())
        let x = store.addItem(title: "X", priority: .p1)
        let ids = ["A", "B", "C"].map { store.addItem(title: $0) } // C, B, A
        store.move(id: x, to: .p2, before: ids[1])
        XCTAssertEqual(store.openItems(in: .p2).map(\.title), ["C", "X", "B", "A"])
        store.move(id: ids[2], to: .p2, before: nil)
        XCTAssertEqual(store.openItems(in: .p2).map(\.title), ["X", "B", "A", "C"])
        store.move(id: ids[0], to: .p2, before: ids[0])
        XCTAssertEqual(store.openItems(in: .p2).map(\.title), ["X", "B", "A", "C"])
        store.setClosed(id: ids[1], closed: true)
        store.move(id: ids[1], to: .p1, before: nil)
        XCTAssertEqual(store.openItems(in: .p1).map(\.title), ["B"])
    }

    /// The list doesn't show closed items in the tier, so they mustn't
    /// shift the positions a drag refers to.
    func testReorderIgnoresClosedItems() {
        let store = PriorityStore(io: MemoryIO())
        let ids = ["A", "B", "C"].map { store.addItem(title: $0) } // C, B, A
        store.setClosed(id: ids[1], closed: true) // shown: C, A
        store.moveItems(priority: .p2, fromOffsets: IndexSet(integer: 1), toOffset: 0)
        XCTAssertEqual(store.openItems(in: .p2).map(\.title), ["A", "C"])
    }
}
