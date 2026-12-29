import AppIntents
import Foundation
import GeoToolbox
import MyPriKit
import UniformTypeIdentifiers

// Describes MyPri to Siri as a reminders app, using Apple's `.reminders`
// schemas (iOS 27, Apple Intelligence). That lets the item be part of the
// sentence: "Create a reminder called call the dentist in MyPri."
//
// The property names and types are fixed by Apple's schemas, including ones
// MyPri has no use for. `AddPriorityIntent` covers devices without this.

@available(iOS 27.0, *)
@AppIntent(schema: .reminders.createReminder)
struct CreateReminderIntent {
    static var openAppWhenRun = false
    static var authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed

    var title: String
    var list: ReminderListEntity?
    var note: AttributedString?
    var isFlagged: Bool?
    // Empty defaults, or Siri stops to ask for each of these.
    @Parameter(default: [], supportedContentTypes: [.image]) var images: [IntentFile]
    @Parameter(default: []) var tags: Set<String>
    @Parameter(default: []) var urls: [URL]
    var dueDate: DateComponents?
    var recurrence: Calendar.RecurrenceRule?
    var locationTrigger: ReminderLocationEntity?
    var section: ReminderSectionEntity?

    func perform() async throws -> some ReturnsValue<ReminderEntity> & ProvidesDialog {
        guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw $title.needsValueError("What's the priority?")
        }

        var notes = note.map { String($0.characters) } ?? ""
        if !tags.isEmpty {
            notes += (notes.isEmpty ? "" : "\n") + tags.sorted().map { "#\($0)" }.joined(separator: " ")
        }
        let item = PriorityItem(
            title: title,
            notes: notes,
            links: urls.map { LinkItem(title: "", urlString: $0.absoluteString) },
            // "Flagged" is the closest thing Siri has to a top priority.
            priority: isFlagged == true ? .p1 : .p2,
            dueDate: dueDate.flatMap { PriorityItem.dueDate(from: $0) }
        )

        var reply = await SiriSave.save(item)
        // Say what was left out, rather than let it be missed later.
        var unsupported: [String] = []
        if recurrence != nil { unsupported.append("repeating items") }
        if !images.isEmpty { unsupported.append("pictures") }
        if !unsupported.isEmpty {
            reply += " MyPri doesn't support \(unsupported.formatted(.list(type: .or))), so I left that out."
        }
        return .result(value: ReminderEntity(item), dialog: "\(reply)")
    }
}

@available(iOS 27.0, *)
@AppEntity(schema: .reminders.reminder)
struct ReminderEntity {
    static let defaultQuery = ReminderQuery()

    let id: UUID
    var title: String
    var note: AttributedString?
    var tags: Set<String>
    var urls: [URL]
    var dueDate: DateComponents?
    var recurrence: Calendar.RecurrenceRule?
    var isCompleted: Bool
    var isFlagged: Bool?
    var creationDate: Date?
    var completionDate: Date?
    var list: ReminderListEntity
    var locationTrigger: ReminderLocationEntity?

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(title)")
    }

    init(_ item: PriorityItem) {
        id = item.id
        title = item.title
        note = item.notes.isEmpty ? nil : AttributedString(item.notes)
        tags = []
        urls = item.links.compactMap(\.normalizedURL)
        dueDate = item.dueDate.map { Calendar.current.dateComponents([.year, .month, .day], from: $0) }
        recurrence = nil
        isCompleted = item.isClosed
        isFlagged = item.priority == .p1
        creationDate = item.createdAt
        completionDate = item.closedAt
        list = .main
        locationTrigger = nil
    }

    struct ReminderQuery: EntityQuery {
        func entities(for identifiers: [UUID]) async throws -> [ReminderEntity] {
            let wanted = Set(identifiers)
            var found: [UUID: PriorityItem] = [:]
            for item in PendingItemInbox.shared.items { found[item.id] = item }
            if let url = DriveBookmark.resolve()?.url,
               let data = DriveFileIO(url: url).read(),
               let items = PriorityStore.decode(data) {
                for item in items { found[item.id] = item }
            }
            return found.values.filter { wanted.contains($0.id) && !$0.isDeleted }.map(ReminderEntity.init)
        }
    }
}

/// MyPri has a single list, so there's exactly one of these.
@available(iOS 27.0, *)
@AppEntity(schema: .reminders.list)
struct ReminderListEntity {
    static let defaultQuery = ListQuery()
    static var main: ReminderListEntity { ReminderListEntity() }

    let id: String
    var name: String
    var type: ReminderListType

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)", synonyms: ["My Priorities", "Priorities", "My Priority List"])
    }

    private init() {
        id = "main"
        name = "MyPri"
        type = .standard
    }

    struct ListQuery: EntityStringQuery {
        func entities(for identifiers: [String]) async throws -> [ReminderListEntity] {
            identifiers.contains("main") ? [.main] : []
        }
        /// Matches "MyPri", "my pri" and "my priorities", but not the name
        /// of some other list, such as "groceries".
        func entities(matching string: String) async throws -> [ReminderListEntity] {
            let spoken = string.lowercased().filter(\.isLetter)
            return spoken.contains("pri") ? [.main] : []
        }
        func suggestedEntities() async throws -> [ReminderListEntity] { [.main] }
    }
}

@available(iOS 27.0, *)
@AppEnum(schema: .reminders.listType)
enum ReminderListType: String {
    case standard

    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [.standard: "Standard"]
}

// MARK: - Required by the schema, not used by MyPri

@available(iOS 27.0, *)
@AppEntity(schema: .reminders.section)
struct ReminderSectionEntity {
    static let defaultQuery = SectionQuery()

    let id: String
    var name: String
    var list: ReminderListEntity

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }

    struct SectionQuery: EntityStringQuery {
        func entities(for identifiers: [String]) async throws -> [ReminderSectionEntity] { [] }
        func entities(matching string: String) async throws -> [ReminderSectionEntity] { [] }
    }
}

@available(iOS 27.0, *)
@AppEntity(schema: .reminders.locationTrigger)
struct ReminderLocationEntity {
    static let defaultQuery = LocationQuery()

    let id: String
    var place: GeoToolbox.PlaceDescriptor
    var event: ReminderLocationEvent

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "Location") }

    struct LocationQuery: EntityStringQuery {
        func entities(for identifiers: [String]) async throws -> [ReminderLocationEntity] { [] }
        func entities(matching string: String) async throws -> [ReminderLocationEntity] { [] }
    }
}

@available(iOS 27.0, *)
@AppEnum(schema: .reminders.locationTriggerEvent)
enum ReminderLocationEvent: String {
    case arrive
    case depart

    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [.arrive: "Arrive", .depart: "Depart"]
}
