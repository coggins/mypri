import SwiftUI
import MyPriKit

/// One workspace column: the open items of a single priority. Items can be
/// dragged within it to reorder them, or to another column to change their
/// priority.
struct PriorityColumnView: View {
    @ObservedObject var store: PriorityStore
    let level: PriorityLevel
    let items: [PriorityItem]
    let isFiltering: Bool
    let highlight: AssistantHighlight?
    var onChangeLevel: (PriorityLevel) -> Void
    var onOpen: (UUID) -> Void

    @State private var newTitle = ""
    /// The card a drag is over; the dragged item would go above it.
    @State private var targetedID: UUID?
    @State private var isEndTargeted = false

    var body: some View {
        VStack(spacing: 10) {
            header
            addField
            GeometryReader { area in
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(items) { item in card(item) }
                            columnEnd
                        }
                        .frame(minHeight: area.size.height, alignment: .top)
                        .contentShape(Rectangle())
                    }
                    .onChange(of: highlight) { highlight in
                        guard let highlight, let first = items.first(where: { highlight.mark(for: $0.id) != nil }) else { return }
                        withAnimation { proxy.scrollTo(first.id, anchor: .center) }
                    }
                }
            }
            // Anywhere that isn't a card: dropping there puts the item last.
            .dropDestination(for: String.self) { dropped, _ in
                drop(dropped, before: nil)
            } isTargeted: { isEndTargeted = $0 }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 14).fill(Color.white.opacity(0.025)))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(isEndTargeted || targetedID != nil ? level.color.opacity(0.7) : Color.mpBorder, lineWidth: 1)
        )
    }

    private var header: some View {
        HStack(spacing: 8) {
            Menu {
                ForEach(PriorityLevel.allCases) { choice in
                    Button {
                        onChangeLevel(choice)
                    } label: {
                        if choice == level {
                            Label("\(choice.label) · \(choice.description)", systemImage: "checkmark")
                        } else {
                            Text("\(choice.label) · \(choice.description)")
                        }
                    }
                }
            } label: {
                Text("\(level.label) · \(level.description)")
                    .font(.system(size: 14, weight: .bold))
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("Choose which priority this column shows")

            Spacer()

            Text("\(items.count)")
                .font(.system(size: 12, weight: .bold, design: .rounded))
                .foregroundColor(level.color)
                .fixedSize()
                .padding(.horizontal, 8)
                .padding(.vertical, 2)
                .background(Capsule().fill(level.color.opacity(0.15)))
                .accessibilityLabel("\(items.count) items")
        }
    }

    private var addField: some View {
        HStack(spacing: 6) {
            Image(systemName: "plus")
                .font(.system(size: 11, weight: .bold))
                .foregroundColor(level.color)
            TextField("Add to \(level.label)", text: $newTitle)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .onSubmit {
                    guard !newTitle.trimmingCharacters(in: .whitespaces).isEmpty else { return }
                    store.addItem(title: newTitle, priority: level)
                    newTitle = ""
                }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.mpSurface))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.mpBorder, lineWidth: 1))
    }

    private func card(_ item: PriorityItem) -> some View {
        ItemRowView(
            item: item,
            onOpen: { onOpen(item.id) },
            onDelete: { store.delete(id: item.id) },
            onSetPriority: { store.setPriority(id: item.id, to: $0) },
            onToggleClosed: { store.setClosed(id: item.id, closed: true) }
        )
        .onTapGesture { onOpen(item.id) }
        .accessibilityAddTraits(.isButton)
        .highlighted(by: highlight, id: item.id)
        .draggable(item.id.uuidString)
        .padding(.vertical, 4)
        .overlay(alignment: .top) {
            if targetedID == item.id { insertionLine }
        }
        .dropDestination(for: String.self) { dropped, _ in
            drop(dropped, before: item.id)
        } isTargeted: { targeted in
            if targeted {
                targetedID = item.id
            } else if targetedID == item.id {
                targetedID = nil
            }
        }
    }

    private var columnEnd: some View {
        ZStack(alignment: .top) {
            Color.clear
            if isEndTargeted && targetedID == nil { insertionLine }
            if items.isEmpty {
                Text(isFiltering ? "No matches" : "Nothing here. Add one above, or drag one in.")
                    .font(.system(size: 12))
                    .foregroundColor(.mpTextTertiary)
                    .multilineTextAlignment(.center)
                    .padding(.top, 36)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 80, maxHeight: .infinity)
    }

    private var insertionLine: some View {
        Capsule().fill(level.color).frame(height: 3).allowsHitTesting(false)
    }

    private func drop(_ dropped: [String], before target: UUID?) -> Bool {
        targetedID = nil
        isEndTargeted = false
        guard let id = dropped.first.flatMap(UUID.init(uuidString:)), store.index(of: id) != nil else { return false }
        withAnimation(.easeInOut(duration: 0.2)) {
            store.move(id: id, to: level, before: target)
        }
        return true
    }
}
