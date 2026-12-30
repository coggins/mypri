import SwiftUI
import MyPriKit

/// The large window: one to three priority columns, closed items along the
/// bottom, and the AI assistant on the right.
struct WorkspaceView: View {
    @ObservedObject var store: PriorityStore
    @ObservedObject var assistant: AssistantSession

    @AppStorage("MyPri.workspace.columnCount") private var columnCount = 3
    /// Which priority each column shows. Always holds all three, so that
    /// adding a column brings in one that isn't showing yet.
    @AppStorage("MyPri.workspace.columns") private var columnOrder = "1,2,3"
    @AppStorage("MyPri.workspace.showAssistant") private var showAssistant = true

    @State private var newTitle = ""
    @State private var searchText = ""
    @FocusState private var isSearchFocused: Bool
    @State private var openItem: OpenItem?

    private struct OpenItem: Identifiable { let id: UUID }

    private var levels: [PriorityLevel] {
        let saved = columnOrder.split(separator: ",").compactMap { Int($0).flatMap(PriorityLevel.init) }
        return Set(saved).count == PriorityLevel.allCases.count ? saved : PriorityLevel.allCases
    }

    private var shownCount: Int { min(max(columnCount, 1), 3) }

    private var query: String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private func matches(_ item: PriorityItem) -> Bool {
        query.isEmpty
            || item.title.lowercased().contains(query)
            || item.notes.lowercased().contains(query)
            || item.assignees.contains { $0.lowercased().contains(query) }
    }

    private var closedItems: [PriorityItem] {
        store.items
            .filter { !$0.isDeleted && $0.isClosed && matches($0) }
            .sorted { ($0.closedAt ?? $0.updatedAt) > ($1.closedAt ?? $1.updatedAt) }
    }

    var body: some View {
        HSplitView {
            VStack(spacing: 0) {
                toolbar
                Divider().overlay(Color.mpBorder)
                if store.isFileUnavailable {
                    FileUnavailableNotice(hasUnsavedChanges: store.hasUnsavedChanges)
                }
                if let highlight = assistant.highlight { highlightBar(highlight) }
                columns
                Divider().overlay(Color.mpBorder)
                ClosedSectionView(store: store, items: closedItems, highlight: assistant.highlight, onOpen: open)
            }
            .frame(minWidth: 690, maxWidth: .infinity, maxHeight: .infinity)
            .layoutPriority(1)

            if showAssistant {
                AssistantPanelView(session: assistant)
                    .frame(minWidth: 300, idealWidth: 360, maxWidth: 560, maxHeight: .infinity)
            }
        }
        .background(MPPanelBackground())
        .preferredColorScheme(.dark)
        .sheet(item: $openItem) { opened in
            VStack(spacing: 0) {
                DetailHostView(store: store, id: opened.id) { openItem = nil }
                Divider().overlay(Color.mpBorder)
                HStack {
                    Text("Changes are saved as you make them.")
                        .font(.system(size: 11))
                        .foregroundColor(.mpTextSecondary)
                    Spacer()
                    Button("Done") { openItem = nil }
                        .buttonStyle(.borderedProminent)
                }
                .padding(14)
            }
            .frame(width: 600, height: 700)
            .background(Color.mpBackground)
            .preferredColorScheme(.dark)
        }
    }

    /// Same as in the side panel: adds the item, then opens it to fill in
    /// the rest.
    private func addAndOpen() {
        let id = store.addItem(title: newTitle)
        newTitle = ""
        open(id)
    }

    private func open(_ id: UUID) { openItem = OpenItem(id: id) }

    // MARK: - Highlight

