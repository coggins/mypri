import SwiftUI
import MyPriKit

/// The AI assistant on the right side of the workspace.
struct AssistantPanelView: View {
    @ObservedObject var session: AssistantSession
    @ObservedObject private var settings: AssistantSettings

    @State private var draft = ""
    @State private var showSettings = false
    @FocusState private var isDraftFocused: Bool

    private static let suggestions = [
        "What should I work on first today?",
        "Suggest a better order for my priorities",
        "What's overdue or coming up soon?",
        "Find possible duplicates",
    ]

    init(session: AssistantSession) {
        self.session = session
        settings = session.settings
    }

    private var setupProblem: String? { settings.connection.setupProblem }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().overlay(Color.mpBorder)
            if setupProblem != nil && session.messages.isEmpty {
                setupPrompt
            } else {
                conversation
                composer
            }
        }
        .background(Color.black.opacity(0.18))
        .sheet(isPresented: $showSettings) {
            AssistantSettingsView(settings: settings) { showSettings = false }
                .preferredColorScheme(.dark)
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "sparkles").foregroundStyle(LinearGradient.mpAccent)
            VStack(alignment: .leading, spacing: 1) {
                Text("Assistant")
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                    .foregroundColor(.mpTextPrimary)
                if setupProblem == nil {
                    Text("\(settings.connection.provider.shortName) · \(settings.connection.model)")
                        .font(.system(size: 11))
                        .foregroundColor(.mpTextSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            Spacer(minLength: 4)
            if !session.messages.isEmpty {
                Button { session.clear() } label: { Image(systemName: "square.and.pencil") }
                    .help("Start a new conversation")
                    .accessibilityLabel("New conversation")
            }
            Button { showSettings = true } label: { Image(systemName: "gearshape") }
                .help("Assistant settings")
                .accessibilityLabel("Assistant settings")
        }
        .buttonStyle(.plain)
        .font(.system(size: 14, weight: .semibold))
        .foregroundColor(.mpTextSecondary)
        .padding(.horizontal, 14)
        .frame(height: 52)
    }

    private var setupPrompt: some View {
        VStack(spacing: 12) {
            Spacer()
            Image(systemName: "sparkles")
                .font(.system(size: 30))
                .foregroundStyle(LinearGradient.mpAccent)
            Text("Connect an AI model")
                .font(.system(size: 15, weight: .bold))
                .foregroundColor(.mpTextPrimary)
            Text("Use Claude, ChatGPT, Gemini, a gateway, or a model running on this Mac.")
                .font(.system(size: 12))
                .foregroundColor(.mpTextSecondary)
                .multilineTextAlignment(.center)
            Button("Set Up…") { showSettings = true }
                .buttonStyle(.borderedProminent)
            Spacer()
        }
        .padding(24)
        .frame(maxWidth: .infinity)
    }

    // MARK: - Conversation

    private var conversation: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if session.messages.isEmpty { suggestions }
                    ForEach(session.messages) { message in
                        AssistantMessageView(session: session, message: message, isLast: message.id == session.messages.last?.id)
                    }
                    Color.clear.frame(height: 1).id("end")
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .onChange(of: session.messages.last?.turn.text) { _ in proxy.scrollTo("end", anchor: .bottom) }
            .onChange(of: session.messages.count) { _ in proxy.scrollTo("end", anchor: .bottom) }
        }
        .frame(maxHeight: .infinity)
    }

    private var suggestions: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Ask about your priorities, or ask for changes. You approve every change.")
                .font(.system(size: 12))
                .foregroundColor(.mpTextSecondary)
                .padding(.bottom, 4)
            ForEach(Self.suggestions, id: \.self) { suggestion in
                Button { session.send(suggestion) } label: {
                    Text(suggestion)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(.mpTextPrimary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Color.mpSurface))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.mpBorder, lineWidth: 1))
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - Composer

    private var composer: some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField("Ask the assistant", text: $draft, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .lineLimit(1...6)
                .focused($isDraftFocused)
                .onSubmit(send)
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.mpSurface))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.mpBorder, lineWidth: 1))

            Button {
                if session.isResponding { session.stop() } else { send() }
            } label: {
                Image(systemName: session.isResponding ? "stop.circle.fill" : "arrow.up.circle.fill")
                    .font(.system(size: 24))
                    .foregroundStyle(LinearGradient.mpAccent)
            }
            .buttonStyle(.plain)
            .disabled(!session.isResponding && !canSend)
            .opacity(session.isResponding || canSend ? 1 : 0.4)
            .padding(.bottom, 3)
            .help(session.isResponding ? "Stop" : "Send")
            .accessibilityLabel(session.isResponding ? "Stop" : "Send")
        }
        .padding(12)
    }

    private var canSend: Bool {
        setupProblem == nil && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func send() {
        guard canSend, !session.isResponding else { return }
        session.send(draft)
        draft = ""
        isDraftFocused = true
    }
}

private struct AssistantMessageView: View {
    @ObservedObject var session: AssistantSession
    let message: AssistantSession.Message
    let isLast: Bool

