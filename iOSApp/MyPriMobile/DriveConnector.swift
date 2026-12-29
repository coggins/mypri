import Combine
import Foundation
import MyPriKit

/// The saved link to the user's chosen data file. Separate from
/// `DriveConnector` so Siri can reach the file without any UI running.
enum DriveBookmark {
    static let key = "MyPri.driveBookmark"

    static func resolve() -> (url: URL, isStale: Bool)? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        var isStale = false
        guard let url = try? URL(
            resolvingBookmarkData: data,
            options: [],
            relativeTo: nil,
            bookmarkDataIsStale: &isStale
        ) else { return nil }
        return (url, isStale)
    }
}

/// Owns the connection to the shared priorities file: resolves a persisted
/// security-scoped bookmark at launch, and lets the user (re)connect to a
/// file through the system Files picker.
@MainActor
final class DriveConnector: ObservableObject {
    @Published private(set) var store: PriorityStore?
    @Published private(set) var fileName: String?

    private var itemsAddedObserver: AnyCancellable?

    init() {
        resolveExistingBookmark()
        // Siri runs inside this app, so show its items right away even if
        // the list is already open.
        itemsAddedObserver = NotificationCenter.default
            .publisher(for: SharedFileFlush.didAddItems)
            .sink { [weak self] _ in
                MainActor.assumeIsolated { self?.store?.refresh() }
            }
    }

    private func resolveExistingBookmark() {
        guard let (url, isStale) = DriveBookmark.resolve() else { return }

        attach(url: url)
        if isStale {
            refreshBookmark(for: url)
        }
    }

    private func attach(url: URL) {
        let io = DriveFileIO(url: url)
        let newStore = PriorityStore(io: io)
        store = newStore
        fileName = url.lastPathComponent
        DueDateNotifier.shared.attach(to: newStore)
        Task { await syncPendingItems() }
    }

    /// Brings in anything added through Siri, plus changes made on the Mac.
    func syncPendingItems() async {
        _ = await SharedFileFlush.run(timeout: 10)
        store?.refresh()
    }

    private func refreshBookmark(for url: URL) {
        guard url.startAccessingSecurityScopedResource() else { return }
        defer { url.stopAccessingSecurityScopedResource() }
        if let data = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) {
            UserDefaults.standard.set(data, forKey: DriveBookmark.key)
        }
    }

    /// Connects to a file the user just picked (either an existing file, or
    /// one freshly created via the export flow — either way its content is
    /// already valid JSON by the time we get here).
    func connect(to url: URL) {
        guard url.startAccessingSecurityScopedResource() else { return }
        defer { url.stopAccessingSecurityScopedResource() }
        guard let bookmark = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) else {
            return
        }
        UserDefaults.standard.set(bookmark, forKey: DriveBookmark.key)
        attach(url: url)
    }

    func disconnect() {
        UserDefaults.standard.removeObject(forKey: DriveBookmark.key)
        store = nil
        fileName = nil
        DueDateNotifier.shared.detach()
    }
}
