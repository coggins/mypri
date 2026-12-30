import Foundation

/// The AI services the assistant can connect to.
public enum AIProvider: String, CaseIterable, Codable, Identifiable, Sendable {
    case anthropic, openAI, gemini, local, gateway

    public var id: String { rawValue }

    public var name: String {
        switch self {
        case .anthropic: return "Claude (Anthropic)"
        case .openAI: return "ChatGPT (OpenAI)"
        case .gemini: return "Gemini (Google)"
        case .local: return "Local model (Ollama and similar)"
        case .gateway: return "LLM gateway"
        }
    }

    /// Name for running text, such as "Sent to Claude".
    public var shortName: String {
        switch self {
        case .anthropic: return "Claude"
        case .openAI: return "ChatGPT"
        case .gemini: return "Gemini"
        case .local: return "Local model"
        case .gateway: return "Gateway"
        }
    }

    public var defaultBaseURL: String {
        switch self {
        case .anthropic: return "https://api.anthropic.com/v1"
        case .openAI: return "https://api.openai.com/v1"
        case .gemini: return "https://generativelanguage.googleapis.com/v1beta/openai"
        case .local: return "http://localhost:11434/v1"
        case .gateway: return ""
        }
    }

    /// The hosted services live at a fixed address.
    public var hasEditableAddress: Bool { self == .local || self == .gateway }
    public var requiresKey: Bool { self != .local && self != .gateway }

    public var defaultFormat: AIFormat {
        switch self {
        case .anthropic: return .anthropicMessages
        case .openAI: return .openAIResponses
        case .gemini, .local, .gateway: return .openAIChat
        }
    }

    /// Other services' models are picked from the list the service returns.
    public var defaultModel: String { self == .anthropic ? "claude-opus-5-6" : "" }

    public var keyPageURL: URL? {
        switch self {
        case .anthropic: return URL(string: "https://platform.claude.com/settings/keys")
        case .openAI: return URL(string: "https://platform.openai.com/api-keys")
        case .gemini: return URL(string: "https://aistudio.google.com/apikey")
        case .local, .gateway: return nil
        }
    }
}

/// The request formats in use across those services.
public enum AIFormat: String, CaseIterable, Codable, Identifiable, Sendable {
    case openAIChat, openAIResponses, anthropicMessages

    public var id: String { rawValue }

    public var name: String {
        switch self {
        case .openAIChat: return "OpenAI Chat Completions (most common)"
        case .openAIResponses: return "OpenAI Responses"
        case .anthropicMessages: return "Anthropic Messages"
        }
    }
}

/// Everything needed to talk to one service.
public struct AIConnection: Equatable, Sendable {
    public var provider: AIProvider
    public var format: AIFormat
    public var baseURL: String
    public var model: String
    public var apiKey: String
    /// Extra request headers, one "Name: value" per line. Some gateways
    /// need them for routing or their own sign-in.
    public var extraHeaders: String

    public init(
        provider: AIProvider,
        format: AIFormat? = nil,
        baseURL: String? = nil,
        model: String? = nil,
        apiKey: String = "",
        extraHeaders: String = ""
    ) {
        self.provider = provider
        self.format = format ?? provider.defaultFormat
        self.baseURL = baseURL ?? provider.defaultBaseURL
        self.model = model ?? provider.defaultModel
        self.apiKey = apiKey
        self.extraHeaders = extraHeaders
    }

    /// What's still missing before a message can be sent, or nil.
    public var setupProblem: String? {
        if provider.requiresKey && apiKey.isEmpty { return "Add an API key for \(provider.shortName)." }
        if baseURL.trimmingCharacters(in: .whitespaces).isEmpty { return "Add the gateway's address." }
        if model.trimmingCharacters(in: .whitespaces).isEmpty { return "Choose a model." }
        return nil
    }
}

public struct ChatTurn: Equatable, Sendable {
    public enum Role: String, Sendable { case user, assistant }
    public var role: Role
    public var text: String

    public init(role: Role, text: String) {
        self.role = role
        self.text = text
    }
}

public enum AIError: LocalizedError, Equatable {
    case badAddress(String)
    case insecureAddress
    case cannotConnect(String)
    case http(status: Int, message: String)
    case service(String)
    case refused
    case endedEarly

    public var errorDescription: String? {
        switch self {
        case .badAddress(let address):
            return "\"\(address)\" isn't a valid address. It should look like https://example.com/v1."
        case .insecureAddress:
            return "Use an https:// address. Unencrypted http:// only works for this Mac and your local network."
        case .cannotConnect(let detail):
            return "Couldn't connect. \(detail)"
        case .http(let status, let message):
            let hint: String
            switch status {
            case 300..<400: hint = "The address redirects somewhere else. Enter the final address instead."
            case 401, 403: hint = "The API key wasn't accepted."
            case 404: hint = "Not found. Check the model name and the address, which usually ends in /v1."
            case 429: hint = "The service's usage limit was reached, or the account is out of credit."
            case 500...: hint = "The service is having trouble. Try again in a moment."
            default: hint = "The service rejected the request."
            }
            return message.isEmpty ? "\(hint) (Error \(status))" : "\(hint) (Error \(status): \(message))"
        case .service(let message):
            return "The service reported a problem: \(message)"
        case .refused:
            return "The model declined to answer this one. Try rewording it."
        case .endedEarly:
            return "The connection closed before the answer was finished."
        }
    }
}
