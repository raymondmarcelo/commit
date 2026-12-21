import AppKit
import Foundation
import SwiftData
import SwiftUI
import UserNotifications

struct EventDraft: Identifiable {
    var id = UUID()
    var eventID: UUID?
    var title = ""
    var subtitle = ""
    var categoryID: UUID?
    var subgoalID: UUID?
    var tracksTime = false
    var colorOverride: String?
    var start: Date
    var end: Date
    var location = ""
    var notes = ""
    var repeatFrequency = "Never"
    var repeatUntil: Date
    init(start: Date, categoryID: UUID?, event: ScheduleEvent? = nil) {
        self.start = start; end = start.addingTimeInterval(3600); self.categoryID = categoryID
        repeatUntil = CalendarMath.day(84, from: start)
        if let event {
            eventID = event.id; title = event.title; subtitle = event.subtitle; self.categoryID = event.categoryID
            tracksTime = event.tracksTime ?? (event.commitmentID != nil)
            colorOverride = event.colorOverride; self.start = event.start; end = event.end
            location = event.location; notes = event.notes
            subgoalID = event.subgoalID
        }
    }
}

struct TimerCandidate: Identifiable {
    var commitment: WorkCommitment
    var event: ScheduleEvent?
    var rank: Int
    var distance: Double
    var detail: String
    var id: UUID { event?.id ?? commitment.id }
}

/// Something tracked before, offered again by the timer bar.
struct TimerEntry: Identifiable {
    var title: String
    var categoryID: UUID?
    var subgoalID: UUID?
    var lastTracked: Date
    var id: String { "\(title.lowercased())|\(categoryID?.uuidString ?? "")|\(subgoalID?.uuidString ?? "")" }
}

enum BlankTimerStart { case started, chooseBlock, failed }

@MainActor @Observable final class PlannerStore {
    let context: ModelContext
    let undoManager = UndoManager()
    private var undoDepth = 0
    private var pendingUndo: PlannerSnapshot?
    private var pendingUndoName = ""
    private var restoringUndo = false
    var projects: [Project] = []
    var categories: [Category] = []
    var todos: [TodoItem] = []
    var events: [ScheduleEvent] = []
    var commitments: [WorkCommitment] = []
    var sessions: [WorkSession] = []
    var rules: [RecurrenceRule] = []
    var templates: [WeekTemplate] = []
    var templateBlocks: [TemplateBlock] = []
    var goals: [Goal] = []
    var errorMessage: String?
    var revision = 0
    var draggingDebtID: UUID?
    var draggingTodoID: UUID?
    var requestedEventID: UUID?
    var currentProjectID: UUID?
    private var projectWeeks: [UUID: Date] = [:]
    private var lastBoundarySessionID: UUID?
    private var lastBoundarySave: Date?

