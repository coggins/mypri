import SwiftUI
import MyPriKit

/// How items the assistant points out are marked. The colors avoid those
/// used for priorities and due dates.
enum HighlightStyle {
    private static let colors = [Color(hex: "3DDC84"), Color(hex: "FF7AD9"), Color(hex: "D4F53C"), Color(hex: "F2F2F7")]

    static func color(_ group: Int) -> Color { colors[group % colors.count] }
}

extension View {
    /// Marks this card if it's highlighted, or dims it if others are.
    func highlighted(by highlight: AssistantHighlight?, id: UUID) -> some View {
        modifier(HighlightModifier(mark: highlight?.mark(for: id), isActive: highlight != nil))
    }
}

private struct HighlightModifier: ViewModifier {
    let mark: AssistantHighlight.Mark?
    let isActive: Bool

    func body(content: Content) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if let mark {
                Label(mark.label, systemImage: "sparkles")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(HighlightStyle.color(mark.group))
                    .lineLimit(1)
                    .padding(.leading, 4)
                    .padding(.top, 2)
            }
            content
                .overlay {
                    if let mark {
                        RoundedRectangle(cornerRadius: 12)
                            .stroke(HighlightStyle.color(mark.group), lineWidth: 2.5)
                            .shadow(color: HighlightStyle.color(mark.group).opacity(0.7), radius: 6)
                            .allowsHitTesting(false)
                    }
                }
        }
        .opacity(isActive && mark == nil ? 0.4 : 1)
        .animation(.easeInOut(duration: 0.25), value: mark)
        .animation(.easeInOut(duration: 0.25), value: isActive)
    }
}

/// In the conversation: what an answer highlighted, with a button to show it
/// again after moving on.
struct HighlightLegendView: View {
    @ObservedObject var session: AssistantSession
    let highlight: AssistantHighlight

    private var isShowing: Bool { session.highlight == highlight }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(highlight.groups.enumerated()), id: \.offset) { index, group in
                HStack(spacing: 6) {
                    Circle().fill(HighlightStyle.color(index)).frame(width: 8, height: 8)
                    Text("\(highlight.groups.count == 1 ? "" : "\(index + 1) · ")\(group.label)")
                        .foregroundColor(.mpTextPrimary)
                    Text(group.ids.count == 1 ? "1 item" : "\(group.ids.count) items")
                        .foregroundColor(.mpTextSecondary)
                }
                .accessibilityElement(children: .combine)
            }
            Button(isShowing ? "Clear Highlight" : "Highlight Again") { session.show(isShowing ? nil : highlight) }
                .controlSize(.small)
        }
        .font(.system(size: 12))
    }
}
