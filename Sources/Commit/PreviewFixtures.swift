import Foundation

/// Opt-in UI test data. `--preview` uses a separate temporary SwiftData store.
/// A normal launch always starts with the user's own, empty schedule.
@MainActor enum PreviewFixtures {
    static func populate(_ store: PlannerStore) {
        guard store.events.isEmpty && store.commitments.isEmpty else { return }
        let week = CalendarMath.week(.now)
        let samples: [(Int, Int, Int, String, String, String)] = [
            (0, 540, 120, "Design exploration", "Work", "First ideas & sketches"),
            (0, 735, 45, "Lunch break", "Meal", ""),
            (0, 840, 90, "Reading & research", "School Project", "Collect useful references"),
            (1, 480, 45, "Morning walk", "Exercise", "Outside, away from a screen"),
            (1, 570, 90, "Independent study", "Class", "Seminar room"),
            (1, 720, 60, "Lunch & reset", "Meal", ""),
            (1, 810, 120, "Prototype interactions", "Work", "One thoughtful detail at a time"),
            (2, 540, 120, "Write the first draft", "Work", "A quiet morning"),
            (2, 720, 45, "Lunch break", "Meal", ""),
            (2, 810, 90, "Studio workshop", "Class", "Room 204"),
            (3, 510, 90, "Research synthesis", "School Project", "Find the common threads"),
            (3, 660, 60, "Team critique", "Personal", ""),
            (3, 840, 120, "Build & refine", "Work", ""),
            (4, 540, 150, "Focused making", "Work", ""),
            (4, 750, 45, "Lunch with a friend", "Meal", ""),
            (4, 870, 60, "Weekly reflection", "Personal", "Notice what worked"),
            (5, 600, 120, "Room to wander", "Free Time", "No agenda"),
            (6, 540, 60, "Slow Sunday", "Free Time", "")
        ]
        for item in samples {
            let start = CalendarMath.date(on: CalendarMath.day(item.0, from: week), minute: item.1)
            var draft = EventDraft(start: start, categoryID: store.categories.first { $0.name == item.4 }?.id)
            draft.title = item.3; draft.subtitle = item.5
            draft.tracksTime = ["Design exploration", "Reading & research", "Prototype interactions", "Write the first draft", "Research synthesis", "Build & refine", "Focused making"].contains(item.3)
            draft.end = start.addingTimeInterval(Double(item.2) * 60)
            _ = store.saveEvent(draft)
        }
        if let event = store.events.first(where: { $0.title == "Design exploration" }), let id = event.commitmentID {
            let session = WorkSession(commitmentID: id, eventID: event.id, now: event.start)
            session.stop(at: event.start.addingTimeInterval(4800)); store.context.insert(session)
        }
        if let event = store.events.first(where: { $0.title == "Reading & research" }), let id = event.commitmentID {
            let session = WorkSession(commitmentID: id, eventID: event.id, now: event.start)
            session.stop(at: event.start.addingTimeInterval(3600)); store.context.insert(session)
        }
        store.save()
    }
}
