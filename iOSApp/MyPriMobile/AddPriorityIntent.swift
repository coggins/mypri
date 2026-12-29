import AppIntents
import Foundation
import MyPriKit

/// "Hey Siri, add a priority in MyPri." Siri asks what to add, then saves it
/// without opening the app, so it works hands-free and from the lock screen.
struct AddPriorityIntent: AppIntent {
    static var title: LocalizedStringResource = "Add Priority"
    static var description = IntentDescription("Adds a new item to your MyPri list.")
    static var openAppWhenRun = false
    static var authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed

    @Parameter(title: "Priority", requestValueDialog: "What's the priority?")
    var text: String

    static var parameterSummary: some ParameterSummary {
        Summary("Add \(\.$text) to MyPri")
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let title = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else {
            throw $text.needsValueError("What's the priority?")
        }

        let saved = await SiriSave.save(PriorityItem(title: title))
        return .result(dialog: "\(saved)")
    }
}

/// Saves an item for Siri and words the spoken reply.
enum SiriSave {
    static func save(_ item: PriorityItem) async -> String {
        let title = PendingItemInbox.shared.add(item).title

        guard DriveBookmark.resolve() != nil else {
            return "I saved \(title). Open MyPri and connect your file to see it in your list."
        }
        if await SharedFileFlush.run(timeout: 6) {
            return "Added \(title) to your priorities."
        }
        return "I saved \(title). It will join your list the next time you open MyPri."
    }
}

struct MyPriShortcuts: AppShortcutsProvider {
    /// Siri only accepts phrases that contain the app's name. It also
    /// answers to the alternative names in Info.plist ("My Priorities").
    @AppShortcutsBuilder
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: AddPriorityIntent(),
            phrases: [
                "Add a priority in \(.applicationName)",
                "Add a priority to \(.applicationName)",
                "Add a priority with \(.applicationName)",
                "Add to \(.applicationName)",
                "Add an item to \(.applicationName)",
                "New priority in \(.applicationName)",
                "New \(.applicationName) priority",
            ],
            shortTitle: "Add Priority",
            systemImageName: "flame.fill"
        )
        if #available(iOS 27.0, *) {
            AppShortcut(
                intent: CreateReminderIntent(),
                phrases: [
                    "Create a reminder in \(.applicationName)",
                    "Add a reminder to \(.applicationName)",
                ],
                shortTitle: "Create Reminder",
                systemImageName: "checklist"
            )
        }
    }
}

/// Moves items waiting in the inbox into the connected file, off the main
/// thread.
enum SharedFileFlush {
    /// Posted on the main thread after waiting items reach the file, so a
    /// list that's already on screen can show them.
    static let didAddItems = Notification.Name("MyPri.didAddItems")

    /// Returns true once everything is in the file, or false if it failed or
    /// took longer than `timeout` (a cloud file can stall with no signal).
    /// After a timeout the work may still finish; if not, the items stay in
    /// the inbox for next time.
    static func run(timeout: TimeInterval) async -> Bool {
        await withCheckedContinuation { continuation in
            let once = Once(continuation)
            DispatchQueue.global(qos: .userInitiated).async {
                guard let url = DriveBookmark.resolve()?.url else { return once.finish(false) }
                let hadItems = !PendingItemInbox.shared.items.isEmpty
                let saved = PendingItemInbox.shared.flush(to: DriveFileIO(url: url))
                if hadItems && saved {
                    // Posted from here so the list also updates when the
                    // save finishes after the timeout.
                    DispatchQueue.main.async {
                        NotificationCenter.default.post(name: didAddItems, object: nil)
                    }
                }
                once.finish(saved)
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { once.finish(false) }
        }
    }

    /// Resumes a continuation with whichever answer comes first.
    private final class Once: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<Bool, Never>?

        init(_ continuation: CheckedContinuation<Bool, Never>) { self.continuation = continuation }

        func finish(_ value: Bool) {
            lock.lock()
            defer { lock.unlock() }
            continuation?.resume(returning: value)
            continuation = nil
        }
    }
}