    var body: some View {
        if message.turn.role == .user {
            Text(message.turn.text)
                .font(.system(size: 13))
                .foregroundColor(.mpTextPrimary)
                .textSelection(.enabled)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 12).fill(Color.mpElectricBlue.opacity(0.18)))
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.leading, 30)
        } else {
            answer
        }
    }

    private var answer: some View {
        let segments = message.segments
        return VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(segments.enumerated()), id: \.offset) { index, segment in
                switch segment {
                case .text(let text):
                    MarkdownText(text: text)
                case .changes(let changes):
                    SuggestedChangesView(session: session, messageID: message.id, segment: index, changes: changes,
                                         applied: message.applied[index])
                case .highlight(let groups):
                    if let highlight = AssistantHighlight(groups, items: session.store.items) {
                        HighlightLegendView(session: session, highlight: highlight)
                    }
                case .pendingChanges:
                    progress("Preparing suggestions…")
                case .unreadableChanges:
                    Label("The model suggested changes in a form MyPri couldn't read. Try asking again.",
                          systemImage: "exclamationmark.triangle")
                        .font(.system(size: 12))
                        .foregroundColor(.mpDueSoon)
                }
            }
            if segments.isEmpty && !message.isComplete { progress("Thinking…") }
            if let error = message.error {
                VStack(alignment: .leading, spacing: 8) {
                    Text(error)
                        .font(.system(size: 12))
                        .foregroundColor(.mpDueSoon)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                    if isLast { Button("Try Again") { session.retry() }.controlSize(.small) }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func progress(_ label: String) -> some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text(label).font(.system(size: 12)).foregroundColor(.mpTextSecondary)
        }
    }
}

/// Changes the assistant suggests, with a button to carry them out.
private struct SuggestedChangesView: View {
    @ObservedObject var session: AssistantSession
    @ObservedObject private var store: PriorityStore
    let messageID: UUID
    let segment: Int
    let changes: [AssistantChange]
    let applied: AppliedChanges?

    init(session: AssistantSession, messageID: UUID, segment: Int, changes: [AssistantChange], applied: AppliedChanges?) {
        self.session = session
        store = session.store
        self.messageID = messageID
        self.segment = segment
        self.changes = changes
        self.applied = applied
    }

    var body: some View {
        let descriptions = applied?.descriptions ?? changes.map { ChangeDescription($0, items: store.items) }
        VStack(alignment: .leading, spacing: 10) {
            Text(applied == nil ? "Suggested changes" : "Changes applied")
                .font(.system(size: 12, weight: .bold))
                .foregroundColor(.mpTextPrimary)
            ForEach(Array(descriptions.enumerated()), id: \.offset) { _, description in
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: description.icon)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(description.isValid ? .mpElectricBlue : .mpTextTertiary)
                        .frame(width: 14, height: 16)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(description.title).foregroundColor(.mpTextPrimary)
                        if !description.detail.isEmpty {
                            Text(description.detail).foregroundColor(.mpTextSecondary)
                        }
                    }
                    .font(.system(size: 12))
                    .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
            HStack {
                if let applied {
                    Label(applied.skipped == 0 ? "Done" : "Done, \(applied.skipped) skipped", systemImage: "checkmark.circle.fill")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(.mpElectricBlue)
                    Spacer()
                    Button("Undo") { session.undo(messageID: messageID, segment: segment) }
                } else {
                    Button(changes.count == 1 ? "Apply" : "Apply All") {
                        session.apply(changes, messageID: messageID, segment: segment)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!descriptions.contains { $0.isValid })
                }
            }
            .controlSize(.small)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.mpSurface))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.mpElectricBlue.opacity(0.35), lineWidth: 1))
    }
}

/// Plain-text rendering of the simple Markdown models write: headings,
/// bullets, bold, italics, code and links.
private struct MarkdownText: View {
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach(Array(text.components(separatedBy: "\n").enumerated()), id: \.offset) { _, line in
                lineView(line)
            }
        }
        .font(.system(size: 13))
        .foregroundColor(.mpTextPrimary)
        .textSelection(.enabled)
    }

    @ViewBuilder
    private func lineView(_ line: String) -> some View {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        let indent = CGFloat(min(line.prefix { $0 == " " }.count, 8)) * 4
        if trimmed.isEmpty || trimmed == "---" {
            Color.clear.frame(height: 3)
        } else if let heading = trimmed.range(of: "^#{1,6} ", options: .regularExpression) {
            Text(inline(String(trimmed[heading.upperBound...]))).fontWeight(.bold).padding(.top, 3)
        } else if let bullet = trimmed.range(of: "^([-*+•]|\\d+[.)]) ", options: .regularExpression) {
            let marker = trimmed[bullet].trimmingCharacters(in: .whitespaces)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(marker.first?.isNumber == true ? marker : "•").foregroundColor(.mpTextSecondary)
                Text(inline(String(trimmed[bullet.upperBound...]))).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.leading, indent)
        } else {
            Text(inline(trimmed)).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func inline(_ string: String) -> AttributedString {
        (try? AttributedString(markdown: string, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(string)
    }
}
