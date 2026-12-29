import Foundation

/// Abstracts *where* the priorities JSON lives so `PriorityStore` itself
/// stays platform-agnostic. macOS reads/writes a plain file path; iOS reads
////writes through a security-scoped URL obtained from the Files picker
/// (which is how Google Drive, iCloud Drive, etc. expose files to apps).
public protocol PriorityStoreIO: AnyObject {
    /// The file's contents, or nil if it couldn't be read for any reason.
    func read() -> Data?
    func write(_ data: Data)
    /// True only if there's definitely no file yet and it's safe to create
    /// one. When unsure, false: `PriorityStore` never writes over a file it
    /// couldn't read.
    var canCreateFile: Bool { get }
}

public extension PriorityStoreIO {
    var canCreateFile: Bool { false }
}

/// Plain-path file I/O usable on any platform (no sandboxing concerns).
/// This is what the Mac app uses for its Application Support default
/// location and for any custom path chosen via NSSavePanel.
public final class LocalFileIO: PriorityStoreIO {
    public let url: URL

    public init(url: URL) {
        self.url = url
    }

    public func read() -> Data? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try? Data(contentsOf: url)
    }

    /// A missing folder doesn't count: it usually means a cloud drive isn't
    /// running, not that the file is new.
    public var canCreateFile: Bool {
        var isDirectory: ObjCBool = false
        let folder = url.deletingLastPathComponent().path
        return FileManager.default.fileExists(atPath: folder, isDirectory: &isDirectory)
            && isDirectory.boolValue
            && !FileManager.default.fileExists(atPath: url.path)
    }

    public func write(_ data: Data) {
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try data.write(to: url, options: .atomic)
        } catch {
            print("MyPriKit LocalFileIO: failed to write \(url.path): \(error)")
        }
    }
}
