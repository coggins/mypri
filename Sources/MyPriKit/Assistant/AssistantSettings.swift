import Foundation
import Security

/// Where API keys are kept. Replaceable in tests.
public protocol SecretStore {
    func read(_ account: String) -> String?
    func save(_ secret: String, for account: String) throws
}

/// Keeps secrets in the login keychain, never in the app's preferences.
public struct KeychainSecretStore: SecretStore {
    private let service = (Bundle.main.bundleIdentifier ?? "com.coggins.mypri") + ".assistant"

    public init() {}

    private func query(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    public func read(_ account: String) -> String? {
        var query = query(account)
        query[kSecReturnData as String] = true
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Saving an empty secret removes it.
    public func save(_ secret: String, for account: String) throws {
        let query = query(account)
        var status: OSStatus
        if secret.isEmpty {
            status = SecItemDelete(query as CFDictionary)
            if status == errSecItemNotFound { status = errSecSuccess }
        } else {
            let value = [kSecValueData as String: Data(secret.utf8)]
            status = SecItemUpdate(query as CFDictionary, value as CFDictionary)
            if status == errSecItemNotFound {
                status = SecItemAdd(query.merging(value) { $1 } as CFDictionary, nil)
            }
        }
        guard status == errSecSuccess else {
            let reason = SecCopyErrorMessageString(status, nil) as String? ?? "error \(status)"
            throw AIError.service("the key couldn't be saved to your keychain (\(reason)).")
        }
    }
}

/// Which service the assistant uses and how to reach each one.
public final class AssistantSettings: ObservableObject {
    private struct Saved: Codable {
        struct Service: Codable { var format: AIFormat; var baseURL: String; var model: String }
        var provider: AIProvider = .anthropic
        var includeNotes = true
        var services: [String: Service] = [:]
    }

    private static let defaultsKey = "MyPri.assistant"
    private let defaults: UserDefaults
    private let secrets: SecretStore
    private var saved: Saved

    @Published public private(set) var connection: AIConnection
    @Published public private(set) var includeNotes: Bool

    public init(defaults: UserDefaults = .standard, secrets: SecretStore = KeychainSecretStore()) {
        self.defaults = defaults
        self.secrets = secrets
        saved = defaults.data(forKey: Self.defaultsKey).flatMap { try? JSONDecoder().decode(Saved.self, from: $0) } ?? Saved()
        includeNotes = saved.includeNotes
        connection = AIConnection(provider: saved.provider)
        connection = connection(for: saved.provider)
    }

    /// The saved setup for a service, or its defaults.
    public func connection(for provider: AIProvider) -> AIConnection {
        let service = saved.services[provider.rawValue]
        return AIConnection(
            provider: provider,
            format: provider == .gateway ? service?.format : nil,
            baseURL: provider.hasEditableAddress ? service?.baseURL : nil,
            model: service?.model,
            apiKey: secrets.read("\(provider.rawValue).key") ?? "",
            // Headers can hold secrets too.
            extraHeaders: provider == .gateway ? secrets.read("\(provider.rawValue).headers") ?? "" : "")
    }

    /// Saves a service's setup and switches to it.
    public func save(_ new: AIConnection, includeNotes: Bool) throws {
        var new = new
        new.apiKey = new.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        new.model = new.model.trimmingCharacters(in: .whitespacesAndNewlines)
        new.baseURL = new.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)

        let old = connection(for: new.provider)
        if old.apiKey != new.apiKey { try secrets.save(new.apiKey, for: "\(new.provider.rawValue).key") }
        if old.extraHeaders != new.extraHeaders { try secrets.save(new.extraHeaders, for: "\(new.provider.rawValue).headers") }

        saved.provider = new.provider
        saved.includeNotes = includeNotes
        saved.services[new.provider.rawValue] = .init(format: new.format, baseURL: new.baseURL, model: new.model)
        defaults.set(try JSONEncoder().encode(saved), forKey: Self.defaultsKey)
        self.includeNotes = includeNotes
        connection = new
    }
}
