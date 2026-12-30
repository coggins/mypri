import Foundation

/// Sends conversations to an AI service and streams back the answer.
public final class AIClient: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private lazy var session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        // The longest silence allowed. A local model can take minutes to
        // load before its first word.
        config.timeoutIntervalForRequest = 600
        return URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }()

    /// Never follow redirects: they could carry the key or the priorities to
    /// an address the user didn't enter.
    public func urlSession(
        _ session: URLSession, task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest
    ) async -> URLRequest? { nil }

    // MARK: - Sending

    /// The answer, piece by piece.
    public func stream(_ turns: [ChatTurn], system: String, over connection: AIConnection) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let request = try Self.chatRequest(turns, system: system, connection: connection)
                    let (bytes, response) = try await session.bytes(for: request)
                    try await Self.checkStatus(response) {
                        var body = Data()
                        for try await byte in bytes {
                            body.append(byte)
                            if body.count > 20_000 { break }
                        }
                        return body
                    }
                    var finished = false
                    for try await line in bytes.lines where line.hasPrefix("data:") {
                        let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                        switch try Self.parseEvent(payload, format: connection.format) {
                        case .text(let text): continuation.yield(text)
                        case .cutOff(let text):
                            continuation.yield(text + "\n\n(The answer reached the length limit and stops here.)")
                            finished = true
                        case .finished(let text):
                            if !text.isEmpty { continuation.yield(text) }
                            finished = true
                        case .ignored: break
                        }
                    }
                    continuation.finish(throwing: finished ? nil : AIError.endedEarly)
                } catch {
                    continuation.finish(throwing: Self.readable(error))
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// The models the service offers.
    public func models(for connection: AIConnection) async throws -> [String] {
        do {
            var request = try Self.request(path: "models", connection: connection)
            request.timeoutInterval = 20
            let (data, response) = try await session.data(for: request)
            try await Self.checkStatus(response) { data }
            return try Self.parseModels(data, provider: connection.provider)
        } catch {
            throw Self.readable(error)
        }
    }

    // MARK: - Requests

    static func url(path: String, baseURL: String) throws -> URL {
        var base = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while base.hasSuffix("/") { base.removeLast() }
        // Accept a pasted endpoint as well as the address it belongs to.
        for suffix in ["/chat/completions", "/responses", "/messages", "/models"] where base.hasSuffix(suffix) {
            base.removeLast(suffix.count)
        }
        guard let url = URL(string: base + "/" + path), let host = url.host, !host.isEmpty,
              let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme) else {
            throw AIError.badAddress(baseURL)
        }
        guard scheme == "https" || isLocal(host: host) else { throw AIError.insecureAddress }
        return url
    }

    /// This Mac or its own network, where plain http is acceptable.
    static func isLocal(host: String) -> Bool {
        let host = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if host == "::1" || host.hasSuffix(".local") || host.hasSuffix(".localhost") { return true }
        if !host.contains("."), !host.contains(":") { return true }
        let parts = host.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        guard parts.count == 4, let a = parts[0], let b = parts[1], parts[2] != nil, parts[3] != nil else { return false }
        return a == 127 || a == 10 || (a == 192 && b == 168) || (a == 172 && (16...31).contains(b))
    }

    static func request(path: String, connection: AIConnection) throws -> URLRequest {
        var request = URLRequest(url: try url(path: path, baseURL: connection.baseURL))
        if connection.format == .anthropicMessages {
            // Gateways often pass requests on to platforms that only know
            // the original API version.
            request.setValue(connection.provider == .anthropic ? "2026-10-21" : "2023-06-01",
                             forHTTPHeaderField: "anthropic-version")
            if !connection.apiKey.isEmpty { request.setValue(connection.apiKey, forHTTPHeaderField: "x-api-key") }
        } else if !connection.apiKey.isEmpty {
            request.setValue("Bearer \(connection.apiKey)", forHTTPHeaderField: "Authorization")
        }
        for line in connection.extraHeaders.split(whereSeparator: \.isNewline) {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let name = line[..<colon].trimmingCharacters(in: .whitespaces)
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if !name.isEmpty { request.setValue(value, forHTTPHeaderField: name) }
        }
        return request
    }

    static func chatRequest(_ turns: [ChatTurn], system: String, connection: AIConnection) throws -> URLRequest {
        let messages = turns.map { ["role": $0.role.rawValue, "content": $0.text] }
        var body: [String: Any] = ["model": connection.model, "stream": true]
        let path: String
        var beta: String?

        switch connection.format {
        case .openAIChat:
            path = "chat/completions"
            body["messages"] = [["role": "system", "content": system]] + messages
        case .openAIResponses:
            path = "responses"
            body["instructions"] = system
            body["input"] = messages
            // Don't keep a copy of the conversation on the service.
            body["store"] = false
        case .anthropicMessages:
            path = "messages"
            body["system"] = system
            body["messages"] = messages
            // Includes the model's thinking, which isn't shown.
            body["max_tokens"] = 32_000
            if connection.provider == .anthropic {
                body["cache_control"] = ["type": "ephemeral"]
                if supportsFallbacks(connection.model) {
                    // If a safety check declines a harmless request, another
                    // Claude model answers instead.
                    body["fallbacks"] = "default"
                    body["output_config"] = ["effort": "medium"]
                    beta = "server-side-fallback-2026-07-01"
                }
            }
        }

        var request = try request(path: path, connection: connection)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let beta { request.setValue(beta, forHTTPHeaderField: "anthropic-beta") }
        request.httpBody = try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
        return request
    }

    private static func supportsFallbacks(_ model: String) -> Bool {
        ["claude-fable-5-2", "claude-fable-5-1", "claude-opus-5-6", "claude-opus-5-5", "claude-opus-5",
         "claude-sonnet-5-6", "claude-sonnet-5-5"].contains(model)
    }

    // MARK: - Responses

    enum Event: Equatable {
        case text(String)
        case finished(String)
        case cutOff(String)
        case ignored
    }

    static func parseEvent(_ payload: String, format: AIFormat) throws -> Event {
        if payload == "[DONE]" { return .finished("") }
        guard let json = try? JSONSerialization.jsonObject(with: Data(payload.utf8)) as? [String: Any] else { return .ignored }
        if let error = json["error"], !(error is NSNull) { throw AIError.service(errorMessage(in: json)) }

        switch format {
        case .openAIChat:
            guard let choice = (json["choices"] as? [[String: Any]])?.first else { return .ignored }
            let text = (choice["delta"] as? [String: Any])?["content"] as? String ?? ""
            switch choice["finish_reason"] as? String {
            case nil, "": return text.isEmpty ? .ignored : .text(text)
            case "length": return .cutOff(text)
            case "content_filter": throw AIError.refused
            default: return .finished(text)
            }

        case .openAIResponses:
            switch json["type"] as? String {
            case "response.output_text.delta": return .text(json["delta"] as? String ?? "")
            case "response.refusal.done": throw AIError.refused
            case "response.completed": return .finished("")
            case "response.incomplete": return .cutOff("")
            case "response.failed": throw AIError.service(errorMessage(in: json["response"] as? [String: Any] ?? [:]))
            case "error": throw AIError.service(errorMessage(in: json))
            default: return .ignored
            }

        case .anthropicMessages:
            let delta = json["delta"] as? [String: Any]
            switch json["type"] as? String {
            case "content_block_delta":
                return delta?["type"] as? String == "text_delta" ? .text(delta?["text"] as? String ?? "") : .ignored
            case "message_delta":
                switch delta?["stop_reason"] as? String {
                case "refusal": throw AIError.refused
                case "max_tokens", "model_context_window_exceeded": return .cutOff("")
                default: return .ignored
                }
            case "message_stop": return .finished("")
            default: return .ignored
            }
        }
    }

    static func parseModels(_ data: Data, provider: AIProvider) throws -> [String] {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = json["data"] as? [[String: Any]] else {
            throw AIError.service("it didn't return a list of models.")
        }
        // The hosted lists mix in models that can't hold a conversation.
        let notChat = ["embedding", "tts", "whisper", "image", "audio", "realtime", "moderation", "dall-e",
                       "transcribe", "sora", "veo", "imagen", "babbage", "davinci", "live", "aqa"]
        return list.compactMap { $0["id"] as? String }
            .map { $0.hasPrefix("models/") ? String($0.dropFirst(7)) : $0 }
            .filter { id in
                guard provider == .openAI || provider == .gemini else { return true }
                return !notChat.contains { id.contains($0) }
            }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    private static func checkStatus(_ response: URLResponse, body: () async throws -> Data) async throws {
        guard let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) else { return }
        let json = (try? await body()).flatMap { data -> [String: Any]? in
            let object = try? JSONSerialization.jsonObject(with: data)
            return object as? [String: Any] ?? (object as? [[String: Any]])?.first
        }
        throw AIError.http(status: http.statusCode, message: json.map(errorMessage) ?? "")
    }

    private static func errorMessage(in json: [String: Any]) -> String {
        let nested = (json["error"] as? [String: Any])?["message"] as? String
        let message = nested ?? json["error"] as? String ?? json["message"] as? String ?? json["detail"] as? String ?? ""
        return String(message.prefix(300))
    }

    private static func readable(_ error: Error) -> Error {
        guard let error = error as? URLError else { return error }
        switch error.code {
        case .cancelled: return CancellationError()
        case .cannotConnectToHost, .cannotFindHost:
            return AIError.cannotConnect("Check the address, and that the service is running.")
        case .appTransportSecurityRequiresSecureConnection: return AIError.insecureAddress
        default: return AIError.cannotConnect(error.localizedDescription)
        }
    }
}