    private func highlightBar(_ highlight: AssistantHighlight) -> some View {
        // Open items in a column that isn't showing, or hidden by a search.
        let outOfView = store.items.filter { item in
            !item.isDeleted && !item.isClosed && highlight.mark(for: item.id) != nil
                && (!levels.prefix(shownCount).contains(item.priority) || !matches(item))
        }.count
        return HStack(spacing: 10) {
            Image(systemName: "highlighter").foregroundColor(HighlightStyle.color(0))
            Text(highlight.count == 1 ? "1 item highlighted by the assistant" : "\(highlight.count) items highlighted by the assistant")
                .foregroundColor(.mpTextPrimary)
            if outOfView > 0 {
                Button("Show \(outOfView) more") {
                    columnCount = 3
                    searchText = ""
                }
                .help("Show the columns with the other highlighted items")
            }
            Spacer(minLength: 0)
            Button("Clear") { assistant.show(nil) }
        }
        .font(.system(size: 12, weight: .medium))
        .controlSize(.small)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(HighlightStyle.color(0).opacity(0.08))
    }

    // MARK: - Columns

    private var columns: some View {
        HStack(alignment: .top, spacing: 14) {
            ForEach(Array(levels.prefix(shownCount).enumerated()), id: \.element) { index, level in
                PriorityColumnView(
                    store: store,
                    level: level,
                    items: store.openItems(in: level).filter(matches),
                    isFiltering: !query.isEmpty,
                    highlight: assistant.highlight,
                    onChangeLevel: { show($0, inColumn: index) },
                    onOpen: open
                )
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Shows a priority in a column. If another column has it, they swap.
    private func show(_ level: PriorityLevel, inColumn index: Int) {
        var updated = levels
        guard let current = updated.firstIndex(of: level) else { return }
        updated.swapAt(index, current)
        columnOrder = updated.map { String($0.rawValue) }.joined(separator: ",")
    }

    // MARK: - Toolbar

    private var toolbar: some View {
        HStack(spacing: 14) {
            Text("Workspace")
                .font(.system(size: 17, weight: .bold, design: .rounded))
                .foregroundColor(.mpTextPrimary)

            Picker("Columns", selection: $columnCount) {
                ForEach(1...3, id: \.self) { count in
                    Text("\(count)").tag(count)
                }
            }
            .pickerStyle(.segmented)
            .fixedSize()
            .help("How many priority columns to show")

            HStack(spacing: 8) {
                TextField("New priority title", text: $newTitle)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color.mpSurface))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.mpBorder, lineWidth: 1))
                    .onSubmit(addAndOpen)
                Button(action: addAndOpen) {
                    Image(systemName: "plus.circle.fill")
                        .font(.system(size: 18))
                        .foregroundStyle(LinearGradient.mpAccent)
                }
                .buttonStyle(.plain)
                .help("Add Priority")
                .accessibilityLabel("Add priority")
            }
            .frame(minWidth: 130, maxWidth: 380)

            Spacer(minLength: 0)

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11))
                    .foregroundColor(.mpTextTertiary)
                TextField("Search", text: $searchText)
                    .focused($isSearchFocused)
                    .onReceive(NotificationCenter.default.publisher(for: .focusWorkspaceSearch)) { _ in isSearchFocused = true }
                    // Esc clears the search, or leaves the field if it's empty.
                    .onExitCommand {
                        if searchText.isEmpty { isSearchFocused = false } else { searchText = "" }
                    }
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                if !searchText.isEmpty {
                    Button { searchText = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundColor(.mpTextTertiary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear search")
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .frame(minWidth: 100, maxWidth: 240)
            .background(RoundedRectangle(cornerRadius: 6).fill(Color.mpSurface))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.mpBorder, lineWidth: 1))

            Button { store.refresh() } label: {
                Image(systemName: "arrow.clockwise")
            }
            .buttonStyle(.plain)
            .foregroundColor(.mpTextSecondary)
            .help("Refresh from file")
            .accessibilityLabel("Refresh")

            Button { showAssistant.toggle() } label: {
                Image(systemName: "sidebar.right")
                    .foregroundColor(showAssistant ? .mpElectricBlue : .mpTextSecondary)
            }
            .buttonStyle(.plain)
            .help(showAssistant ? "Hide the assistant" : "Show the assistant")
            .accessibilityLabel(showAssistant ? "Hide assistant" : "Show assistant")
        }
        .font(.system(size: 14, weight: .semibold))
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
}

extension Notification.Name {
    /// Posted to put the cursor in the workspace's search field.
    static let focusWorkspaceSearch = Notification.Name("MyPri.focusWorkspaceSearch")
}
