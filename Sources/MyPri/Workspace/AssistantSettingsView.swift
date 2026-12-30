import SwiftUI
import MyPriKit

/// Chooses the AI service and model the assistant uses.
struct AssistantSettingsView: View {
    @ObservedObject var settings: AssistantSettings
    var onClose: () -> Void

    @State private var draft: AIConnection
    @State private var includeNotes: Bool
    @State private var models: [String] = []
    @State private var status: Status = .idle
    @State private var saveError: String?

    private enum Status: Equatable {
        case idle, checking, connected(Int), failed(String)
    }

    private let client = AIClient()

    init(settings: AssistantSettings, onClose: @escaping () -> Void) {
        self.settings = settings
        self.onClose = onClose
        _draft = State(initialValue: settings.connection)
        _includeNotes = State(initialValue: settings.includeNotes)
    }

    private var canCheck: Bool {
        status != .checking && !(draft.provider.requiresKey && draft.apiKey.isEmpty)
            && !draft.baseURL.trimmingCharacters(in: .whitespaces).isEmpty
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    Picker("Service", selection: Binding(get: { draft.provider }, set: switchTo)) {
                        ForEach(AIProvider.allCases) { Text($0.name).tag($0) }
                    }
                    if draft.provider.hasEditableAddress {
                        TextField("Address", text: $draft.baseURL, prompt: Text("https://gateway.example.com/v1"))
                    }
                    if draft.provider == .gateway {
                        Picker("Request format", selection: $draft.format) {
                            ForEach(AIFormat.allCases) { Text($0.name).tag($0) }
                        }
                    }
                    SecureField(draft.provider.requiresKey ? "API key" : "API key (if needed)", text: $draft.apiKey)
                    if let url = draft.provider.keyPageURL {
                        Link("Get a key from \(url.host ?? "")", destination: url).font(.system(size: 11))
                    }
                    if draft.provider == .gateway {
                        TextField("Extra headers", text: $draft.extraHeaders, prompt: Text("Name: value"), axis: .vertical)
                            .lineLimit(2...5)
                            .help("Optional. One per line, as Name: value.")
                    }
                } footer: {
                    if draft.provider == .local {
                        note("For Ollama, keep this address. For LM Studio, it's usually http://localhost:1234/v1.")
                    }
                }

                Section {
                    HStack {
                        TextField("Model", text: $draft.model, prompt: Text(models.isEmpty ? "Model name" : "Choose a model"))
                        if !models.isEmpty {
                            Menu("Choose") {
                                ForEach(models, id: \.self) { model in
                                    Button(model) { draft.model = model }
                                }
                            }
                            .fixedSize()
                        }
                    }
                    HStack {
                        Button("Check Connection") { check() }.disabled(!canCheck)
                        statusView
                    }
                }

                Section {
                    Toggle("Include item notes", isOn: $includeNotes)
                } footer: {
                    note(privacyNote)
                }
            }
            .formStyle(.grouped)

            if let saveError {
                Text(saveError).font(.system(size: 12)).foregroundColor(.mpDueNow).padding(.horizontal, 20)
            }
            HStack {
                Spacer()
                Button("Cancel", action: onClose).keyboardShortcut(.cancelAction)
                Button("Save", action: save).keyboardShortcut(.defaultAction).disabled(draft.setupProblem != nil)
            }
            .padding(16)
        }
        .frame(width: 520, height: 540)
        .onAppear { if canCheck { check() } }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundColor(.mpTextSecondary)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var privacyNote: String {
        let what = "Each message you send includes your open priorities and those closed in the last 30 days"
            + (includeNotes ? ", with their notes" : "") + "."
        switch draft.provider {
        case .local: return what + " They go to the address above. Keys are kept in your Mac's keychain."
        case .gateway: return what + " They go to your gateway and the AI service behind it. Keys are kept in your Mac's keychain."
        default: return what + " They go to \(draft.provider.shortName), which may charge your account. Keys are kept in your Mac's keychain."
        }
    }

    @ViewBuilder
    private var statusView: some View {
        switch status {
        case .idle: EmptyView()
        case .checking: ProgressView().controlSize(.small)
        case .connected(let count):
            Label(count == 1 ? "Connected, 1 model" : "Connected, \(count) models", systemImage: "checkmark.circle.fill")
                .font(.system(size: 12))
                .foregroundColor(.green)
        case .failed(let reason):
            Text(reason)
                .font(.system(size: 12))
                .foregroundColor(.mpDueSoon)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func switchTo(_ provider: AIProvider) {
        draft = settings.connection(for: provider)
        models = []
        status = .idle
        if canCheck { check() }
    }

    /// Asks the service for its models, which also proves the address and
    /// key work. It doesn't send any priorities.
    private func check() {
        let checked = draft
        status = .checking
        Task { @MainActor in
            do {
                let found = try await client.models(for: checked)
                guard checked.provider == draft.provider else { return }
                models = found
                status = .connected(found.count)
                if draft.model.isEmpty && found.count == 1 { draft.model = found[0] }
            } catch {
                guard checked.provider == draft.provider else { return }
                status = .failed(error.localizedDescription)
            }
        }
    }

    private func save() {
        do {
            try settings.save(draft, includeNotes: includeNotes)
            onClose()
        } catch {
            saveError = error.localizedDescription
        }
    }
}
