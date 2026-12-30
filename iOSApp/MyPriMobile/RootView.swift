import SwiftUI
import MyPriKit

struct RootView: View {
    @ObservedObject var store: PriorityStore
    var fileName: String?
    var onBecomeActive: () async -> Void
    var onDisconnect: () -> Void

    @State private var path: [UUID] = []
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        NavigationStack(path: $path) {
            MainListView(store: store, headerAccessory: AnyView(fileMenu)) { id in
                path.append(id)
            }
            // The list has its own header, so a bar above it is wasted space.
            .navigationTitle("Priorities")
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: UUID.self) { id in
                DetailView(item: store.binding(for: id), knownAssignees: store.allAssigneeNames) {
                    popDetail()
                }
                .navigationTitle(store.items.first(where: { $0.id == id })?.title ?? "Priority")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Button("Done") { popDetail() }
                            .foregroundStyle(LinearGradient.mpAccent)
                            .fontWeight(.semibold)
                    }
                }
            }
        }
        .tint(Color.mpElectricBlue)
        .preferredColorScheme(.dark)
        .onChange(of: scenePhase) { _, newPhase in
            // Pull in any changes the Mac app made while we were in the
            // background — the file is shared via Google Drive, so there's
            // no push notification when it changes elsewhere. Also moves in
            // anything Siri saved while the file wasn't reachable.
            if newPhase == .active {
                store.refresh()
                Task { await onBecomeActive() }
            }
        }
    }

    private var fileMenu: some View {
        Menu {
            if let fileName {
                Text("Synced file: \(fileName)")
            }
            Button("Disconnect File", role: .destructive, action: onDisconnect)
        } label: {
            Image(systemName: "icloud.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(LinearGradient.mpAccent)
                .frame(minWidth: 24, minHeight: 30)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Synced file")
    }

    private func popDetail() {
        if !path.isEmpty {
            path.removeLast()
        }
    }
}
