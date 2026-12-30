import SwiftUI

/// Shown above a list while the data file can't be read.
public struct FileUnavailableNotice: View {
    let hasUnsavedChanges: Bool

    public init(hasUnsavedChanges: Bool) {
        self.hasUnsavedChanges = hasUnsavedChanges
    }

    public var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
            Text(hasUnsavedChanges
                ? "Can't read your data file. Your latest changes aren't saved yet, so keep MyPri open. Trying again…"
                : "Can't read your data file, so items may be missing here. Trying again…")
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .font(.system(size: 12, weight: .medium))
        .foregroundColor(.mpDueSoon)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color.mpDueSoon.opacity(0.12))
        .accessibilityElement(children: .combine)
    }
}