    var settings: PlannerSettings? { try? context.fetch(FetchDescriptor<PlannerSettings>()).first }
    var resetsDebtDaily: Bool { settings?.resetsDebtDaily ?? false }
    var activeProjectID: UUID? { currentProjectID ?? projects.first?.id }
    var currentProject: Project? { projects.first { $0.id == activeProjectID } }
    var currentEvents: [ScheduleEvent] { events.filter { $0.projectID == activeProjectID } }
    var currentCommitments: [WorkCommitment] { commitments.filter { $0.projectID == activeProjectID } }
    var currentRules: [RecurrenceRule] { rules.filter { $0.projectID == activeProjectID } }
    var week: Date {
        get { activeProjectID.flatMap { projectWeeks[$0] } ?? CalendarMath.week(.now) }
        set { if let id = activeProjectID { projectWeeks[id] = newValue } }
    }
    var showsTodosDaily: Bool { settings?.showsTodosDaily ?? true }
    func setShowsTodosDaily(_ enabled: Bool) {
        guard let settings else { return }
        settings.showsTodosDaily = enabled
        save()
    }
    // Use the same clock as the calendar and daily debt reset, including preview time.
    func visibleTodosToday(at actualNow: Date = .now) -> [TodoItem] {
        visibleTodos(on: scheduleTime(at: actualNow), dailyOnly: showsTodosDaily)
    }
    @discardableResult func addTodoToday(title: String, at actualNow: Date = .now) -> Bool {
        addTodo(title: title, on: scheduleTime(at: actualNow))
    }
    func visibleTodos(on day: Date, dailyOnly: Bool) -> [TodoItem] {
        todos.filter { $0.projectID == activeProjectID && (!dailyOnly || CalendarMath.calendar.isDate($0.day, inSameDayAs: day)) }
            .sorted {
                if $0.isCompleted != $1.isCompleted { return !$0.isCompleted }
                if $0.day != $1.day { return $0.day < $1.day }
                return $0.createdAt < $1.createdAt
            }
    }
    @discardableResult func addTodo(title: String, on day: Date) -> Bool {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return false }
        context.insert(TodoItem(title: title, day: CalendarMath.calendar.startOfDay(for: day), projectID: activeProjectID))
        return save()
    }
    func toggleTodo(_ item: TodoItem) {
        item.isCompleted.toggle()
        if item.isCompleted { PlannerStore.playCompletionSound() }
        save()
    }
    private static let completionSound: NSSound? = {
        guard let url = Bundle.main.url(forResource: "ding-low-complete", withExtension: "mp3") else { return nil }
        return NSSound(contentsOf: url, byReference: true)
    }()
    private static func playCompletionSound() {
        if let sound = completionSound { sound.stop(); sound.play() } else { NSSound(named: "Glass")?.play() }
    }
    func deleteTodo(_ item: TodoItem) { context.delete(item); save() }
    @discardableResult func renameTodo(_ item: TodoItem, to title: String) -> Bool {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return false }
        if title == item.title { return true }
        item.title = title
        return save()
    }
    func todos(for event: ScheduleEvent) -> [TodoItem] {
        todos.filter { $0.eventID == event.id }
            .sorted { $0.isCompleted != $1.isCompleted ? !$0.isCompleted : $0.createdAt < $1.createdAt }
    }
    func event(for item: TodoItem) -> ScheduleEvent? {
        guard let id = item.eventID else { return nil }
        return events.first { $0.id == id }
    }
    /// Attaches a to-do to a calendar block, moving it onto that block's day; nil detaches it.
    func assignTodo(_ item: TodoItem, to event: ScheduleEvent?) {
        item.eventID = event?.id
        if let event { item.day = CalendarMath.calendar.startOfDay(for: event.start) }
        draggingTodoID = nil
        save()
    }
    func selectProject(_ project: Project) { currentProjectID = project.id }

    func scheduleTime(at actualNow: Date = .now) -> Date {
        guard UserDefaults.standard.bool(forKey: "developerMode") else { return actualNow }
        // The preview clock only accelerates while a tracked session is actually running,
        // pacing with its own timeScale; otherwise it's real time plus the manual jump offset.
        // Anchored to wherever the preview clock actually was the instant tracking began
        // (captured in `start(_:)`), not the block's start or the session's real start time.
        if let session = activeSession {
            let scale = session.timeScale ?? 1
            let elapsed = session.accumulatedSeconds + (session.segmentStartedAt.map { max(0, actualNow.timeIntervalSince($0)) * scale } ?? 0)
            let anchorRaw = UserDefaults.standard.double(forKey: "developerSessionVirtualAnchor")
            let anchor = anchorRaw > 0 ? Date(timeIntervalSince1970: anchorRaw) : session.startedAt
            return anchor.addingTimeInterval(elapsed)
        }
        return actualNow.addingTimeInterval(UserDefaults.standard.double(forKey: "developerClockOffset"))
    }
    // Freezes the manual jump offset so the idle preview clock resumes at 1x from exactly
    // where the accelerated session clock left off, instead of snapping back to real time.
    // Also settles a Quick Start block's live-growing end at wherever it's stopped.
    private func freezeClock(at physicalNow: Date) {
        let virtualNow = scheduleTime(at: physicalNow)
        if activeSession?.segmentStartedAt != nil, let event = event(activeSession?.eventID), event.isAdHoc == true {
            // Trim exactly to the stop point — it may have grown a few minutes ahead as a
            // rolling buffer while running, and that speculative tail must not linger as a
            // phantom reservation against the debt once stopped.
            event.end = max(event.start, virtualNow)
        }
        guard UserDefaults.standard.bool(forKey: "developerMode") else { return }
        UserDefaults.standard.set(virtualNow.timeIntervalSince(physicalNow), forKey: "developerClockOffset")
    }

    init(context: ModelContext) {
        self.context = context
        reload()
        if (try? context.fetch(FetchDescriptor<PlannerSettings>()).isEmpty) == true {
            context.insert(PlannerSettings())
            if categories.isEmpty {
            let defaults: [(String, String, Bool)] = [
                ("Work", "548FD0", true), ("Class", "9D9685", false),
                ("School Project", "9275C6", true), ("Meal", "D3A653", false),
                ("Exercise", "D7809A", false), ("Personal", "67A4A8", false),
                ("Free Time", "8BAE70", false), ("Other", "8F9BA8", false)
            ]
            for (index, value) in defaults.enumerated() {
                context.insert(Category(name: value.0, colorHex: value.1, tracksWork: value.2, order: index))
            }
            }
            save()
        }
        if projects.isEmpty {
            context.insert(Project(name: "Personal", colorHex: "548FD0", order: 0))
            save()
        }
        if let defaultID = projects.first?.id {
            var migrated = false
            for c in commitments where c.projectID == nil { c.projectID = defaultID; migrated = true }
            for e in events where e.projectID == nil { e.projectID = defaultID; migrated = true }
            for r in rules where r.projectID == nil { r.projectID = defaultID; migrated = true }
            if migrated { save() }
        }
        if currentProjectID == nil { currentProjectID = projects.first?.id }
        materialize(through: CalendarMath.day(90, from: .now))
        // Defensive recovery if an older store ever contained multiple active sessions.
        let active = sessions.filter { $0.endedAt == nil }.sorted { $0.startedAt < $1.startedAt }
        if active.count > 1 {
            for index in 0..<(active.count - 1) { active[index].stop(at: active[index + 1].startedAt) }
            save()
        }
        enforceScheduleBoundaries()
        applyDailyDebtReset()
        undoManager.groupsByEvent = false
        undoManager.levelsOfUndo = 50
    }
    private func beginUndoableChange(_ name: String) {
        if undoDepth == 0 {
            pendingUndo = activeSession == nil ? try? PlannerSnapshot(context: context) : nil
            if activeSession != nil { undoManager.removeAllActions() }
            pendingUndoName = name
        }
        undoDepth += 1
    }
    private func endUndoableChange() {
        undoDepth -= 1
        guard undoDepth == 0 else { return }
        defer { pendingUndo = nil }
        if let before = pendingUndo, let after = try? PlannerSnapshot(context: context), before != after {
            undoManager.beginUndoGrouping()
            registerUndo(before, name: pendingUndoName)
            undoManager.endUndoGrouping()
            revision += 1
        }
    }
    private func registerUndo(_ snapshot: PlannerSnapshot, name: String) {
        undoManager.registerUndo(withTarget: self) { store in
            MainActor.assumeIsolated { store.restoreUndo(snapshot, name: name) }
        }
        undoManager.setActionName(name)
    }
    private func restoreUndo(_ snapshot: PlannerSnapshot, name: String) {
        restoringUndo = true
        defer { restoringUndo = false }
        do {
            let inverse = try PlannerSnapshot(context: context)
            try snapshot.restore(in: context)
            if save() { registerUndo(inverse, name: name) }
        } catch {
            context.rollback()
            reload()
            errorMessage = "Could not undo this change: \(error.localizedDescription)"
        }
    }
    func undoLastChange() {
        guard undoManager.canUndo, activeSession == nil else { return }
        undoManager.undo()
        revision += 1
    }
    func redoLastChange() {
        guard undoManager.canRedo, activeSession == nil else { return }
        undoManager.redo()
        revision += 1
    }
    func reload() {
        do {
            projects = try context.fetch(FetchDescriptor<Project>(sortBy: [SortDescriptor(\.order)]))
            categories = try context.fetch(FetchDescriptor<Category>(sortBy: [SortDescriptor(\.order)]))
            events = try context.fetch(FetchDescriptor<ScheduleEvent>(sortBy: [SortDescriptor(\.start)]))
            commitments = try context.fetch(FetchDescriptor<WorkCommitment>())
            sessions = try context.fetch(FetchDescriptor<WorkSession>(sortBy: [SortDescriptor(\.startedAt)]))
            rules = try context.fetch(FetchDescriptor<RecurrenceRule>())
            templates = try context.fetch(FetchDescriptor<WeekTemplate>(sortBy: [SortDescriptor(\.order)]))
            todos = try context.fetch(FetchDescriptor<TodoItem>(sortBy: [SortDescriptor(\.createdAt)]))
            templateBlocks = try context.fetch(FetchDescriptor<TemplateBlock>())
            goals = try context.fetch(FetchDescriptor<Goal>(sortBy: [SortDescriptor(\.createdAt)]))
            revision += 1
        } catch { errorMessage = "Could not read your planner: \(error.localizedDescription)" }
    }
    @discardableResult func save() -> Bool {
        do {
            let changedOutsideUndo = context.hasChanges && undoDepth == 0 && !restoringUndo
            try context.save()
            // A timer or another editor changed the underlying records; never rewind that work.
            if changedOutsideUndo { undoManager.removeAllActions() }
            reload()
            return true
        }
        catch { context.rollback(); reload(); errorMessage = "Your change could not be saved: \(error.localizedDescription)"; return false }
    }
    func category(_ id: UUID?) -> Category? { categories.first { $0.id == id } }
    func commitment(_ id: UUID?) -> WorkCommitment? { commitments.first { $0.id == id } }
    func event(_ id: UUID?) -> ScheduleEvent? { events.first { $0.id == id } }
    func tracksTime(_ event: ScheduleEvent) -> Bool { event.tracksTime ?? (event.commitmentID != nil) }
    func color(_ event: ScheduleEvent) -> Color { Color(hex: category(event.categoryID)?.colorHex ?? event.colorOverride ?? "8F9BA8") }
    func commitmentColor(_ c: WorkCommitment) -> String {
        category(c.categoryID)?.colorHex ?? events.first { $0.commitmentID == c.id && !$0.isRescheduled }?.colorOverride ?? c.colorHex
    }
    var activeSession: WorkSession? { sessions.first { $0.endedAt == nil } }
    func isInsideScheduledBlock(_ event: ScheduleEvent, at now: Date = .now) -> Bool {
        event.start <= now && now < event.end
    }
    func isSessionWithinScheduledBlock(_ session: WorkSession, at now: Date = .now) -> Bool {
        guard let event = event(session.eventID) else { return false }
        return isInsideScheduledBlock(event, at: now)
    }
    func sessionDuration(_ session: WorkSession, at now: Date = .now) -> Double {
        // Session timestamps are physical time; placement ends may use preview time.
        // Running past a placement end must continue crediting the same commitment.
        session.duration(at: now)
    }
    func completedSeconds(for event: ScheduleEvent, at now: Date = .now) -> Double {
        min(event.duration, sessions.filter { $0.eventID == event.id }.reduce(0) { $0 + sessionDuration($1, at: now) })
    }
    func remainingSeconds(for event: ScheduleEvent, at now: Date = .now) -> Double {
        // A block stretched after its work was recorded (e.g. a finished Quick Start dragged
        // longer) never owes more than its commitment's budget, so it doesn't turn "missed".
        let budget = min(event.duration, commitment(event.commitmentID)?.plannedSeconds ?? event.duration)
        return max(0, budget - completedSeconds(for: event, at: now))
    }
    @discardableResult func setRecordedWork(for event: ScheduleEvent, seconds: Double) -> Bool {
        guard seconds.isFinite, seconds >= 0, tracksTime(event),
              let c = commitment(event.commitmentID) else { return false }
        // A block can't hold more recorded work than its own length.
        let seconds = min(seconds, event.duration)
        guard activeSession?.commitmentID != c.id else {
            errorMessage = "Stop this work’s timer before correcting its recorded time."
            return false
        }
        beginUndoableChange("Correct Recorded Work")
        defer { endUndoableChange() }
        let previous = sessions.filter { $0.eventID == event.id }
        // An explicit correction reopens this placement's own skipped time, but never time
        // skipped elsewhere (e.g. Time Debt dismissed after the block was pushed later).
        c.skippedSeconds = max(0, c.skippedSeconds - skippedTime(for: event))
        for session in previous { context.delete(session) }
        if seconds > 0 {
            let session = WorkSession(commitmentID: c.id, eventID: event.id, now: event.start)
            session.subgoalID = event.subgoalID
            session.isManual = true
            session.stop(at: event.start.addingTimeInterval(seconds))
            context.insert(session)
        }
        guard save() else { return false }
        // Corrections can both complete and reopen the linked goal and subgoal.
        for goal in goals where goal.id == c.goalID || goal.id == event.subgoalID {
            goal.completedAt = goalProgress(goal) >= goal.targetSeconds - 0.5 ? (goal.completedAt ?? .now) : nil
        }
        return save()
    }
    func isMissed(_ event: ScheduleEvent, at scheduleNow: Date, accountingAt actualNow: Date) -> Bool {
        tracksTime(event) && event.end <= scheduleNow && activeSession?.eventID != event.id &&
        remainingSeconds(for: event, at: actualNow) > 0.5
    }
    // Both analytics scopes use placements; original commitment budgets belong to
    // debt accounting and can differ after resizing, rescheduling, or Quick Start.
    func analyticsEvents(in week: Date? = nil) -> [ScheduleEvent] {
        let source = week.map { eventsInWeek($0) } ?? currentEvents
        return source.filter { tracksTime($0) }
    }
    // Category the week header and daily Worked/Remaining are limited to; nil combines every tracked category.
    var totalsCategoryID: UUID?
    // Falls back to all categories if the chosen one was deleted or stopped tracking time.
    var effectiveTotalsCategoryID: UUID? {
        categories.contains { $0.id == totalsCategoryID && $0.tracksWork } ? totalsCategoryID : nil
    }
    func countsInTotals(_ event: ScheduleEvent) -> Bool {
        effectiveTotalsCategoryID.map { event.categoryID == $0 } ?? true
    }
    func analyticsTotals(in week: Date? = nil, at now: Date = .now) -> (planned: Double, completed: Double) {
        let source = analyticsEvents(in: week).filter(countsInTotals)
        return (source.reduce(0) { $0 + $1.duration },
                source.reduce(0) { $0 + completedSeconds(for: $1, at: now) })
    }
    func trackedSeconds(for project: Project, at now: Date = .now) -> Double {
        let commitmentIDs = Set(commitments.filter { $0.projectID == project.id }.map(\.id))
        return sessions.filter { commitmentIDs.contains($0.commitmentID) }.reduce(0) { $0 + sessionDuration($1, at: now) }
    }
    // MARK: Goals
    var currentGoals: [Goal] { goals.filter { $0.projectID == activeProjectID && $0.parentGoalID == nil } }
    var activeGoals: [Goal] { currentGoals.filter { $0.completedAt == nil } }
    var completedGoals: [Goal] { currentGoals.filter { $0.completedAt != nil }.sorted { $0.completedAt! > $1.completedAt! } }
    func goal(_ id: UUID?) -> Goal? { goals.first { $0.id == id } }
    // The goal's own name, falling back to its category's name for goals that were never named.
    func goalName(_ goal: Goal) -> String {
        if let name = goal.name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty { return name }
        return category(goal.categoryID)?.name ?? "Goal"
    }
    func activeGoal(projectID: UUID?, categoryID: UUID?) -> Goal? {
        goals.first { $0.projectID == projectID && $0.categoryID == categoryID && $0.completedAt == nil && $0.parentGoalID == nil }
    }
    func subgoals(of parent: Goal) -> [Goal] { goals.filter { $0.parentGoalID == parent.id } }
    func availableSubgoals(categoryID: UUID?) -> [Goal] {
        guard let parent = activeGoal(projectID: activeProjectID, categoryID: categoryID) else { return [] }
        return subgoals(of: parent).filter { $0.completedAt == nil }
    }
    private func matchingSubgoal(_ id: UUID?, projectID: UUID?, categoryID: UUID?) -> Goal? {
        guard let child = goal(id), let parent = goal(child.parentGoalID),
              child.projectID == projectID, child.categoryID == categoryID,
              child.completedAt == nil, parent.completedAt == nil else { return nil }
        return child
    }
    // Actual timer work, including overtime, from any placement of the goal's commitments.
    func goalProgress(_ goal: Goal, at now: Date = .now) -> Double {
        if goal.parentGoalID != nil {
            return sessions.filter { $0.subgoalID == goal.id }.reduce(0) { $0 + sessionDuration($1, at: now) }
        }
        let ids = Set(commitments.filter { $0.goalID == goal.id }.map(\.id))
        return sessions.filter { ids.contains($0.commitmentID) && $0.startedAt >= goal.createdAt }
            .reduce(0) { $0 + sessionDuration($1, at: now) }
    }
    func goalPlan(_ goal: Goal, at now: Date = .now) -> GoalPlan {
        GoalPlan(target: goal.targetSeconds, completed: goalProgress(goal, at: now), createdAt: goal.createdAt,
                 deadline: goal.deadline, workdays: Set(goal.workdays), plannedDaily: goal.plannedDailySeconds,
                 completedAt: goal.completedAt, now: now)
    }
    // Unworked time still sitting on the calendar for this goal, from now on.
    func goalScheduled(_ goal: Goal, at now: Date = .now) -> Double {
        let ids = Set(commitments.filter { goal.parentGoalID == nil ? $0.goalID == goal.id : $0.subgoalID == goal.id }.map(\.id))
        return events.filter { $0.commitmentID.map(ids.contains) == true && $0.end > now }.reduce(0) { total, event in
            total + min(event.end.timeIntervalSince(max(event.start, now)), remainingSeconds(for: event, at: now))
        }
    }
    func goalDebt(_ goal: Goal, at now: Date = .now) -> Double {
        debts(at: scheduleTime(at: now)).filter { goal.parentGoalID == nil ? $0.goalID == goal.id : $0.subgoalID == goal.id }.reduce(0) { $0 + availableDebt($1, at: now) }
    }
    @discardableResult func saveGoal(_ existing: Goal?, categoryID: UUID, targetSeconds: Double, deadline: Date,
                                     workdays: [Int], plannedDailySeconds: Double?, name: String = "", parentGoalID: UUID? = nil) -> Goal? {
        guard let projectID = activeProjectID else { return nil }
        guard targetSeconds > 0, !workdays.isEmpty else { errorMessage = "A goal needs a target and at least one workday."; return nil }
        if let parentGoalID {
            guard let parent = goal(parentGoalID), parent.parentGoalID == nil,
                  parent.projectID == projectID, parent.categoryID == categoryID,
                  parent.completedAt == nil, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                errorMessage = "Choose an active category goal and give the subgoal a name."; return nil
            }
        }
        let endOfDeadline = CalendarMath.day(1, from: CalendarMath.calendar.startOfDay(for: deadline)).addingTimeInterval(-1)
        let target: Goal
        if let existing {
            target = existing
        } else {
            guard parentGoalID != nil || activeGoal(projectID: projectID, categoryID: categoryID) == nil else {
                errorMessage = "This category already has an active goal in this project."; return nil
            }
            target = Goal(projectID: projectID, categoryID: categoryID, targetSeconds: targetSeconds, deadline: endOfDeadline, workdays: workdays)
            target.parentGoalID = parentGoalID
            context.insert(target)
            // Existing blocks and debt of this category join the new goal if they haven't been worked yet.
            for c in commitments where parentGoalID == nil && c.projectID == projectID && c.categoryID == categoryID
                && (c.goalID == nil || goal(c.goalID)?.completedAt != nil)
                && !sessions.contains(where: { $0.commitmentID == c.id }) && balance(c).remaining > 0.5 {
                c.goalID = target.id
            }
        }
        target.targetSeconds = targetSeconds; target.deadline = endOfDeadline
        target.workdays = workdays.sorted(); target.plannedDailySeconds = plannedDailySeconds
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        target.name = trimmedName.isEmpty ? nil : trimmedName
        guard save() else { return nil }
        refreshGoalCompletion()
        return target
    }
    func deleteGoal(_ goal: Goal) { deleteGoalRecord(goal); save() }
    private func deleteGoalRecord(_ goal: Goal) {
        for child in subgoals(of: goal) { deleteGoalRecord(child) }
        for c in commitments where c.subgoalID == goal.id { c.subgoalID = nil }
        for event in events where event.subgoalID == goal.id { event.subgoalID = nil }
        for session in sessions where session.subgoalID == goal.id { session.subgoalID = nil }
        for rule in rules where rule.subgoalID == goal.id { rule.subgoalID = nil }
        for block in templateBlocks where block.subgoalID == goal.id { block.subgoalID = nil }
        for c in commitments where c.goalID == goal.id { c.goalID = nil }
        context.delete(goal)
    }
    func refreshGoalCompletion(at now: Date = .now) {
        var changed = false
        for goal in goals where goal.completedAt == nil && goalProgress(goal, at: now) >= goal.targetSeconds - 0.5 {
            goal.completedAt = now; changed = true
        }
        if changed { save() }
    }
    func balance(_ commitment: WorkCommitment, at now: Date = .now) -> WorkBalance {
        WorkBalance(planned: commitment.plannedSeconds,
                    actual: sessions.filter { $0.commitmentID == commitment.id }.reduce(0) { $0 + sessionDuration($1, at: now) },
                    skipped: commitment.skippedSeconds)
    }
    func isDebt(_ commitment: WorkCommitment, at now: Date = .now) -> Bool {
        let developerPreview = UserDefaults.standard.bool(forKey: "developerMode")
        let releaseCameFromPreview = developerPreview && commitment.originalEnd > Date.now
        let isReleased = commitment.releasedToDebt && !releaseCameFromPreview
        return (isReleased || commitment.originalEnd <= now) && balance(commitment, at: now).remaining > 0.5
    }
    private func unresolvedDebts(at now: Date) -> [WorkCommitment] {
        // Exclude a live debt payment's own reservation so a debt being paid down right now
        // doesn't get "reserved" out of its own list as its live block grows.
        currentCommitments.filter { isDebt($0, at: now) && availableDebt($0, at: now, excluding: activeDebtPaymentEventID) > 0.5 }
    }
    private func resetsOnOrBeforeToday(_ commitment: WorkCommitment, at now: Date) -> Bool {
        let today = CalendarMath.calendar.startOfDay(for: now)
        // A template added today may contain earlier days. Give that new debt
        // until the next reset instead of discarding it as soon as it is imported.
        return resetsDebtDaily && activeSession?.commitmentID != commitment.id
            && commitment.originalEnd < today && commitment.createdAt < today
    }
    func debts(at now: Date = .now) -> [WorkCommitment] {
        unresolvedDebts(at: now)
            .filter { !resetsOnOrBeforeToday($0, at: now) }
            .sorted { $0.originalEnd < $1.originalEnd }
    }
    func setResetsDebtDaily(_ enabled: Bool) {
        if let settings {
            settings.resetsDebtDaily = enabled
        } else {
            let value = PlannerSettings()
            value.resetsDebtDaily = enabled
            context.insert(value)
        }
        guard save() else { return }
        if enabled { applyDailyDebtReset() }
    }
    func applyDailyDebtReset(at now: Date = .now) {
        guard resetsDebtDaily else { return }
        var changed = false
        for commitment in unresolvedDebts(at: now) where resetsOnOrBeforeToday(commitment, at: now) {
            let amount = availableDebt(commitment, at: now)
            guard amount > 0.5 else { continue }
            commitment.skippedSeconds += amount
            changed = true
        }
        if changed { save() }
    }
    func reserved(_ commitment: WorkCommitment, at now: Date = .now, excluding: UUID? = nil) -> Double {
        events.filter { $0.commitmentID == commitment.id && $0.isRescheduled && $0.end > now && $0.id != excluding }
            .reduce(0) { total, event in
                let worked = completedSeconds(for: event, at: now)
                return total + max(0, event.duration - worked)
            }
    }
    /// The live block of a timer that is paying down Time Debt directly (started from Time Debt).
    /// Working an ordinary calendar block of the same commitment is not paying its debt.
    var activeDebtPaymentEventID: UUID? {
        guard let event = event(activeSession?.eventID), event.isAdHoc == true, event.isRescheduled else { return nil }
        return event.id
    }
    /// What the running timer counts down: a calendar block's own time, or the Time Debt it's paying.
    func timerRemaining(for session: WorkSession, at physicalNow: Date = .now) -> Double {
        guard let c = commitment(session.commitmentID) else { return 0 }
        let total = balance(c, at: physicalNow).remaining
        guard let event = event(session.eventID) else { return total }
        if event.isAdHoc == true { return event.isRescheduled ? debtCountdown(c, at: physicalNow) : total }
        let blockLeft = min(total, max(0, event.duration - completedSeconds(for: event, at: physicalNow)))
        // Working past the block's end pays down the rest of its Time Debt.
        return blockLeft > 0.5 ? blockLeft : total
    }
    func availableDebt(_ commitment: WorkCommitment, at now: Date = .now, excluding: UUID? = nil) -> Double {
        max(0, balance(commitment, at: now).remaining - reserved(commitment, at: now, excluding: excluding))
    }
    // Session durations consume physical time and apply their own speed multiplier.
    // Only calendar placement comparisons should use the preview clock.
    func debtCountdown(_ commitment: WorkCommitment, at physicalNow: Date) -> Double {
        let calendarNow = scheduleTime(at: physicalNow)
        let reservedElsewhere = events.filter {
            $0.commitmentID == commitment.id && $0.isRescheduled &&
            $0.end > calendarNow && $0.id != activeDebtPaymentEventID
        }.reduce(0.0) { total, event in
            total + max(0, event.duration - completedSeconds(for: event, at: physicalNow))
        }
        return max(0, balance(commitment, at: physicalNow).remaining - reservedElsewhere)
    }
    func overlaps(start: Date, end: Date, excluding id: UUID? = nil) -> Bool {
        currentEvents.contains { $0.id != id && $0.start < end && $0.end > start }
    }
    func saveEvent(_ draft: EventDraft) -> Bool {
        beginUndoableChange(draft.eventID == nil ? "Add Block" : "Edit Block")
        defer { endUndoableChange() }
        guard !draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, draft.end > draft.start else { return false }
        let event = events.first { $0.id == draft.eventID } ?? ScheduleEvent(title: draft.title, start: draft.start, end: draft.end, categoryID: draft.categoryID)
        let isNew = draft.eventID == nil
        let selectedSubgoal = matchingSubgoal(draft.subgoalID, projectID: isNew ? activeProjectID : event.projectID, categoryID: draft.categoryID)
        if draft.subgoalID != event.subgoalID, let c = commitment(event.commitmentID),
           sessions.contains(where: { $0.commitmentID == c.id }) {
            errorMessage = "This block already has recorded work. Create a new block to work on a different subgoal."; return false
        }
        // Tracking always follows the category. Debt segments and Quick Start blocks exist only to be timed, so they stay tracked.
        let keepsTracking = !isNew && (event.isRescheduled || event.isAdHoc == true)
        let tracksTime = keepsTracking ? self.tracksTime(event) : (category(draft.categoryID)?.tracksWork ?? false)
        if isNew { event.projectID = activeProjectID }
        if event.isRescheduled, (draft.start != event.start || draft.end != event.end), let c = commitment(event.commitmentID) {
            guard draft.end.timeIntervalSince(draft.start) <= availableDebt(c, excluding: event.id) + 0.5,
                  !overlaps(start: draft.start, end: draft.end, excluding: event.id) else {
                errorMessage = "This debt segment must fit the unreserved work and a free calendar slot."; return false
            }
        }
        if isNew { context.insert(event) }
        event.title = draft.title.trimmingCharacters(in: .whitespacesAndNewlines); event.subtitle = draft.subtitle
        event.start = draft.start; event.end = draft.end; event.categoryID = draft.categoryID
        event.colorOverride = draft.colorOverride; event.location = draft.location; event.notes = draft.notes
        event.tracksTime = tracksTime
        if isNew || event.subgoalID != draft.subgoalID { event.subgoalID = selectedSubgoal?.id }
        if let child = goal(event.subgoalID), child.categoryID != draft.categoryID { event.subgoalID = nil }
        if let c = commitment(event.commitmentID) { c.subgoalID = event.subgoalID }
        if let c = commitment(event.commitmentID) {
            if !tracksTime {
                if activeSession?.eventID == event.id { stop() }
                c.skippedSeconds += balance(c).remaining
                for segment in events where segment.commitmentID == c.id && segment.isRescheduled && segment.start > .now {
                    context.delete(segment)
                }
            } else if !event.isRescheduled {
                if c.categoryID != draft.categoryID { c.goalID = activeGoal(projectID: c.projectID, categoryID: draft.categoryID)?.id }
                c.title = event.title; c.notes = draft.notes; c.categoryID = draft.categoryID
                c.colorHex = category(event.categoryID)?.colorHex ?? event.colorOverride ?? c.colorHex
                if c.skippedSeconds == 0 && !sessions.contains(where: { $0.commitmentID == c.id }) && !events.contains(where: { $0.commitmentID == c.id && $0.isRescheduled }) {
                    c.plannedSeconds = event.duration; c.originalEnd = event.end
                    c.sourceStart = event.start; c.sourceEnd = event.end; c.sourceEventID = event.id
                }
            }
        } else if tracksTime {
            attachCommitment(to: event)
        }
        if event.recurrenceID == nil && !event.isRescheduled && draft.repeatFrequency != "Never" {
            let rule = RecurrenceRule(event: event, frequency: draft.repeatFrequency, until: draft.repeatUntil, tracksWork: tracksTime)
            event.recurrenceID = rule.id
            let key = occurrenceKey(event.start); event.occurrenceKey = key; rule.generatedKeys = [key]
            context.insert(rule)
        }
        guard save() else { return false }
        materialize(through: CalendarMath.day(90, from: week))
        return true
    }
    private func attachCommitment(to event: ScheduleEvent) {
        let c = WorkCommitment(title: event.title, plannedSeconds: event.duration, originalEnd: event.end,
                               categoryID: event.categoryID, colorHex: category(event.categoryID)?.colorHex ?? event.colorOverride ?? "548FD0")
        c.sourceStart = event.start; c.sourceEnd = event.end; c.sourceEventID = event.id
        c.notes = event.notes; c.projectID = event.projectID
        c.goalID = activeGoal(projectID: event.projectID, categoryID: event.categoryID)?.id
        if let child = matchingSubgoal(event.subgoalID, projectID: event.projectID, categoryID: event.categoryID) {
            c.goalID = child.parentGoalID; c.subgoalID = child.id
        } else { event.subgoalID = nil }
        context.insert(c); event.commitmentID = c.id
    }
    func delete(_ event: ScheduleEvent) {
        beginUndoableChange("Delete Block")
        defer { endUndoableChange() }
        if activeSession?.eventID == event.id { stop() }
        if let c = commitment(event.commitmentID) {
            if event.isRescheduled {
                // A repayment placement reserves existing debt; it never owns that budget.
                // Removing it releases the reservation, preserving any work already recorded.
                c.releasedToDebt = true
                context.delete(event)
                save()
                return
            }
            let otherPlacements = events.filter { $0.commitmentID == c.id && $0.id != event.id }
            if otherPlacements.isEmpty {
                // The last placement owns the remaining accounting record as well.
                if activeSession?.commitmentID == c.id { stop() }
                for session in sessions where session.commitmentID == c.id { context.delete(session) }
                context.delete(c)
            } else {
                // Split/rescheduled placements share a budget. Preserve other blocks and
                // their recorded work, but erase this block's sessions and budget share.
                let removedSessions = sessions.filter { $0.eventID == event.id }
                let removedIDs = Set(removedSessions.map(\.id))
                let remainingActual = sessions.filter { $0.commitmentID == c.id && !removedIDs.contains($0.id) }
                    .reduce(0) { $0 + $1.duration(at: .now) }
                c.plannedSeconds = max(remainingActual + c.skippedSeconds, c.plannedSeconds - event.duration)
                for session in removedSessions { context.delete(session) }
            }
        } else {
            for session in sessions where session.eventID == event.id { context.delete(session) }
        }
        context.delete(event)
        save()
    }
    // Trims matching work in [start, end); unrelated work keeps its original placement
    // and uses the calendar’s side-by-side overlap lanes.
    private func makeRoom(start: Date, end: Date, title: String, categoryID: UUID?, excluding eventID: UUID? = nil, projectID: UUID? = nil) {
        guard end > start else { return }
        let targetProjectID = projectID ?? activeProjectID
        let matchingTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        for event in events where event.projectID == targetProjectID && event.id != eventID && event.start < end && event.end > start {
            // Different work shares calendar lanes; only the same named category can be displaced.
            guard event.categoryID == categoryID,
                  event.title.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare(matchingTitle) == .orderedSame else { continue }
            let keepsLeft = event.start < start
            let keepsRight = event.end > end
            if let c = commitment(event.commitmentID) { c.releasedToDebt = true }
            if !keepsLeft && !keepsRight {
                context.delete(event)
            } else if keepsLeft && keepsRight {
                let tail = ScheduleEvent(title: event.title, start: end, end: event.end, categoryID: event.categoryID)
                tail.subtitle = event.subtitle; tail.location = event.location; tail.notes = event.notes
                tail.commitmentID = event.commitmentID; tail.tracksTime = event.tracksTime
                tail.subgoalID = event.subgoalID
                tail.isRescheduled = event.commitmentID != nil || event.isRescheduled; tail.colorOverride = event.colorOverride
                tail.projectID = event.projectID
                context.insert(tail)
                event.end = start
                if event.commitmentID != nil { event.isRescheduled = true }
            } else if keepsLeft {
                event.end = start
                if event.commitmentID != nil { event.isRescheduled = true }
            } else {
                event.start = end
                if event.commitmentID != nil { event.isRescheduled = true }
            }
        }
    }
    func deleteEventsAndDebt(_ selected: [ScheduleEvent]) {
        beginUndoableChange("Delete Blocks")
        defer { endUndoableChange() }
        var commitmentIDs = Set<UUID>()
        for event in selected {
            if !event.isRescheduled, let cid = event.commitmentID { commitmentIDs.insert(cid) }
        }
        for cid in commitmentIDs {
            if activeSession?.commitmentID == cid { stop() }
            for session in sessions where session.commitmentID == cid { context.delete(session) }
            for other in events where other.commitmentID == cid { context.delete(other) }
            if let c = commitment(cid) { context.delete(c) }
        }
        for event in selected where event.commitmentID == nil { context.delete(event) }
        for event in selected where event.isRescheduled && event.commitmentID != nil && !commitmentIDs.contains(event.commitmentID!) {
            if activeSession?.eventID == event.id { stop() }
            if let c = commitment(event.commitmentID) { c.releasedToDebt = true }
            context.delete(event)
        }
        save()
    }
    /// Copies a block as a standalone new block, right after the original unless a start is given.
    @discardableResult func duplicate(_ event: ScheduleEvent, at start: Date? = nil) -> Bool {
        var draft = EventDraft(start: event.start, categoryID: event.categoryID, event: event)
        draft.eventID = nil; draft.start = start ?? event.end; draft.end = draft.start.addingTimeInterval(event.duration)
        return saveEvent(draft)
    }
    /// In-app block clipboard: value copies, so pasting still works after the originals change or are deleted.
    private(set) var copiedBlocks: [EventDraft] = []
    func copyBlocks(_ events: [ScheduleEvent]) {
        copiedBlocks = events.sorted { $0.start < $1.start }.map { EventDraft(start: $0.start, categoryID: $0.categoryID, event: $0) }
    }
    /// Pastes the copied blocks with their spacing kept, the earliest one starting at `start`
    /// (or right after the copied group when no slot is given). Returns how many were created.
    @discardableResult func pasteBlocks(at start: Date?) -> Int {
        guard let first = copiedBlocks.map(\.start).min(), let last = copiedBlocks.map(\.end).max() else { return 0 }
        let shift = (start ?? last).timeIntervalSince(first)
        beginUndoableChange(copiedBlocks.count == 1 ? "Paste Block" : "Paste Blocks")
        defer { endUndoableChange() }
        var pasted = 0
        for var draft in copiedBlocks {
            draft.id = UUID(); draft.eventID = nil
            draft.start = draft.start.addingTimeInterval(shift); draft.end = draft.end.addingTimeInterval(shift)
            if saveEvent(draft) { pasted += 1 }
        }
        return pasted
    }
    func move(_ event: ScheduleEvent, start: Date, duration: Double? = nil) {
        var draft = EventDraft(start: start, categoryID: event.categoryID, event: event)
        draft.start = start; draft.end = start.addingTimeInterval(duration ?? event.duration)
        _ = saveEvent(draft)
    }
    func stopRepeating(_ event: ScheduleEvent) {
        guard let id = event.recurrenceID, let rule = rules.first(where: { $0.id == id }) else { return }
        // Future generated instances are explicitly removed, never historical work.
        rule.until = event.start
        for future in events.filter({ $0.recurrenceID == id && $0.start > event.start }) {
            if let c = commitment(future.commitmentID) {
                if sessions.contains(where: { $0.commitmentID == c.id }) { c.releasedToDebt = true }
                else { context.delete(c) }
            }
            context.delete(future)
        }
        save()
    }
    func occurrenceKey(_ date: Date) -> String {
        let c = CalendarMath.calendar.dateComponents([.year, .month, .day], from: date)
        return "\(c.year!)-\(c.month!)-\(c.day!)"
    }
    func materialize(through horizon: Date) {
        var changed = false
        for rule in rules {
            var date = rule.start
            let end = min(rule.until, max(horizon, Date.now))
            var safety = 0
            while date <= end && safety < 10000 {
                let key = occurrenceKey(date)
                let weekday = CalendarMath.calendar.component(.weekday, from: date)
                if !(rule.frequency == "Weekdays" && (weekday == 1 || weekday == 7)) && !rule.generatedKeys.contains(key) {
                    let event = ScheduleEvent(title: rule.title, start: date, end: date.addingTimeInterval(rule.duration), categoryID: rule.categoryID)
                    event.subtitle = rule.subtitle; event.colorOverride = rule.colorOverride; event.location = rule.location; event.notes = rule.notes
                    event.projectID = rule.projectID
                    event.subgoalID = rule.subgoalID
                    event.recurrenceID = rule.id; event.occurrenceKey = key
                    context.insert(event)
                    event.tracksTime = rule.tracksWork
                    if rule.tracksWork { attachCommitment(to: event) }
                    rule.generatedKeys.append(key); changed = true
                }
                date = CalendarMath.day(rule.frequency == "Weekly" ? 7 : 1, from: date); safety += 1
            }
        }
        if changed { save() }
    }
    // Starts tracking something not on the plan right now (e.g. working through a shower block),
    // overlaying a live block on the calendar that grows with elapsed time until stopped.
    @discardableResult func quickStart(title: String, category: Category?, at scheduleNow: Date? = nil, actualNow: Date? = nil, subgoalID: UUID? = nil) -> Bool {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { errorMessage = "Give it a title."; return false }
        // Matching an outstanding debt's name and category pays that debt down instead of
        // starting a brand-new, unrelated commitment.
        let match = debts().first { $0.title.caseInsensitiveCompare(trimmed) == .orderedSame && $0.categoryID == category?.id && $0.subgoalID == subgoalID }
        return startAdHoc(title: trimmed, category: category, payingDown: match, at: scheduleNow, actualNow: actualNow, subgoalID: subgoalID)
    }
    // Starts tracking directly against an existing Time Debt commitment, right now.
    @discardableResult func startDebt(_ commitment: WorkCommitment, at scheduleNow: Date? = nil, actualNow: Date? = nil) -> Bool {
        startAdHoc(title: commitment.title, category: category(commitment.categoryID), payingDown: commitment, at: scheduleNow, actualNow: actualNow)
    }
    private func startAdHoc(title: String, category: Category?, payingDown: WorkCommitment?, at scheduleNow: Date?, actualNow: Date?, subgoalID: UUID? = nil) -> Bool {
        let physicalNow = actualNow ?? scheduleNow ?? .now
        let now = scheduleNow ?? scheduleTime(at: physicalNow)
        if activeSession != nil { stop(at: physicalNow) }
        let event = ScheduleEvent(title: title, start: now, end: now.addingTimeInterval(900), categoryID: category?.id)
        event.tracksTime = true; event.isAdHoc = true; event.projectID = activeProjectID
        event.colorOverride = category?.colorHex
        event.subgoalID = payingDown?.subgoalID ?? subgoalID
        context.insert(event)
        if let payingDown {
            event.commitmentID = payingDown.id
            event.isRescheduled = true
        } else {
            attachCommitment(to: event)
        }
        guard save() else { return false }
        guard let candidate = candidates(at: now, accountingAt: physicalNow).first(where: { $0.event?.id == event.id }) else {
            errorMessage = "Couldn't start that."; return false
        }
        start(candidate, at: now, actualNow: physicalNow)
        return true
    }
    func start(_ candidate: TimerCandidate, at scheduleNow: Date? = nil, actualNow: Date? = nil) {
        let physicalNow = actualNow ?? scheduleNow ?? .now
        let now = scheduleNow ?? scheduleTime(at: physicalNow)
        enforceScheduleBoundaries(at: now, actualNow: physicalNow)
        guard activeSession == nil,
              let event = candidate.event,
              tracksTime(event),
              event.commitmentID == candidate.commitment.id,
              balance(candidate.commitment, at: physicalNow).remaining > 0.5,
              isInsideScheduledBlock(event, at: now) else {
            errorMessage = "This work block is not active right now. Choose a current scheduled block."
            return
        }
        let defaults = UserDefaults.standard
        let scale = defaults.bool(forKey: "developerMode") ? max(1, defaults.double(forKey: "developerTimerSpeed")) : 1
        defaults.set(now.timeIntervalSince1970, forKey: "developerSessionVirtualAnchor")
        let session = WorkSession(commitmentID: candidate.commitment.id, eventID: event.id, now: physicalNow, timeScale: scale)
        session.subgoalID = candidate.commitment.subgoalID
        context.insert(session); save()
    }
    func pauseResume(at scheduleNow: Date? = nil, actualNow: Date? = nil) {
        let physicalNow = actualNow ?? scheduleNow ?? .now
        let now = scheduleNow ?? scheduleTime(at: physicalNow)
        enforceScheduleBoundaries(at: now, actualNow: physicalNow, force: true)
        guard let active = activeSession else { return }
        guard !active.isPaused || isSessionWithinScheduledBlock(active, at: now) else {
            errorMessage = "This scheduled block has ended. Its unfinished work is in Time Debt."
            return
        }
        if active.isPaused { active.resume(at: physicalNow) } else { active.pause(at: physicalNow) }
        save()
    }
    func stop(at now: Date = .now) {
        enforceScheduleBoundaries(actualNow: now, force: true)
        freezeClock(at: now)
        activeSession?.stop(at: now)
        save()
    }
    func enforceScheduleBoundaries(at scheduleNow: Date? = nil, actualNow: Date? = nil, force: Bool = false) {
        let physicalNow = actualNow ?? scheduleNow ?? .now
        let now = scheduleNow ?? scheduleTime(at: physicalNow)
        guard let active = activeSession else { return }
        guard let event = event(active.eventID) else {
            freezeClock(at: physicalNow)
            active.stop(at: physicalNow)
            save()
            return
        }
        // Paused work does not consume the next block. An invalid/future placement
        // also cannot start claiming calendar space before its start.
        if active.isPaused || now < event.start {
            if !isInsideScheduledBlock(event, at: now) {
                freezeClock(at: physicalNow)
                active.stop(at: physicalNow)
                save()
            }
            return
        }
        // Persist at most once per real second while running. Pause/stop always
        // reconcile the exact final instant, and reopening catches up elapsed time.
        if !force, lastBoundarySessionID == active.id, let lastBoundarySave,
           physicalNow >= lastBoundarySave, physicalNow.timeIntervalSince(lastBoundarySave) < 1 { return }
        lastBoundarySessionID = active.id
        lastBoundarySave = physicalNow
        let previousEnd = event.end
        let overwriteStart = event.isAdHoc == true ? event.start : previousEnd
        guard event.isAdHoc == true || now > previousEnd else { return }
        makeRoom(start: overwriteStart, end: now, title: event.title, categoryID: event.categoryID, excluding: event.id, projectID: event.projectID)
        event.end = event.isAdHoc == true ? max(event.start, now) : max(previousEnd, now)
        // Keep the original budget fixed: extra recorded work pays down its debt
        // first, then counts as overtime. Displaced commitments retain their debt.
        save()
    }
    @discardableResult func startTopCandidate(at scheduleNow: Date? = nil, actualNow: Date? = nil) -> Bool {
        let physicalNow = actualNow ?? scheduleNow ?? .now
        let now = scheduleNow ?? scheduleTime(at: physicalNow)
        let available = candidates(at: now, accountingAt: physicalNow)
        guard available.count == 1, let candidate = available.first else {
            errorMessage = available.isEmpty ? "No scheduled work block is active right now." : "Choose which scheduled block to track."
            return false
        }
        start(candidate, at: now, actualNow: physicalNow)
        return true
    }
    // MARK: Timer bar
    /// The category new timer entries start in unless another is picked.
    var defaultTimerCategory: Category? { categories.first(where: \.tracksWork) ?? categories.first }
    /// Distinct entries tracked in this project, most recent first.
    func recentTimerEntries(limit: Int = 8) -> [TimerEntry] {
        var seen = Set<String>()
        var result: [TimerEntry] = []
        for session in sessions.reversed() where result.count < limit {
            guard let c = commitment(session.commitmentID), c.projectID == activeProjectID else { continue }
            let entry = TimerEntry(title: c.title, categoryID: c.categoryID, subgoalID: c.subgoalID, lastTracked: session.startedAt)
            if seen.insert(entry.id).inserted { result.append(entry) }
        }
        return result
    }
    /// The category a typed entry lands in when none was picked: the one it's scheduled in right
    /// now, else the one it was last tracked in, else the default category.
    func timerCategoryID(for title: String, at scheduleNow: Date? = nil, accountingAt actualNow: Date? = nil) -> UUID? {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return defaultTimerCategory?.id }
        if let block = candidates(at: scheduleNow, accountingAt: actualNow).first(where: { $0.commitment.title.caseInsensitiveCompare(name) == .orderedSame }) {
            return block.event?.categoryID
        }
        if let entry = recentTimerEntries(limit: .max).first(where: { $0.title.caseInsensitiveCompare(name) == .orderedSame }) {
            return entry.categoryID
        }
        return defaultTimerCategory?.id
    }
    /// Starts a typed entry from the timer bar, stopping whatever is running. When the same work
    /// is scheduled right now, that block is tracked instead of overlaying a copy of it; a blank
    /// description is named after the category.
    @discardableResult func startTimer(title: String, categoryID: UUID?, subgoalID: UUID? = nil, at scheduleNow: Date? = nil, actualNow: Date? = nil) -> Bool {
        let physicalNow = actualNow ?? scheduleNow ?? .now
        let now = scheduleNow ?? scheduleTime(at: physicalNow)
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let categoryID = categoryID ?? timerCategoryID(for: trimmed, at: now, accountingAt: physicalNow)
        let name = trimmed.isEmpty ? (category(categoryID)?.name ?? "") : trimmed
        guard !name.isEmpty else { errorMessage = "Describe what you're working on or choose a category."; return false }
        if let block = candidates(at: now, accountingAt: physicalNow).first(where: {
            $0.commitment.title.caseInsensitiveCompare(name) == .orderedSame && $0.event?.categoryID == categoryID
                && (subgoalID == nil || $0.commitment.subgoalID == subgoalID)
        }) {
            return switchTo(block, at: now, actualNow: physicalNow)
        }
        return quickStart(title: name, category: category(categoryID), at: now, actualNow: physicalNow, subgoalID: subgoalID)
    }
    /// The timer bar's Start with nothing typed: the block scheduled right now (in the chosen
    /// category, if any), otherwise a new entry in that category or the default one.
    func startBlankTimer(categoryID: UUID?, subgoalID: UUID? = nil, at scheduleNow: Date? = nil, actualNow: Date? = nil) -> BlankTimerStart {
        let physicalNow = actualNow ?? scheduleNow ?? .now
        let now = scheduleNow ?? scheduleTime(at: physicalNow)
        let scheduled = candidates(at: now, accountingAt: physicalNow).filter {
            (categoryID == nil || $0.event?.categoryID == categoryID) && (subgoalID == nil || $0.commitment.subgoalID == subgoalID)
        }
        if scheduled.count > 1 { return .chooseBlock }
        if let block = scheduled.first { return switchTo(block, at: now, actualNow: physicalNow) ? .started : .failed }
        return startTimer(title: "", categoryID: categoryID ?? defaultTimerCategory?.id, subgoalID: subgoalID, at: now, actualNow: physicalNow) ? .started : .failed
    }
    /// Tracks a current block, stopping any other running timer first.
    @discardableResult func switchTo(_ candidate: TimerCandidate, at scheduleNow: Date? = nil, actualNow: Date? = nil) -> Bool {
        let physicalNow = actualNow ?? scheduleNow ?? .now
        if let active = activeSession {
            if active.eventID == candidate.event?.id { return true }
            stop(at: physicalNow)
        }
        let now = scheduleNow ?? scheduleTime(at: physicalNow)
        guard let fresh = candidates(at: now, accountingAt: physicalNow).first(where: { $0.id == candidate.id }) else {
            errorMessage = "That block isn't scheduled right now."; return false
        }
        start(fresh, at: now, actualNow: physicalNow)
        return activeSession?.eventID == fresh.event?.id
    }
    func creditActive(minutes: Double) {
        guard let active = activeSession else { return }
        active.accumulatedSeconds += max(0, minutes) * 60
        save()
    }
    func finishActiveCommitment() {
        enforceScheduleBoundaries(force: true)
        guard let active = activeSession, let commitment = commitment(active.commitmentID) else { return }
        freezeClock(at: .now)
        active.accumulatedSeconds += balance(commitment).remaining
        active.stop(at: .now)
        save()
    }
    func releaseActiveToDebt() {
        enforceScheduleBoundaries(force: true)
        guard let active = activeSession, let commitment = commitment(active.commitmentID) else { return }
        freezeClock(at: .now)
        active.stop(at: .now)
        commitment.releasedToDebt = true
        commitment.originalEnd = .now
        save()
    }
    @discardableResult func createDeveloperDemo(now: Date = .now) -> ScheduleEvent? {
        let category: Category
        if let existing = categories.first(where: { $0.tracksWork }) {
            category = existing
        } else {
            category = Category(name: "Work", colorHex: "548FD0", tracksWork: true, order: (categories.map(\.order).max() ?? -1) + 1)
            context.insert(category)
            guard save() else { return nil }
        }
        let startMinute = max(0, CalendarMath.snap(CalendarMath.minute(now)) - 15)
        let start = CalendarMath.date(on: now, minute: startMinute)
        var draft = EventDraft(start: start, categoryID: category.id)
        draft.title = "Drain test"
        draft.subtitle = "Developer Mode · 2 hours"
        draft.tracksTime = true
        draft.end = start.addingTimeInterval(2 * 60 * 60)
        guard saveEvent(draft) else { return nil }
        let result = events.last { $0.title == draft.title && abs($0.start.timeIntervalSince(start)) < 1 }
        if let result { week = CalendarMath.week(result.start) }
        return result
    }
    func removeDeveloperDemos() {
        let demoIDs = Set(commitments.filter { commitment in
            commitment.title == "Drain test" && sessions.contains {
                $0.commitmentID == commitment.id && ($0.timeScale ?? 1) > 1
            }
        }.map(\.id))
        guard !demoIDs.isEmpty else { return }
        for session in sessions where demoIDs.contains(session.commitmentID) { context.delete(session) }
        for event in events where event.commitmentID.map(demoIDs.contains) == true { context.delete(event) }
        for commitment in commitments where demoIDs.contains(commitment.id) { context.delete(commitment) }
        save()
    }
    func candidates(at scheduleNow: Date? = nil, accountingAt actualNow: Date? = nil) -> [TimerCandidate] {
        let physicalNow = actualNow ?? scheduleNow ?? .now
        let now = scheduleNow ?? scheduleTime(at: physicalNow)
        var current: [TimerCandidate] = []
        for event in currentEvents {
            guard isInsideScheduledBlock(event, at: now), tracksTime(event),
                  let commitment = commitment(event.commitmentID),
                  balance(commitment, at: physicalNow).remaining > 0.5 else { continue }
            current.append(TimerCandidate(commitment: commitment, event: event, rank: 0, distance: 0,
                                          detail: "Scheduled now · \(TimeText.range(event.start, event.end))"))
        }
        return current.sorted { ($0.event?.end ?? .distantFuture, $0.commitment.title) < ($1.event?.end ?? .distantFuture, $1.commitment.title) }
    }
    @discardableResult func scheduleDebt(_ commitment: WorkCommitment, start: Date, seconds: Double) -> Bool {
        beginUndoableChange("Schedule Debt")
        defer { endUndoableChange() }
        let end = start.addingTimeInterval(seconds)
        guard seconds > 0, seconds <= availableDebt(commitment) + 0.5 else { errorMessage = "That duration exceeds the unreserved Time Debt."; return false }
        guard start >= Date.now.addingTimeInterval(-60) else { errorMessage = "Choose a time in the future."; return false }
        // Debt placements only displace work with the same category and name.
        // Different work overlaps without changing its placement or accounting.
        makeRoom(start: start, end: end, title: commitment.title, categoryID: commitment.categoryID, projectID: commitment.projectID)
        let event = ScheduleEvent(title: commitment.title, start: start, end: end, categoryID: commitment.categoryID)
        event.commitmentID = commitment.id; event.tracksTime = true; event.isRescheduled = true; event.notes = commitment.notes; event.colorOverride = commitmentColor(commitment)
        event.subgoalID = commitment.subgoalID
        event.projectID = commitment.projectID
        context.insert(event); draggingDebtID = nil; return save()
    }
    /// Skips all of a commitment's remaining work, including time still placed on the calendar.
    func skip(_ commitment: WorkCommitment) {
        beginUndoableChange("Skip Work")
        defer { endUndoableChange() }
        if activeSession?.commitmentID == commitment.id { stop() }
        commitment.skippedSeconds += balance(commitment).remaining
        // Future reservations are no longer needed after an explicit skip.
        for event in events.filter({ $0.commitmentID == commitment.id && $0.isRescheduled && $0.start > .now }) { context.delete(event) }
        save()
    }
    /// Dismisses only the Time Debt shown in the sidebar: the unscheduled part. Time that is
    /// still on the calendar (e.g. the rest of a block a Quick Start pushed later) stays workable.
    func dismissDebt(_ commitment: WorkCommitment, at physicalNow: Date = .now) {
        beginUndoableChange("Dismiss Time Debt")
        defer { endUndoableChange() }
        let working = activeDebtPaymentEventID != nil && activeSession?.commitmentID == commitment.id
        if working { stop(at: physicalNow) }
        // A live session's own block no longer reserves time once it's stopped.
        let amount = working ? availableDebt(commitment, at: physicalNow) : debtCountdown(commitment, at: physicalNow)
        guard amount > 0.5 else { return }
        commitment.skippedSeconds += amount
        save()
    }
    /// How much of this block's unworked time is currently written off as skipped.
    func skippedTime(for event: ScheduleEvent, at now: Date = .now) -> Double {
        guard tracksTime(event), let c = commitment(event.commitmentID), c.skippedSeconds > 0.5 else { return 0 }
        return min(c.skippedSeconds, max(0, remainingSeconds(for: event, at: now) - balance(c, at: now).remaining))
    }
    /// Makes a skipped block active again with its own start–end, e.g. after an accidental dismiss.
    func restoreSkippedTime(for event: ScheduleEvent) {
        guard let c = commitment(event.commitmentID) else { return }
        restoreSkippedTime(c, seconds: skippedTime(for: event))
    }
    /// Puts skipped time back into a commitment's remaining work. Whatever doesn't fit its
    /// blocks on the calendar shows up as Time Debt.
    func restoreSkippedTime(_ c: WorkCommitment, seconds: Double) {
        let amount = min(c.skippedSeconds, max(0, seconds))
        guard amount > 0.5 else { return }
        beginUndoableChange("Restore Skipped Time")
        defer { endUndoableChange() }
        c.skippedSeconds -= amount
        save()
    }
    func deleteCategory(_ category: Category) {
        for event in events where event.categoryID == category.id {
            event.colorOverride = category.colorHex; event.categoryID = nil
        }
        for c in commitments where c.categoryID == category.id { c.colorHex = category.colorHex; c.categoryID = nil }
        for rule in rules where rule.categoryID == category.id { rule.categoryID = nil; rule.colorOverride = category.colorHex }
        for goal in goals where goal.categoryID == category.id && goal.parentGoalID == nil { deleteGoalRecord(goal) }
        context.delete(category); save()
    }
    @discardableResult func createProject(name: String, colorHex: String = "548FD0") -> Project? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { errorMessage = "Give the project a name."; return nil }
        let project = Project(name: trimmed, colorHex: colorHex, order: (projects.map(\.order).max() ?? -1) + 1)
        context.insert(project)
        guard save() else { return nil }
        currentProjectID = project.id
        return projects.first { $0.id == project.id }
    }
    func renameProject(_ project: Project, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        project.name = trimmed; save()
    }
    func deleteProject(_ project: Project) {
        guard projects.count > 1 else { errorMessage = "You need at least one project."; return }
        let projectCommitmentIDs = Set(commitments.filter { $0.projectID == project.id }.map(\.id))
        for session in sessions where projectCommitmentIDs.contains(session.commitmentID) { context.delete(session) }
        for todo in todos where todo.projectID == project.id { context.delete(todo) }
        for event in events where event.projectID == project.id { context.delete(event) }
        for commitment in commitments where commitment.projectID == project.id { context.delete(commitment) }
        for rule in rules where rule.projectID == project.id { context.delete(rule) }
        for goal in goals where goal.projectID == project.id { context.delete(goal) }
        for template in templates where template.projectID == project.id {
            for block in blocks(for: template) { context.delete(block) }
            context.delete(template)
        }
        context.delete(project)
        if currentProjectID == project.id { currentProjectID = nil }
        guard save() else { return }
        if currentProjectID == nil { currentProjectID = projects.first?.id }
    }
    func eventsInWeek(_ week: Date) -> [ScheduleEvent] {
        let end = CalendarMath.day(7, from: week)
        return currentEvents.filter { $0.start >= week && $0.start < end }
    }
    func blocks(for template: WeekTemplate) -> [TemplateBlock] { templateBlocks.filter { $0.templateID == template.id } }
    @discardableResult func saveCurrentWeekAsTemplate(name: String, from sourceWeek: Date? = nil) -> WeekTemplate? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { errorMessage = "Give the template a name."; return nil }
        let template = WeekTemplate(name: trimmed, order: (templates.map(\.order).max() ?? -1) + 1)
        context.insert(template)
        for event in eventsInWeek(sourceWeek ?? week) {
            let weekday = CalendarMath.calendar.component(.weekday, from: event.start)
            let block = TemplateBlock(templateID: template.id, weekday: weekday,
                                       startMinute: CalendarMath.snap(CalendarMath.minute(event.start)),
                                       endMinute: CalendarMath.snap(CalendarMath.minute(event.start)) + Int(event.duration / 60),
                                       title: event.title, subtitle: event.subtitle.isEmpty ? nil : event.subtitle, categoryID: event.categoryID,
                                       colorOverride: event.colorOverride, tracksTime: tracksTime(event))
            block.subgoalID = event.subgoalID
            context.insert(block)
        }
        guard save() else { return nil }
        return templates.first { $0.id == template.id }
    }
    @discardableResult func applyTemplate(_ template: WeekTemplate, to targetWeek: Date) -> Bool {
        beginUndoableChange("Apply Template")
        defer { endUndoableChange() }
        for event in eventsInWeek(targetWeek) {
            if let c = commitment(event.commitmentID) { c.releasedToDebt = true }
            context.delete(event)
        }
        for block in blocks(for: template) {
            let offset = ((block.weekday - CalendarMath.calendar.firstWeekday) + 7) % 7
            let day = CalendarMath.day(offset, from: targetWeek)
            let event = ScheduleEvent(title: block.title, start: CalendarMath.date(on: day, minute: block.startMinute),
                                       end: CalendarMath.date(on: day, minute: block.endMinute), categoryID: block.categoryID)
            event.subtitle = block.subtitle ?? ""; event.colorOverride = block.colorOverride; event.tracksTime = block.tracksTime; event.projectID = activeProjectID
            event.subgoalID = block.subgoalID
            context.insert(event)
            if block.tracksTime { attachCommitment(to: event) }
        }
        return save()
    }
    @discardableResult func clearWeek(_ week: Date) -> Bool {
        beginUndoableChange("Clear Week")
        defer { endUndoableChange() }
        for event in eventsInWeek(week) {
            if let c = commitment(event.commitmentID) { c.releasedToDebt = true }
            context.delete(event)
        }
        return save()
    }
    @discardableResult func importTemplate(name: String, csvText: String) -> WeekTemplate? {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else { errorMessage = "Give the template a name."; return nil }
        let lines = csvText.split(whereSeparator: \.isNewline).map(String.init).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        guard lines.count > 1 else { errorMessage = "That CSV has no rows."; return nil }
        let weekdayMap: [String: Int] = ["sunday": 1, "monday": 2, "tuesday": 3, "wednesday": 4, "thursday": 5, "friday": 6, "saturday": 7]
        let colorMap: [String: String] = [
            "pale lavender": "C9BFE0", "tan": "9D9685", "pale blue": "A9C9E8", "navy blue": "2C3E66",
            "medium blue": "3E8B96", "pale green": "A9D9A0", "purple": "B98CDE", "yellow": "E8C468", "red": "D97C6B"
        ]
        let fallbackPalette = ["548FD0", "9275C6", "D7809A", "8BAE70", "D3A653", "67A4A8", "8F9BA8",
                                "9D9685", "5EC8C0", "C77DFF", "E88D67", "4C9F70", "B0555F", "6C7BC9"]
        let formatter = DateFormatter(); formatter.dateFormat = "h:mm a"; formatter.locale = Locale(identifier: "en_US_POSIX")
        var categoryLookup = Dictionary(uniqueKeysWithValues: categories.map { ($0.name.lowercased(), $0) })
        var usedHexes = Set(categories.map { $0.colorHex.uppercased() })
        func distinctColor(preferred: String) -> String {
            let upper = preferred.uppercased()
            if !usedHexes.contains(upper) { usedHexes.insert(upper); return preferred }
            if let alt = fallbackPalette.first(where: { !usedHexes.contains($0.uppercased()) }) { usedHexes.insert(alt.uppercased()); return alt }
            return preferred
        }
        func category(named name: String, colorHex: String) -> Category {
            let key = name.lowercased()
            if let existing = categoryLookup[key] { return existing }
            let created = Category(name: name, colorHex: distinctColor(preferred: colorHex), tracksWork: false, order: (categories.map(\.order).max() ?? -1) + categoryLookup.count + 1)
            context.insert(created); categoryLookup[key] = created
            return created
        }
        let template = WeekTemplate(name: trimmedName, order: (templates.map(\.order).max() ?? -1) + 1)
        context.insert(template)
        var created = 0
        for line in lines.dropFirst() {
            let fields = line.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            guard fields.count >= 5, let weekday = weekdayMap[fields[0].lowercased()], !fields[1].isEmpty else { continue }
            let timeParts = fields[3].components(separatedBy: "-")
            guard timeParts.count == 2,
                  let startDate = formatter.date(from: timeParts[0].trimmingCharacters(in: .whitespaces)),
                  let endDate = formatter.date(from: timeParts[1].trimmingCharacters(in: .whitespaces)) else { continue }
            let startMinute = Calendar.current.component(.hour, from: startDate) * 60 + Calendar.current.component(.minute, from: startDate)
            var endMinute = Calendar.current.component(.hour, from: endDate) * 60 + Calendar.current.component(.minute, from: endDate)
            if endMinute <= startMinute { endMinute += 1440 }
            let colorName = fields.count > 5 ? fields[5].lowercased() : ""
            let hex = colorMap[colorName] ?? "8F9BA8"
            let categoryName = fields[4]
            let matchedCategory = categoryName.isEmpty ? nil : category(named: categoryName, colorHex: hex)
            let tracks = fields.count > 6 && fields[6].lowercased() == "yes"
            let subtitle = fields.count > 2 && !fields[2].isEmpty ? fields[2] : nil
            let block = TemplateBlock(templateID: template.id, weekday: weekday, startMinute: startMinute, endMinute: endMinute,
                                       title: fields[1], subtitle: subtitle, categoryID: matchedCategory?.id,
                                       colorOverride: matchedCategory == nil ? hex : nil, tracksTime: tracks)
            context.insert(block); created += 1
        }
        guard created > 0 else { errorMessage = "Couldn't read any rows from that CSV."; return nil }
        guard save() else { return nil }
        return templates.first { $0.id == template.id }
    }
    func renameTemplate(_ template: WeekTemplate, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        template.name = trimmed; save()
    }
    func deleteTemplate(_ template: WeekTemplate) {
        for block in blocks(for: template) { context.delete(block) }
        context.delete(template); save()
    }
}
