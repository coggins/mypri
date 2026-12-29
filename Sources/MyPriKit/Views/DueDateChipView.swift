import SwiftUI

public extension DueStatus {
    /// Neutral when far off, amber within 3 days, red-orange for tomorrow,
    /// deeper red for today and overdue.
    var color: Color {
        switch self {
        case .upcoming: return .mpTextSecondary
        case .soon: return .mpDueSoon
        case .tomorrow: return .mpDueTomorrow
        case .today, .overdue: return .mpDueNow
        }
    }

    var symbolName: String {
        switch self {
        case .upcoming: return "calendar"
        case .soon, .tomorrow: return "clock"
        case .today: return "bell.fill"
        case .overdue: return "exclamationmark.triangle.fill"
        }
    }
}

/// Small capsule showing an item's due date, colored by how close it is.
public struct DueDateChipView: View {
    let status: DueStatus
    let dueDate: Date

    public init(status: DueStatus, dueDate: Date) {
        self.status = status
        self.dueDate = dueDate
    }

    public var body: some View {
        HStack(spacing: 4) {
            Image(systemName: status.symbolName)
                .font(.system(size: 9, weight: .bold))
            Text(status.label(dueDate: dueDate))
                .font(.system(size: 10, weight: .bold))
        }
        .foregroundColor(status.color)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(Capsule().fill(status.color.opacity(status.needsAttention ? 0.16 : 0.08)))
        .overlay(Capsule().stroke(status.color.opacity(0.4), lineWidth: 1))
        .help(dueDate.formatted(date: .complete, time: .omitted))
    }
}
