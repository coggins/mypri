import SwiftUI
import MyPriKit

/// Closed items along the bottom of the workspace. Collapsed whenever the
/// workspace opens.
struct ClosedSectionView: View {
    @ObservedObject var store: PriorityStore
    let items: [PriorityItem]
    let highlight: AssistantHighlight?
    var onOpen: (UUID) -> Void

    @State private var isExpanded = false

    private var highlightedCount: Int {
        items.filter { highlight?.mark(for: $0.id) != nil }.count
    }

    /// Highlighted items first, so they're easy to find among many.
    private var orderedItems: [PriorityItem] {
        guard let highlight, highlightedCount > 0 else { return items }
        return items.filter { highlight.mark(for: $0.id) != nil } + items.filter { highlight.mark(for: $0.id) == nil }
    }

    var body: some View {
        VStack(spacing: 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) { isExpanded.toggle() }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .bold))
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    Image(systemName: "archivebox")
                    Text("Closed (\(items.count))")
                    if highlightedCount > 0 {
                        Text("\(highlightedCount) highlighted").foregroundColor(HighlightStyle.color(0))
                    }
                    Spacer()
                }
                .font(.system(size: 12, weight: .bold))
                .foregroundColor(.mpTextSecondary)
                .padding(.horizontal, 16)
                .padding(.vertical, 11)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")

            if isExpanded {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 280), spacing: 10, alignment: .top)], spacing: 10) {
                        ForEach(orderedItems) { item in
                            ItemRowView(
                                item: item,
                                onOpen: { onOpen(item.id) },
                                onDelete: { store.delete(id: item.id) },
                                onSetPriority: { store.setPriority(id: item.id, to: $0) },
                                onToggleClosed: { store.setClosed(id: item.id, closed: false) }
                            )
                            .onTapGesture { onOpen(item.id) }
                            .accessibilityAddTraits(.isButton)
                            .highlighted(by: highlight, id: item.id)
                            .draggable(item.id.uuidString)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 14)
                }
                .frame(height: 230)
            }
        }
        // Keeps the cards inside this section while it opens and closes.
        .clipped()
    }
}
