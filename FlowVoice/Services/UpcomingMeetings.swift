import EventKit
import Foundation
import FlowVoiceCore

/// Today's and tomorrow's meetings from the calendars on this iPhone, including a Google account
/// added in iOS Settings. They are read on the phone and are not saved, sent or synced.
@MainActor
final class UpcomingMeetings: ObservableObject {
    struct Item: Identifiable, Equatable {
        var id: String
        var title: String
        var start: Date
        var end: Date
        var link: URL?
    }

    @Published private(set) var items: [Item] = []
    @Published private(set) var access = EKEventStore.authorizationStatus(for: .event)
    private let store = EKEventStore()
    private var observer: NSObjectProtocol?

    init() {
        observer = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        refresh()
    }

    deinit { if let observer { NotificationCenter.default.removeObserver(observer) } }

    func connect() async {
        _ = try? await store.requestFullAccessToEvents()
        store.reset()
        refresh()
    }

    func refresh() {
        access = EKEventStore.authorizationStatus(for: .event)
        guard access == .fullAccess else { items = []; return }
        let now = Date()
        let calendar = Calendar.current
        let end = calendar.date(byAdding: .day, value: 2, to: calendar.startOfDay(for: now)) ?? now.addingTimeInterval(86_400)
        let events = store.events(matching: store.predicateForEvents(withStart: now, end: end, calendars: nil))
        var found: [Item] = []
        for event in events.sorted(by: { $0.startDate < $1.startDate }) {
            guard !event.isAllDay, event.status != .canceled, event.endDate > now,
                  event.attendees?.contains(where: { $0.isCurrentUser && $0.participantStatus == .declined }) != true else { continue }
            let title = event.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let item = Item(id: (event.eventIdentifier ?? title) + "\(event.startDate.timeIntervalSince1970)",
                            title: title.isEmpty ? "Untitled meeting" : title, start: event.startDate, end: event.endDate,
                            link: MeetingLink.find(in: [event.url?.absoluteString, event.location, event.notes].compactMap { $0 }))
            // The same meeting is often in two calendars.
            if !found.contains(where: { $0.title == item.title && $0.start == item.start }) { found.append(item) }
        }
        items = Array(found.prefix(5))
    }

    /// Meetings recorded from the calendar keep the calendar's name.
    private static let namedKey = "meetings.namedFromCalendar"
    static func keepName(_ id: UUID) {
        let named = UserDefaults.standard.stringArray(forKey: namedKey) ?? []
        UserDefaults.standard.set(Array((named + [id.uuidString]).suffix(500)), forKey: namedKey)
    }
    static func keepsName(_ id: UUID) -> Bool { UserDefaults.standard.stringArray(forKey: namedKey)?.contains(id.uuidString) == true }
}
