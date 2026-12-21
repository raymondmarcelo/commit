import Foundation
import Testing
import SwiftData
@testable import Commit

struct WorkAccountingTests {
    @Test func testCountdownShowsMinutesAndSeconds() {
        #expect(TimeText.countdown(1440) == "24m 00s")
        #expect(TimeText.countdown(1439) == "23m 59s")
        #expect(TimeText.countdown(0.2) == "0m 01s")
        #expect(TimeText.countdown(-1) == "0m 00s")
    }
    @Test func testCommitmentConservationWithOvertimeAndSkip() {
        for planned in [0.0, 900, 7200] {
            for actual in [0.0, 300, 4800, 8400] {
                for skipped in [0.0, 600, 9000] {
                    let b = WorkBalance(planned: planned, actual: actual, skipped: skipped)
                    XCTAssertEqual(b.planned, b.completed + b.remaining + b.skipped, accuracy: 0.001)
                    XCTAssertGreaterThanOrEqual(b.remaining, 0)
                    XCTAssertEqual(actual, b.completed + b.extra, accuracy: 0.001)
                }
            }
        }
    }
    @Test func testTimestampTimerExcludesPausesAndIncludesSleep() {
        let now = Date(timeIntervalSince1970: 100000)
        let session = WorkSession(commitmentID: UUID(), eventID: nil, now: now)
        session.pause(at: now.addingTimeInterval(1200))
        XCTAssertEqual(session.duration(at: now.addingTimeInterval(4800)), 1200)
        session.resume(at: now.addingTimeInterval(4800))
        XCTAssertEqual(session.duration(at: now.addingTimeInterval(8400)), 4800)
        session.stop(at: now.addingTimeInterval(8400))
        XCTAssertEqual(session.duration(at: now.addingTimeInterval(100000)), 4800)
        session.resume(at: now.addingTimeInterval(100001))
        XCTAssertEqual(session.duration(at: now.addingTimeInterval(200000)), 4800)
    }
    @Test func testDeveloperSpeedScalesOnlyActiveTime() {
        let now = Date(timeIntervalSince1970: 100000)
        let session = WorkSession(commitmentID: UUID(), eventID: nil, now: now, timeScale: 60)
        XCTAssertEqual(session.duration(at: now.addingTimeInterval(2)), 120)
        session.pause(at: now.addingTimeInterval(3))
        XCTAssertEqual(session.duration(at: now.addingTimeInterval(100)), 180)
        session.resume(at: now.addingTimeInterval(100))
        session.stop(at: now.addingTimeInterval(101))
        XCTAssertEqual(session.duration(at: now.addingTimeInterval(1000)), 240)
    }
    @Test func testStartingLateOnlyCountsActualTime() {
        let start = Date(timeIntervalSince1970: 100000)
        let session = WorkSession(commitmentID: UUID(), eventID: nil, now: start.addingTimeInterval(1800))
        session.stop(at: start.addingTimeInterval(7200))
        let b = WorkBalance(planned: 7200, actual: session.duration(at: .now), skipped: 0)
        XCTAssertEqual(b.completed, 5400); XCTAssertEqual(b.remaining, 1800)
    }
    @Test func testSnapAndMidnight() {
        XCTAssertEqual(CalendarMath.snap(7), 5)
        XCTAssertEqual(CalendarMath.snap(8), 10)
        XCTAssertEqual(CalendarMath.snap(29), 30)
        let day = CalendarMath.calendar.startOfDay(for: .now)
        XCTAssertEqual(CalendarMath.minute(CalendarMath.date(on: day, minute: 23 * 60 + 45)), 1425)
    }
}

@MainActor struct PlannerStoreTests {
    @Test func testUndoRedoCalendarCreationMoveAndDeletion() throws {
        let db = try container(); let store = PlannerStore(context: db.mainContext)
        let start = Date.now.addingTimeInterval(3600)
        let event = addWork(store, start: start)
        let id = event.id
        #expect(store.undoManager.canUndo)
        store.undoLastChange()
        #expect(store.events.isEmpty)
        #expect(store.commitments.isEmpty)
        store.redoLastChange()
        let restored = try #require(store.event(id))
        store.move(restored, start: start.addingTimeInterval(1800), duration: 3600)
        store.undoLastChange()
        #expect(store.event(id)?.start == start)
        #expect(store.event(id)?.duration == 7200)
        let commitmentID = try #require(store.event(id)?.commitmentID)
        let session = WorkSession(commitmentID: commitmentID, eventID: id, now: start)
        session.stop(at: start.addingTimeInterval(600))
        store.context.insert(session); store.save()
        store.deleteEventsAndDebt([try #require(store.event(id))])
        #expect(store.sessions.isEmpty)
        #expect(store.commitments.isEmpty)
        store.undoLastChange()
        #expect(store.event(id) != nil)
        #expect(store.sessions.count == 1)
        #expect(store.balance(try #require(store.commitment(commitmentID))).remaining == 6600)
        store.redoLastChange()
        #expect(store.events.isEmpty)
        #expect(store.sessions.isEmpty)
    }
    @Test func testUndoGroupsTemplateAndClearWeekAndProtectsNewWork() throws {
        let db = try container(); let store = PlannerStore(context: db.mainContext)
        let start = CalendarMath.day(1, from: CalendarMath.week(.now))
        let original = addWork(store, start: start)
        let originalID = original.id
        let template = try #require(store.saveCurrentWeekAsTemplate(name: "Undo template", from: CalendarMath.week(start)))
        #expect(store.applyTemplate(template, to: CalendarMath.week(start)))
        #expect(store.event(originalID) == nil)
        store.undoLastChange()
        #expect(store.event(originalID) != nil)
        #expect(store.events.count == 1)
        #expect(store.commitments.count == 1)
        store.redoLastChange()
        #expect(store.event(originalID) == nil)
        let replacementID = try #require(store.events.first?.id)
        #expect(store.clearWeek(CalendarMath.week(start)))
        store.undoLastChange()
        #expect(store.event(replacementID) != nil)
        let event = try #require(store.event(replacementID))
        let session = WorkSession(commitmentID: try #require(event.commitmentID), eventID: event.id, now: start)
        session.stop(at: start.addingTimeInterval(600))
        store.context.insert(session)
        store.save()
        #expect(!store.undoManager.canUndo)
        #expect(!store.undoManager.canRedo)
        store.undoLastChange()
        #expect(store.sessions.count == 1)
    }

    @Test func testSubgoalTimerAndDebtRollUpOnceToCategoryGoal() throws {
        let db = try container(); let store = PlannerStore(context: db.mainContext)
        let category = workCategory(store)
        let parent = try #require(store.saveGoal(nil, categoryID: category.id, targetSeconds: 36000,
            deadline: CalendarMath.day(20, from: .now), workdays: [2,3,4,5,6], plannedDailySeconds: nil))
        let child = try #require(store.saveGoal(nil, categoryID: category.id, targetSeconds: 3600,
            deadline: parent.deadline, workdays: parent.workdays, plannedDailySeconds: nil,
            name: "Learn sales", parentGoalID: parent.id))
        let sibling = try #require(store.saveGoal(nil, categoryID: category.id, targetSeconds: 7200,
            deadline: parent.deadline, workdays: parent.workdays, plannedDailySeconds: nil,
            name: "Film content", parentGoalID: parent.id))
        let now = Date.now
        #expect(store.quickStart(title: "Practice", category: category, at: now, actualNow: now, subgoalID: child.id))
        let commitment = try #require(store.commitment(store.activeSession?.commitmentID))
        #expect(commitment.goalID == parent.id)
        #expect(commitment.subgoalID == child.id)
        #expect(store.goalProgress(parent, at: now.addingTimeInterval(600)) == 600)
        #expect(store.goalProgress(child, at: now.addingTimeInterval(600)) == 600)
        #expect(store.goalProgress(sibling, at: now.addingTimeInterval(600)) == 0)
        store.stop(at: now.addingTimeInterval(600))
        commitment.releasedToDebt = true
        store.save()
        #expect(store.startDebt(commitment, at: now.addingTimeInterval(601), actualNow: now.addingTimeInterval(601)))
        #expect(store.activeSession?.subgoalID == child.id)
        #expect(store.goalProgress(parent, at: now.addingTimeInterval(901)) == 900)
        #expect(store.goalProgress(child, at: now.addingTimeInterval(901)) == 900)
        #expect(store.currentGoals.count == 1)
        #expect(store.subgoals(of: parent).count == 2)
    }

    @Test func testSubgoalRecurrencePersistenceAndHistoryProtection() throws {
        let db = try container(); let store = PlannerStore(context: db.mainContext)
        let category = workCategory(store)
        let parent = try #require(store.saveGoal(nil, categoryID: category.id, targetSeconds: 36000,
            deadline: CalendarMath.day(30, from: .now), workdays: [2,3,4,5,6], plannedDailySeconds: nil))
        let child = try #require(store.saveGoal(nil, categoryID: category.id, targetSeconds: 7200,
            deadline: parent.deadline, workdays: parent.workdays, plannedDailySeconds: nil,
            name: "Film", parentGoalID: parent.id))
        var draft = EventDraft(start: Date.now.addingTimeInterval(60), categoryID: category.id)
        draft.title = "Record"; draft.subgoalID = child.id
        draft.repeatFrequency = "Weekly"; draft.repeatUntil = CalendarMath.day(14, from: draft.start)
        #expect(store.saveEvent(draft))
        #expect(store.events.count == 3)
        #expect(store.events.allSatisfy { $0.subgoalID == child.id && store.commitment($0.commitmentID)?.subgoalID == child.id })
        let reopened = PlannerStore(context: db.mainContext)
        #expect(reopened.subgoals(of: parent).count == 1)
        let event = try #require(store.events.first)
        let session = WorkSession(commitmentID: event.commitmentID!, eventID: event.id, now: .now)
        session.subgoalID = child.id; session.stop(at: session.startedAt.addingTimeInterval(60))
        store.context.insert(session); store.save()
        var edit = EventDraft(start: event.start, categoryID: category.id, event: event)
        edit.subgoalID = nil
        #expect(!store.saveEvent(edit))
        #expect(store.goalProgress(child) == 60)
        store.deleteGoal(child)
        #expect(store.goalProgress(parent) == 60)
        #expect(store.sessions.count == 1)
        #expect(store.events.allSatisfy { $0.subgoalID == nil })
    }

    @Test func testDebtCountdownUsesPhysicalTimeAtDeveloperSpeed() throws {
        let container = try container(); let store = PlannerStore(context: container.mainContext)
        let now = Date.now
        let original = addWork(store, start: now.addingTimeInterval(-7200), minutes: 24)
        let commitment = store.commitment(original.commitmentID)!
        let repayment = ScheduleEvent(title: "Repayment", start: now, end: now.addingTimeInterval(7200), categoryID: original.categoryID)
        repayment.commitmentID = commitment.id
        repayment.isRescheduled = true
        repayment.isAdHoc = true // Paying Time Debt directly, as started from the Time Debt list.
        let session = WorkSession(commitmentID: commitment.id, eventID: repayment.id, now: now, timeScale: 300)
        store.context.insert(repayment)
        store.context.insert(session)
        store.save()
        #expect(store.debtCountdown(commitment, at: now) == 1440)
        #expect(store.debtCountdown(commitment, at: now.addingTimeInterval(1)) == 1140)
        session.pause(at: now.addingTimeInterval(2))
        #expect(store.debtCountdown(commitment, at: now.addingTimeInterval(3)) == 840)
        session.resume(at: now.addingTimeInterval(3))
        #expect(store.debtCountdown(commitment, at: now.addingTimeInterval(10)) == 0)
    }
    @Test func testAnalyticsScopesUseSamePlacementTotals() throws {
        let db = try container()
        let store = PlannerStore(context: db.mainContext)
        let start = CalendarMath.day(1, from: store.week)
        let event = addWork(store, start: start)
        let commitment = try #require(store.commitment(event.commitmentID))
        // A 15-minute original budget with a block later extended to 31 minutes.
        commitment.plannedSeconds = 900
        event.end = start.addingTimeInterval(1860)
        let session = WorkSession(commitmentID: commitment.id, eventID: event.id, now: start)
        session.stop(at: event.end)
        store.context.insert(session)
        store.save()
        let weekly = store.analyticsTotals(in: store.week)
        let all = store.analyticsTotals()
        #expect(weekly.planned == 1860)
        #expect(weekly.completed == 1860)
        #expect(all.planned == weekly.planned)
        #expect(all.completed == weekly.completed)
        _ = addWork(store, start: CalendarMath.day(-7, from: start))
        #expect(store.analyticsTotals().planned == weekly.planned + 7200)
        #expect(store.analyticsTotals(in: store.week).planned == weekly.planned)
        #expect(store.analyticsTotals().completed == weekly.completed)
        store.delete(event)
        #expect(store.analyticsTotals(in: store.week).completed == 0)
        #expect(store.analyticsTotals().completed == 0)
        let other = try #require(store.createProject(name: "Separate", colorHex: "548FD0"))
        store.selectProject(other)
        #expect(store.analyticsTotals().planned == 0)
    }
    @Test func testDeletingCompletedBlockErasesPersistedAccounting() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("delete-work-\(UUID().uuidString).store")
        defer {
            for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: url.path + suffix) }
        }
        var deletedID: UUID?
        var keptID: UUID?
        do {
            let db = try container(url: url)
            let store = PlannerStore(context: db.mainContext)
            let event = addWork(store, start: .now.addingTimeInterval(-20000))
            deletedID = event.commitmentID
            let session = WorkSession(commitmentID: event.commitmentID!, eventID: event.id, now: event.start)
            session.stop(at: event.end)
            store.context.insert(session)
            store.save()
            let kept = addWork(store, title: "Keep", start: .now.addingTimeInterval(10000))
            keptID = kept.commitmentID
            #expect(store.trackedSeconds(for: try #require(store.currentProject)) > 0)
            store.delete(event)
            #expect(store.commitment(deletedID) == nil)
            #expect(store.sessions.isEmpty)
            #expect(store.trackedSeconds(for: try #require(store.currentProject)) == 0)
            #expect(store.commitment(keptID) != nil)
        }
        let db = try container(url: url)
        let store = PlannerStore(context: db.mainContext)
        #expect(store.commitment(deletedID) == nil)
        #expect(store.sessions.isEmpty)
        #expect(store.commitment(keptID) != nil)
        #expect(store.events.count == 1)
    }
    @Test func testTodayTodosResetWithPlannerClockAtMidnight() throws {
        let defaults = UserDefaults.standard
        let previousMode = defaults.object(forKey: "developerMode")
        let previousOffset = defaults.object(forKey: "developerClockOffset")
        defer {
            if let previousMode { defaults.set(previousMode, forKey: "developerMode") }
            else { defaults.removeObject(forKey: "developerMode") }
            if let previousOffset { defaults.set(previousOffset, forKey: "developerClockOffset") }
            else { defaults.removeObject(forKey: "developerClockOffset") }
        }
        defaults.set(true, forKey: "developerMode")
        defaults.set(0.0, forKey: "developerClockOffset")
        let db = try container()
        let store = PlannerStore(context: db.mainContext)
        let actualNow = CalendarMath.date(on: .now, minute: 12 * 60)
        let nextDay = CalendarMath.day(1, from: actualNow)
        let midnight = CalendarMath.calendar.startOfDay(for: nextDay)
        defaults.set(midnight.timeIntervalSince(actualNow) - 1, forKey: "developerClockOffset")
        #expect(store.addTodoToday(title: "Yesterday’s task", at: actualNow))
        let previous = try #require(store.visibleTodosToday(at: actualNow).first)
        store.toggleTodo(previous)
        #expect(store.visibleTodosToday(at: actualNow).count == 1)
        // Physical time is still the same day; only the planner crosses midnight.
        #expect(store.visibleTodosToday(at: actualNow.addingTimeInterval(1)).isEmpty)
        #expect(store.addTodoToday(title: "New day", at: actualNow.addingTimeInterval(1)))
        let today = store.visibleTodosToday(at: actualNow.addingTimeInterval(1))
        #expect(today.map(\.title) == ["New day"])
        #expect(today.first?.isCompleted == false)
        store.setShowsTodosDaily(false)
        #expect(store.visibleTodosToday(at: actualNow.addingTimeInterval(1)).count == 2)
    }
    @Test func testDailyTodosPersistAndStayScopedToProject() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("todos-\(UUID().uuidString).store")
        defer {
            for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: url.path + suffix) }
        }
        let day = CalendarMath.calendar.startOfDay(for: .now)
        let tomorrow = CalendarMath.day(1, from: day)
        var projectID: UUID?
        do {
            let db = try container(url: url)
            let store = PlannerStore(context: db.mainContext)
            projectID = store.activeProjectID
            #expect(!store.addTodo(title: "   ", on: day))
            #expect(store.addTodo(title: "  Read chapter  ", on: day))
            #expect(store.addTodo(title: "Write notes", on: tomorrow))
            #expect(store.visibleTodos(on: day, dailyOnly: true).map(\.title) == ["Read chapter"])
            #expect(store.visibleTodos(on: tomorrow, dailyOnly: true).count == 1)
            #expect(store.visibleTodos(on: tomorrow, dailyOnly: false).count == 2)
            store.toggleTodo(try #require(store.visibleTodos(on: day, dailyOnly: true).first))
            store.setShowsTodosDaily(false)
            let other = try #require(store.createProject(name: "Other", colorHex: "548FD0"))
            store.selectProject(other)
            #expect(store.visibleTodos(on: day, dailyOnly: false).isEmpty)
        }
        do {
            let db = try container(url: url)
            let store = PlannerStore(context: db.mainContext)
            store.currentProjectID = projectID
            #expect(!store.showsTodosDaily)
            let item = try #require(store.visibleTodos(on: day, dailyOnly: true).first)
            #expect(item.isCompleted)
            #expect(store.visibleTodos(on: tomorrow, dailyOnly: false).count == 2)
            store.deleteTodo(item)
            #expect(store.visibleTodos(on: day, dailyOnly: true).isEmpty)
            #expect(store.visibleTodos(on: tomorrow, dailyOnly: false).count == 1)
        }
    }
    @Test func testCopyPasteKeepsSpacingAndDuplicateLandsAtDropTime() throws {
        let db = try container(url: FileManager.default.temporaryDirectory.appendingPathComponent("paste-\(UUID().uuidString).store"))
        let store = PlannerStore(context: db.mainContext)
        let day = CalendarMath.day(3, from: CalendarMath.calendar.startOfDay(for: .now))
        for (title, minute) in [("Read", 540), ("Write", 660)] {
            var draft = EventDraft(start: CalendarMath.date(on: day, minute: minute), categoryID: workCategory(store).id)
            draft.title = title; draft.end = draft.start.addingTimeInterval(1800)
            #expect(store.saveEvent(draft))
        }
        store.copyBlocks(store.events)
        let target = CalendarMath.date(on: CalendarMath.day(1, from: day), minute: 780)
        #expect(store.pasteBlocks(at: target) == 2)
        let pasted = store.events.filter { $0.start >= target }.sorted { $0.start < $1.start }
        #expect(pasted.map(\.title) == ["Read", "Write"])
        #expect(pasted.map(\.start) == [target, target.addingTimeInterval(7200)])
        #expect(pasted.allSatisfy { $0.duration == 1800 })
        let original = try #require(store.events.first { $0.title == "Read" && $0.start < target })
        let dropAt = CalendarMath.date(on: day, minute: 900)
        #expect(store.duplicate(original, at: dropAt))
        #expect(store.events.contains { $0.id == original.id && $0.start == CalendarMath.date(on: day, minute: 540) })
        #expect(store.events.contains { $0.id != original.id && $0.title == "Read" && $0.start == dropAt && $0.duration == 1800 })
        #expect(store.events.count == 5)
    }
    @Test func testTodoAttachesToBlockAndMovesToItsDay() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("todo-block-\(UUID().uuidString).store")
        defer {
            for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: url.path + suffix) }
        }
        let day = CalendarMath.calendar.startOfDay(for: .now)
        let blockDay = CalendarMath.day(2, from: day)
        do {
            let db = try container(url: url)
            let store = PlannerStore(context: db.mainContext)
            var draft = EventDraft(start: CalendarMath.date(on: blockDay, minute: 900), categoryID: workCategory(store).id)
            draft.title = "Study"
            #expect(store.saveEvent(draft))
            #expect(store.addTodo(title: "Read chapter", on: day))
            let event = try #require(store.events.first)
            let item = try #require(store.todos.first)
            store.assignTodo(item, to: event)
            #expect(store.todos(for: event).map(\.title) == ["Read chapter"])
            #expect(store.event(for: item)?.id == event.id)
            #expect(CalendarMath.calendar.isDate(item.day, inSameDayAs: blockDay))
        }
        do {
            let db = try container(url: url)
            let store = PlannerStore(context: db.mainContext)
            let event = try #require(store.events.first)
            let item = try #require(store.todos(for: event).first)
            store.assignTodo(item, to: nil)
            #expect(store.todos(for: event).isEmpty)
            #expect(store.event(for: item) == nil)
        }
    }
    @Test func testGoalPlanSplitsRemainingHoursAcrossWorkdays() {
        let calendar = CalendarMath.calendar
        // Monday, September 21, 2026.
        let monday = calendar.date(from: DateComponents(year: 2026, month: 9, day: 21, hour: 9))!
        let deadline = calendar.date(from: DateComponents(year: 2026, month: 10, day: 2, hour: 23, minute: 59))!
        let weekdays: Set<Int> = [2, 3, 4, 5, 6]
        let plan = GoalPlan(target: 20 * 3600, completed: 0, createdAt: monday, deadline: deadline,
                            workdays: weekdays, plannedDaily: nil, completedAt: nil, now: monday)
        #expect(plan.workdaysLeft == 10)
        XCTAssertEqual(plan.recommendedDaily, 2 * 3600, accuracy: 0.001)
        #expect(calendar.isDate(plan.projectedFinish!, inSameDayAs: deadline))
        #expect(plan.status == .onPace)
        // A faster planned pace moves the projected finish but never the deadline.
        let faster = GoalPlan(target: 20 * 3600, completed: 0, createdAt: monday, deadline: deadline,
                              workdays: weekdays, plannedDaily: 4 * 3600, completedAt: nil, now: monday)
        #expect(calendar.component(.day, from: faster.projectedFinish!) == 25)
        let slower = GoalPlan(target: 20 * 3600, completed: 0, createdAt: monday, deadline: deadline,
                              workdays: weekdays, plannedDaily: 3600, completedAt: nil, now: monday)
        #expect(slower.status == .behind)
        // Falling short of an even split across the workdays that have passed is behind.
        let thursday = calendar.date(from: DateComponents(year: 2026, month: 9, day: 24, hour: 9))!
        let late = GoalPlan(target: 20 * 3600, completed: 3600, createdAt: monday, deadline: deadline,
                            workdays: weekdays, plannedDaily: nil, completedAt: nil, now: thursday)
        #expect(late.workdaysLeft == 7)
        #expect(late.status == .behind)
        let overdue = GoalPlan(target: 3600, completed: 0, createdAt: monday, deadline: monday, workdays: weekdays,
                               plannedDaily: nil, completedAt: nil, now: thursday)
        #expect(overdue.status == .overdue)
        XCTAssertEqual(overdue.recommendedDaily, 0)
    }
    @MainActor @Test func testGoalAssignmentProgressDebtAndCompletion() throws {
        let container = try container(); let store = PlannerStore(context: container.mainContext)
        let now = Date.now
        let category = workCategory(store)
        let unworked = addWork(store, title: "Before goal", start: now.addingTimeInterval(86400), minutes: 60)
        let goal = try #require(store.saveGoal(nil, categoryID: category.id, targetSeconds: 3 * 3600,
                                               deadline: now.addingTimeInterval(14 * 86400), workdays: [1, 2, 3, 4, 5, 6, 7], plannedDailySeconds: nil))
        goal.createdAt = now.addingTimeInterval(-86400); store.save()
        // Unworked blocks that already existed join the new goal; new blocks are assigned automatically.
        #expect(store.commitment(unworked.commitmentID)?.goalID == goal.id)
        let missed = addWork(store, title: "Missed", start: now.addingTimeInterval(-7200), minutes: 120)
        let commitment = try #require(store.commitment(missed.commitmentID))
        #expect(commitment.goalID == goal.id)
        // Scheduling doesn't advance a goal; only recorded work does.
        XCTAssertEqual(store.goalProgress(goal, at: now), 0)
        XCTAssertEqual(store.goalScheduled(goal, at: now), 3600, accuracy: 1)
        let worked = WorkSession(commitmentID: commitment.id, eventID: missed.id, now: missed.start)
        worked.stop(at: missed.start.addingTimeInterval(3600))
        store.context.insert(worked); store.save()
        XCTAssertEqual(store.goalProgress(goal, at: now), 3600, accuracy: 0.001)
        // The unfinished hour is debt that still belongs to the goal, and paying it advances the goal.
        XCTAssertEqual(store.goalDebt(goal, at: now), 3600, accuracy: 1)
        #expect(store.startDebt(commitment, at: now, actualNow: now))
        store.stop(at: now.addingTimeInterval(3600))
        XCTAssertEqual(store.goalProgress(goal, at: now.addingTimeInterval(3600)), 7200, accuracy: 1)
        #expect(store.goal(goal.id)?.completedAt == nil)
        // Quick Start work in the goal's category counts, and reaching the target completes the goal.
        #expect(store.quickStart(title: "Improvised", category: category, at: now.addingTimeInterval(7200)))
        store.stop(at: now.addingTimeInterval(7200 + 3600))
        store.refreshGoalCompletion(at: now.addingTimeInterval(7200 + 3600))
        #expect(store.goal(goal.id)?.completedAt != nil)
        // A completed goal stops receiving new blocks, and the category can take a new goal.
        let after = addWork(store, title: "After", start: now.addingTimeInterval(3 * 86400), minutes: 30)
        #expect(store.commitment(after.commitmentID)?.goalID == nil)
        let next = store.saveGoal(nil, categoryID: category.id, targetSeconds: 3600, deadline: now.addingTimeInterval(7 * 86400),
                                  workdays: [2, 3, 4, 5, 6], plannedDailySeconds: nil)
        #expect(next != nil)
        #expect(store.commitment(after.commitmentID)?.goalID == next?.id)
    }
    @MainActor @Test func testGoalNameFallsBackToCategory() throws {
        let container = try container(); let store = PlannerStore(context: container.mainContext)
        let category = workCategory(store)
        let goal = try #require(store.saveGoal(nil, categoryID: category.id, targetSeconds: 3600, deadline: .now.addingTimeInterval(7 * 86400),
                                               workdays: [2, 3, 4, 5, 6], plannedDailySeconds: nil, name: "  Film 100 videos "))
        #expect(goal.name == "Film 100 videos")
        #expect(store.goalName(goal) == "Film 100 videos")
        // Clearing the name goes back to showing the category.
        store.saveGoal(goal, categoryID: category.id, targetSeconds: 3600, deadline: goal.deadline,
                       workdays: goal.workdays, plannedDailySeconds: nil, name: " ")
        #expect(goal.name == nil)
        #expect(store.goalName(goal) == category.name)
    }
    @Test func testFocusAnalyticsOnlyUsesCompletedCalendarBlocks() throws {
        let db = try container(); let store = PlannerStore(context: db.mainContext)
        let start = Date.now.addingTimeInterval(-20000)
        let complete = addWork(store, title: "Completed internship", start: start, minutes: 50)
        let partial = addWork(store, title: "Unfinished work", start: start.addingTimeInterval(4000), minutes: 50)
        let skipped = addWork(store, title: "Skipped work", start: start.addingTimeInterval(8000), minutes: 50)
        let manual = addWork(store, title: "Corrected block", start: start.addingTimeInterval(12000), minutes: 50)
        func record(_ event: ScheduleEvent, seconds: Double) {
            let session = WorkSession(commitmentID: event.commitmentID!, eventID: event.id, now: event.start)
            session.stop(at: event.start.addingTimeInterval(seconds))
            store.context.insert(session)
        }
        record(complete, seconds: 3000)
        record(partial, seconds: 600)
        record(skipped, seconds: 600)
        store.commitment(skipped.commitmentID)?.skippedSeconds = 2400
        // A detached historical timer must not enter the average through its commitment.
        let detached = WorkSession(commitmentID: complete.commitmentID!, eventID: UUID(), now: start.addingTimeInterval(-4000))
        detached.stop(at: start.addingTimeInterval(-3940)); store.context.insert(detached)
        store.save()
        #expect(store.setRecordedWork(for: manual, seconds: 3000))
        let blocks = store.completedFocusBlocks(at: .now)
        #expect(Set(blocks.map(\.id)) == Set([complete.id, manual.id]))
        #expect(blocks.reduce(0) { $0 + $1.recordedSeconds } == 6000)
        #expect(FocusAnalytics(intervals: blocks.flatMap(\.intervals)).runs.map(\.seconds) == [3000])
        #expect(blocks.first { $0.id == manual.id }?.intervals.isEmpty == true)
        // Analytics reads must not mutate recorded totals or balances.
        #expect(store.completedSeconds(for: partial) == 600)
        #expect(store.commitment(skipped.commitmentID)?.skippedSeconds == 2400)
    }

    @Test func testDebtSourceSurvivesTrimmingAndRepaymentPlacement() throws {
        let db = try container(); let store = PlannerStore(context: db.mainContext)
        let now = Date.now
        let original = addWork(store, title: "Internship", start: now, minutes: 30)
        let commitment = try #require(store.commitment(original.commitmentID))
        let originalID = original.id
        let originalEnd = original.end
        #expect(store.debtOrigin(commitment).start == now)
        #expect(!store.debtOrigin(commitment).estimated)
        #expect(store.quickStart(title: "Internship", category: workCategory(store), at: now))
        store.stop(at: now.addingTimeInterval(1900))
        #expect(store.event(originalID) == nil)
        let origin = store.debtOrigin(commitment)
        #expect(origin.start == now)
        #expect(origin.end == originalEnd)
        #expect(origin.eventID == nil)
        let future = now.addingTimeInterval(10000)
        #expect(store.scheduleDebt(commitment, start: future, seconds: 600))
        #expect(store.debtOrigin(commitment).start == now)
        #expect(store.debtOrigin(commitment).end == originalEnd)
        #expect(store.debtOrigin(commitment).eventID == nil)
    }

    @Test func testLegacyDebtSourceIsExplicitlyEstimated() throws {
        let db = try container(); let store = PlannerStore(context: db.mainContext)
        let end = Date.now
        let commitment = WorkCommitment(title: "Old work", plannedSeconds: 5400, originalEnd: end, categoryID: nil, colorHex: "548FD0")
        let origin = store.debtOrigin(commitment)
        #expect(origin.estimated)
        #expect(origin.start == end.addingTimeInterval(-5400))
        #expect(origin.end == end)
        #expect(origin.eventID == nil)
    }

    private func container(url: URL? = nil) throws -> ModelContainer {
        let schema = Schema([Project.self, WeekTemplate.self, TemplateBlock.self, TodoItem.self, Category.self, ScheduleEvent.self, WorkCommitment.self, WorkSession.self, RecurrenceRule.self, PlannerSettings.self, Goal.self])
        let configuration: ModelConfiguration
        if let url { configuration = ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none) }
        else { configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none) }
        return try ModelContainer(for: schema, configurations: [configuration])
    }
    private func workCategory(_ store: PlannerStore) -> Commit.Category {
        if let c = store.categories.first(where: { $0.name == "Work" }) { return c }
        let c = Category(name: "Work", colorHex: "548FD0", tracksWork: true)
        store.context.insert(c); store.save(); return c
    }
    private func addWork(_ store: PlannerStore, title: String = "Focus", start: Date, minutes: Double = 120) -> ScheduleEvent {
        var draft = EventDraft(start: start, categoryID: workCategory(store).id)
        draft.title = title; draft.tracksTime = true; draft.end = start.addingTimeInterval(minutes * 60)
        XCTAssertTrue(store.saveEvent(draft))
        return store.events.first { $0.title == title }!
    }
    @Test func testTotalsCanBeLimitedToOneTrackedCategory() throws {
        let container = try container(); let store = PlannerStore(context: container.mainContext)
        let internship = Category(name: "Internship", colorHex: "D060C0", tracksWork: true, order: 99)
        store.context.insert(internship); store.save()
        let start = Date.now.addingTimeInterval(86400)
        _ = addWork(store, title: "Work block", start: start, minutes: 120)
        var draft = EventDraft(start: start.addingTimeInterval(3 * 3600), categoryID: internship.id)
        draft.title = "Internship block"
        XCTAssertTrue(store.saveEvent(draft))
        XCTAssertEqual(store.analyticsTotals().planned, 3 * 3600, accuracy: 1)
        store.totalsCategoryID = internship.id
        XCTAssertEqual(store.analyticsTotals().planned, 3600, accuracy: 1)
        // A category that stops tracking time falls back to the combined totals.
        internship.tracksWork = false
        #expect(store.effectiveTotalsCategoryID == nil)
        XCTAssertEqual(store.analyticsTotals().planned, 3 * 3600, accuracy: 1)
    }
    @Test func testMissedWorkBecomesDebtButDeletedBlockIsRemoved() throws {
        let container = try container(); let store = PlannerStore(context: container.mainContext)
        let event = addWork(store, start: .now.addingTimeInterval(-10800))
        let commitment = store.commitment(event.commitmentID)!
        XCTAssertEqual(store.debts().count, 1)
        XCTAssertEqual(store.balance(commitment).remaining, 7200)
        store.delete(event)
        XCTAssertTrue(store.events.isEmpty)
        XCTAssertTrue(store.debts().isEmpty)
        XCTAssertTrue(store.commitments.isEmpty)
    }
    @Test func testManualCorrectionUpdatesGoalsDebtAndUndo() throws {
        let db = try container(); let store = PlannerStore(context: db.mainContext)
        let category = workCategory(store)
        let parent = try #require(store.saveGoal(nil, categoryID: category.id, targetSeconds: 3600,
            deadline: CalendarMath.day(7, from: .now), workdays: [2,3,4,5,6], plannedDailySeconds: nil))
        let child = try #require(store.saveGoal(nil, categoryID: category.id, targetSeconds: 3600,
            deadline: parent.deadline, workdays: parent.workdays, plannedDailySeconds: nil,
            name: "Film", parentGoalID: parent.id))
        let start = Date.now.addingTimeInterval(-7200)
        parent.createdAt = start.addingTimeInterval(-60)
        var draft = EventDraft(start: start, categoryID: category.id)
        draft.title = "Filming"; draft.subgoalID = child.id
        #expect(store.saveEvent(draft))
        let event = try #require(store.events.first)
        let c = try #require(store.commitment(event.commitmentID))
        #expect(store.setRecordedWork(for: event, seconds: 3600))
        #expect(store.completedSeconds(for: event) == 3600)
        #expect(store.sessions.first?.isManual == true)
        #expect(store.goalProgress(parent) == 3600)
        #expect(store.goalProgress(child) == 3600)
        #expect(parent.completedAt != nil && child.completedAt != nil)
        #expect(!store.isMissed(event, at: .now, accountingAt: .now))
        #expect(store.setRecordedWork(for: event, seconds: 900))
        #expect(store.sessions.count == 1)
        #expect(store.balance(c).remaining == 2700)
        #expect(parent.completedAt == nil && child.completedAt == nil)
        store.undoLastChange()
        #expect(store.completedSeconds(for: event) == 3600)
        #expect(parent.completedAt != nil)
        store.redoLastChange()
        #expect(store.completedSeconds(for: event) == 900)
        store.skip(c)
        #expect(store.setRecordedWork(for: event, seconds: 0))
        #expect(store.balance(c).remaining == 3600)
        #expect(store.isMissed(event, at: .now, accountingAt: .now))
        #expect(store.sessions.isEmpty)
        #expect(!store.setRecordedWork(for: event, seconds: -.infinity))
        // Corrections never record more than the block holds.
        #expect(store.setRecordedWork(for: event, seconds: event.duration + 5000))
        #expect(store.sessions.reduce(0) { $0 + store.sessionDuration($1) } == event.duration)
    }

    @Test func testCorrectionLeavesRepaymentHistoryIntact() throws {
        let db = try container(); let store = PlannerStore(context: db.mainContext)
        let original = addWork(store, start: Date.now.addingTimeInterval(-10800))
        let c = try #require(store.commitment(original.commitmentID))
        #expect(store.scheduleDebt(c, start: .now.addingTimeInterval(3600), seconds: 7200))
        let repayment = try #require(store.events.first { $0.isRescheduled })
        #expect(store.setRecordedWork(for: repayment, seconds: 600))
        #expect(store.setRecordedWork(for: original, seconds: 1200))
        #expect(store.completedSeconds(for: repayment) == 600)
        #expect(store.balance(c).remaining == 5400)
        #expect(store.sessions.count == 2)
        #expect(store.setRecordedWork(for: original, seconds: 0))
        #expect(store.completedSeconds(for: repayment) == 600)
        #expect(store.balance(c).remaining == 6600)
    }

    @Test func testDeletingRepaymentPreservesMissedOriginalAndDebt() throws {
        let db = try container(); let store = PlannerStore(context: db.mainContext)
        let now = Date.now
        let original = addWork(store, start: now.addingTimeInterval(-10800), minutes: 65)
        let c = try #require(store.commitment(original.commitmentID))
        let future = now.addingTimeInterval(3600)
        #expect(store.scheduleDebt(c, start: future, seconds: 3900))
        store.delete(try #require(store.events.first { $0.isRescheduled }))
        #expect(store.event(original.id) != nil)
        #expect(c.plannedSeconds == 3900)
        #expect(store.availableDebt(c) == 3900)
        #expect(store.isMissed(original, at: now, accountingAt: now))
        #expect(store.scheduleDebt(c, start: future, seconds: 3900))
        let repayment = try #require(store.events.first { $0.isRescheduled })
        let session = WorkSession(commitmentID: c.id, eventID: repayment.id, now: future)
        session.stop(at: future.addingTimeInterval(600))
        store.context.insert(session); store.save()
        store.deleteEventsAndDebt([repayment])
        #expect(store.event(original.id) != nil)
        #expect(store.sessions.count == 1)
        #expect(c.plannedSeconds == 3900)
        #expect(store.availableDebt(c) == 3300)
        #expect(store.isMissed(original, at: now, accountingAt: now))
        let payoff = WorkSession(commitmentID: c.id, eventID: nil, now: future)
        payoff.stop(at: future.addingTimeInterval(3300))
        store.context.insert(payoff); store.save()
        #expect(store.balance(c).remaining == 0)
        #expect(store.isMissed(original, at: now, accountingAt: now))
        #expect(store.completedSeconds(for: original) == 0)
    }
    @Test func testFullCoreLoopAndPartialReservations() throws {
        let container = try container(); let store = PlannerStore(context: container.mainContext)
        let event = addWork(store, start: .now.addingTimeInterval(-20000))
        let c = store.commitment(event.commitmentID)!
        let session = WorkSession(commitmentID: c.id, eventID: event.id, now: event.start)
        session.stop(at: event.start.addingTimeInterval(4800)); store.context.insert(session); store.save()
        XCTAssertEqual(store.availableDebt(c), 2400)
        let future = Date.now.addingTimeInterval(3600)
        XCTAssertTrue(store.scheduleDebt(c, start: future, seconds: 1200))
        XCTAssertEqual(store.availableDebt(c), 1200)
        XCTAssertTrue(store.scheduleDebt(c, start: future.addingTimeInterval(3600), seconds: 1200))
        XCTAssertEqual(store.availableDebt(c), 0)
        XCTAssertEqual(c.plannedSeconds, 7200)
        XCTAssertEqual(store.events.filter { $0.commitmentID == c.id }.count, 3)
        XCTAssertFalse(store.scheduleDebt(c, start: future.addingTimeInterval(7200), seconds: 1))
        let last = WorkSession(commitmentID: c.id, eventID: nil, now: future)
        last.stop(at: future.addingTimeInterval(2400)); store.context.insert(last); store.save()
        XCTAssertEqual(store.balance(c).completed, 7200)
        XCTAssertEqual(store.balance(c).remaining, 0)
        XCTAssertTrue(store.debts().isEmpty)
    }
    @Test func testDebtOverwritesOccupiedSlotAndRejectsPast() throws {
        let container = try container(); let store = PlannerStore(context: container.mainContext)
        let original = addWork(store, start: .now.addingTimeInterval(-10000))
        let c = store.commitment(original.commitmentID)!
        let future = Date.now.addingTimeInterval(10000)
        let busy = addWork(store, title: "Busy", start: future)
        busy.title = original.title; store.save()
        XCTAssertTrue(store.scheduleDebt(c, start: future, seconds: 1800))
        #expect(busy.start == future.addingTimeInterval(1800))
        #expect(store.commitment(busy.commitmentID) != nil)
        XCTAssertFalse(store.scheduleDebt(c, start: .now.addingTimeInterval(-1000), seconds: 1800))
    }
    @Test func testDifferentWorkOverlapsAndOnlySelectedBlockDrains() throws {
        let db = try container(); let store = PlannerStore(context: db.mainContext)
        let now = Date.now
        let scheduled = addWork(store, title: "Scheduled work", start: now, minutes: 60)
        let originalEnd = scheduled.end
        #expect(store.quickStart(title: "Internship", category: workCategory(store), at: now))
        let active = try #require(store.activeSession)
        let live = try #require(store.event(active.eventID))
        let later = now.addingTimeInterval(600)
        store.enforceScheduleBoundaries(at: later, actualNow: later, force: true)
        #expect(scheduled.start == now)
        #expect(scheduled.end == originalEnd)
        #expect(live.end == later)
        #expect(store.completedSeconds(for: scheduled, at: later) == 0)
        #expect(store.remainingSeconds(for: scheduled, at: later) == 3600)
        #expect(store.completedSeconds(for: live, at: later) == 600)
        let positions = EventLayout.positions(among: [scheduled, live])
        #expect(positions[scheduled.id]?.count == 2)
        #expect(positions[scheduled.id]?.index != positions[live.id]?.index)
    }

    @Test func testSameTitleDifferentCategoryIsNeverTrimmed() throws {
        let db = try container(); let store = PlannerStore(context: db.mainContext)
        let now = Date.now
        let scheduled = addWork(store, title: "Focus", start: now, minutes: 60)
        let other = Category(name: "Internship", colorHex: "CC66BB", tracksWork: true)
        store.context.insert(other); store.save()
        #expect(store.quickStart(title: "Focus", category: other, at: now))
        store.stop(at: now.addingTimeInterval(600))
        #expect(scheduled.start == now)
        #expect(scheduled.end == now.addingTimeInterval(3600))
        #expect(store.completedSeconds(for: scheduled) == 0)
    }

    @Test func testTimerBarTracksMatchingScheduledBlockInsteadOfOverlaying() throws {
        let db = try container(); let store = PlannerStore(context: db.mainContext)
        let now = Date.now
        let scheduled = addWork(store, title: "Deep work", start: now, minutes: 60)
        #expect(store.startTimer(title: "deep work", categoryID: nil, at: now, actualNow: now))
        #expect(store.activeSession?.eventID == scheduled.id)
        #expect(store.events.count == 1)
    }
    @Test func testBlankTimerDefaultsToScheduleThenDefaultCategory() throws {
        let db = try container(); let store = PlannerStore(context: db.mainContext)
        let now = Date.now
        #expect(store.startBlankTimer(categoryID: nil, at: now, actualNow: now) == .started)
        let adHoc = try #require(store.commitment(store.activeSession?.commitmentID))
        #expect(adHoc.title == store.defaultTimerCategory?.name)
        #expect(adHoc.categoryID == store.defaultTimerCategory?.id)
        store.stop(at: now.addingTimeInterval(60))

        let later = now.addingTimeInterval(120)
        let first = addWork(store, title: "Internship", start: later, minutes: 60)
        #expect(store.startBlankTimer(categoryID: nil, at: later, actualNow: later) == .started)
        #expect(store.activeSession?.eventID == first.id)
        store.stop(at: later.addingTimeInterval(60))

        _ = addWork(store, title: "Research", start: later, minutes: 60)
        let sessions = store.sessions.count
        #expect(store.startBlankTimer(categoryID: nil, at: later.addingTimeInterval(120), actualNow: later.addingTimeInterval(120)) == .chooseBlock)
        #expect(store.activeSession == nil)
        #expect(store.sessions.count == sessions)
    }
    @Test func testTypedEntryReusesItsLastCategoryAndRecentsAreDistinct() throws {
        let db = try container(); let store = PlannerStore(context: db.mainContext)
        let now = Date.now
        let reading = Category(name: "Reading", colorHex: "67A4A8", tracksWork: true, order: 99)
        store.context.insert(reading); store.save()
        #expect(store.startTimer(title: "Novel", categoryID: reading.id, at: now, actualNow: now))
        store.stop(at: now.addingTimeInterval(600))
        let later = now.addingTimeInterval(900)
        #expect(store.timerCategoryID(for: "novel", at: later, accountingAt: later) == reading.id)
        #expect(store.startTimer(title: "Novel", categoryID: nil, at: later, actualNow: later))
        #expect(store.commitment(store.activeSession?.commitmentID)?.categoryID == reading.id)
        store.stop(at: later.addingTimeInterval(600))
        #expect(store.recentTimerEntries().filter { $0.title == "Novel" }.count == 1)
        #expect(store.timerCategoryID(for: "Something new") == store.defaultTimerCategory?.id)
    }
    @Test func testSwitchingFromRunningEntryToScheduledBlock() throws {
        let db = try container(); let store = PlannerStore(context: db.mainContext)
        let now = Date.now
        let scheduled = addWork(store, title: "Focus", start: now, minutes: 60)
        #expect(store.quickStart(title: "Email", category: workCategory(store), at: now, actualNow: now))
        let email = try #require(store.activeSession)
        let switchTime = now.addingTimeInterval(300)
        let block = try #require(store.candidates(at: switchTime, accountingAt: switchTime).first { $0.event?.id == scheduled.id })
        #expect(store.switchTo(block, at: switchTime, actualNow: switchTime))
        #expect(email.endedAt != nil)
        #expect(store.activeSession?.eventID == scheduled.id)
    }
    @Test func testAmbiguousTimerRequiresExplicitSelection() throws {
        let db = try container(); let store = PlannerStore(context: db.mainContext)
        let now = Date.now
        let first = addWork(store, title: "Internship", start: now, minutes: 60)
        let second = addWork(store, title: "Research", start: now, minutes: 60)
        #expect(store.candidates(at: now).count == 2)
        #expect(!store.startTopCandidate(at: now))
        #expect(store.activeSession == nil)
        store.errorMessage = nil
        let selected = try #require(store.candidates(at: now).first { $0.event?.id == second.id })
        store.start(selected, at: now)
        let later = now.addingTimeInterval(600)
        #expect(store.activeSession?.eventID == second.id)
        #expect(store.completedSeconds(for: first, at: later) == 0)
        #expect(store.completedSeconds(for: second, at: later) == 600)
    }

    @Test func testDebtPlacementPreservesDifferentNamedWork() throws {
        let db = try container(); let store = PlannerStore(context: db.mainContext)
        let original = addWork(store, title: "Internship", start: .now.addingTimeInterval(-10000))
        let commitment = try #require(store.commitment(original.commitmentID))
        let future = Date.now.addingTimeInterval(10000)
        let scheduled = addWork(store, title: "Research", start: future)
        #expect(store.scheduleDebt(commitment, start: future, seconds: 1800))
        #expect(scheduled.start == future)
        #expect(scheduled.duration == 7200)
        #expect(store.completedSeconds(for: scheduled) == 0)
    }

    @Test func testTimerOnlyOneAndPriority() throws {
        let container = try container(); let store = PlannerStore(context: container.mainContext)
        let now = Date.now
        let current = addWork(store, title: "Now", start: now.addingTimeInterval(-1800))
        _ = addWork(store, title: "Later", start: now.addingTimeInterval(7200))
        let candidates = store.candidates(at: now)
        XCTAssertEqual(candidates.first?.event?.id, current.id)
        XCTAssertEqual(candidates.first?.rank, 0)
        XCTAssertEqual(candidates.count, 1)
        store.start(candidates[0], at: now); store.start(candidates[0], at: now)
        XCTAssertEqual(store.sessions.filter { $0.endedAt == nil }.count, 1)
        XCTAssertEqual(store.events.count, 2)
        store.pauseResume(at: now); XCTAssertTrue(store.activeSession!.isPaused)
        store.stop(); XCTAssertNil(store.activeSession)
    }
    @Test func testTimerCanOnlyRunInsideItsScheduledBlock() throws {
        let container = try container(); let store = PlannerStore(context: container.mainContext)
        let now = Date.now
        let expired = addWork(store, title: "Expired", start: now.addingTimeInterval(-7200), minutes: 60)
        let future = addWork(store, title: "Future", start: now.addingTimeInterval(3600), minutes: 60)
        let current = addWork(store, title: "Current", start: now.addingTimeInterval(-1800), minutes: 60)

        let candidates = store.candidates(at: now)
        XCTAssertEqual(candidates.count, 1)
        XCTAssertEqual(candidates[0].event?.id, current.id)
        let expiredCommitment = store.commitment(expired.commitmentID)!
        let forged = TimerCandidate(commitment: expiredCommitment, event: expired, rank: 0, distance: 0, detail: "")
        store.start(forged, at: now)
        XCTAssertNil(store.activeSession)
        XCTAssertEqual(store.candidates(at: now).first?.event?.id, current.id)
        XCTAssertFalse(store.candidates(at: now).contains { $0.event?.id == future.id })
    }
    @Test func testRunningTimerOverwritesNextBlockAndPaysDebt() throws {
        let db = try container(); let store = PlannerStore(context: db.mainContext)
        let now = Date.now
        let event = addWork(store, title: "Keep working", start: now.addingTimeInterval(-1800), minutes: 60)
        let plannedEnd = event.end
        let next = addWork(store, title: "Displaced", start: plannedEnd, minutes: 60)
        next.title = event.title; store.save()
        let nextEnd = next.end
        let commitment = try #require(store.commitment(event.commitmentID))
        let nextCommitment = try #require(store.commitment(next.commitmentID))
        store.start(try #require(store.candidates(at: now).first { $0.event?.id == event.id }), at: now)
        let sessionID = store.activeSession?.id
        let later = plannedEnd.addingTimeInterval(1800)
        store.enforceScheduleBoundaries(at: later)
        #expect(store.activeSession?.id == sessionID)
        #expect(event.end == later)
        #expect(next.start == later)
        #expect(next.end == nextEnd)
        #expect(commitment.plannedSeconds == 3600)
        #expect(store.balance(commitment, at: later).remaining == 0)
        #expect(store.balance(commitment, at: later).completed == 3600)
        #expect(store.availableDebt(nextCommitment, at: later) == 1800)
        // Fully consume the following block. Its budget survives as debt.
        store.enforceScheduleBoundaries(at: nextEnd.addingTimeInterval(60))
        #expect(store.event(next.id) == nil)
        #expect(store.commitment(nextCommitment.id) != nil)
        #expect(store.activeSession?.id == sessionID)
        #expect(store.balance(commitment, at: nextEnd.addingTimeInterval(60)).extra == 1860)
        store.stop(at: nextEnd.addingTimeInterval(90))
        #expect(store.activeSession == nil)
        #expect(event.end == nextEnd.addingTimeInterval(90))
        #expect(store.sessions.first?.duration(at: nextEnd.addingTimeInterval(999)) == 5490)
    }
    @Test func testPauseEndsOverrunWithoutConsumingMoreCalendarTime() throws {
        let db = try container(); let store = PlannerStore(context: db.mainContext)
        let now = Date.now
        let event = addWork(store, start: now.addingTimeInterval(-600), minutes: 20)
        let next = addWork(store, title: "Next", start: event.end, minutes: 60)
        next.title = event.title; store.save()
        store.start(try #require(store.candidates(at: now).first), at: now)
        let pauseTime = event.end.addingTimeInterval(120)
        store.pauseResume(at: pauseTime)
        #expect(store.activeSession?.isPaused == true)
        #expect(event.end == pauseTime)
        #expect(next.start == pauseTime)
        store.enforceScheduleBoundaries(at: pauseTime.addingTimeInterval(300))
        #expect(event.end == pauseTime)
        #expect(next.start == pauseTime)
        #expect(store.sessions.first?.duration(at: pauseTime.addingTimeInterval(999)) == 720)
    }
    @Test func testOverrunUsesSessionProjectAndAcceleratedPhysicalTime() throws {
        let db = try container(); let store = PlannerStore(context: db.mainContext)
        let now = Date.now
        let scheduleNow = now.addingTimeInterval(86400)
        let event = addWork(store, start: scheduleNow, minutes: 15)
        let next = addWork(store, title: "Next", start: event.end, minutes: 60)
        next.title = event.title; store.save()
        let session = WorkSession(commitmentID: event.commitmentID!, eventID: event.id, now: now, timeScale: 60)
        store.context.insert(session); store.save()
        let other = try #require(store.createProject(name: "Other", colorHex: "548FD0"))
        store.selectProject(other)
        let untouched = addWork(store, start: scheduleNow, minutes: 60)
        store.enforceScheduleBoundaries(at: scheduleNow.addingTimeInterval(1200), actualNow: now.addingTimeInterval(20))
        #expect(store.activeSession?.id == session.id)
        #expect(event.end == scheduleNow.addingTimeInterval(1200))
        #expect(next.start == event.end)
        #expect(untouched.start == scheduleNow)
        #expect(store.sessionDuration(session, at: now.addingTimeInterval(20)) == 1200)
    }
    @Test func testQuickStartOnlyOverwritesElapsedTimeAndPauseFreezesIt() throws {
        let db = try container(); let store = PlannerStore(context: db.mainContext)
        let now = Date.now
        let scheduled = addWork(store, title: "Scheduled", start: now, minutes: 60)
        #expect(store.quickStart(title: "Scheduled", category: workCategory(store), at: now))
        let active = try #require(store.activeSession)
        let event = try #require(store.event(active.eventID))
        let pauseTime = now.addingTimeInterval(60)
        store.pauseResume(at: pauseTime)
        #expect(event.end == pauseTime)
        #expect(scheduled.start == pauseTime)
        #expect(scheduled.end == now.addingTimeInterval(3600))
        store.enforceScheduleBoundaries(at: now.addingTimeInterval(1800))
        #expect(event.end == pauseTime)
        #expect(scheduled.start == pauseTime)
        #expect(store.sessionDuration(active, at: now.addingTimeInterval(1800)) == 60)
    }
    @Test func testDailyResetDoesNotSkipRunningTaskDebt() throws {
        let db = try container(); let store = PlannerStore(context: db.mainContext)
        let midnight = CalendarMath.calendar.startOfDay(for: .now)
        let event = addWork(store, start: midnight.addingTimeInterval(-3600), minutes: 30)
        let commitment = try #require(store.commitment(event.commitmentID))
        let start = event.end.addingTimeInterval(-60)
        store.start(try #require(store.candidates(at: start).first), at: start)
        store.settings?.resetsDebtDaily = true
        store.applyDailyDebtReset(at: midnight)
        #expect(commitment.skippedSeconds == 0)
        #expect(store.activeSession != nil)
    }
    @Test func testReopeningRunningTimerExtendsPastEnd() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("overrun-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("test.store")
        let now = Date.now
        var sessionID: UUID?
        do {
            let db = try container(url: url); let store = PlannerStore(context: db.mainContext)
            let event = addWork(store, start: now.addingTimeInterval(-3600), minutes: 30)
            _ = addWork(store, title: "Next", start: event.end, minutes: 120)
            let session = WorkSession(commitmentID: event.commitmentID!, eventID: event.id, now: event.start)
            sessionID = session.id
            store.context.insert(session); store.save()
        }
        let db = try container(url: url); let store = PlannerStore(context: db.mainContext)
        let active = try #require(store.activeSession)
        #expect(active.id == sessionID)
        let event = try #require(store.event(active.eventID))
        #expect(event.end >= now)
        #expect(store.sessionDuration(active) >= 3600)
        #expect(store.events.first { $0.title == "Next" }?.start == now.addingTimeInterval(-1800))
    }
    @Test func testPausedSessionCannotResumeAfterBlockEnd() throws {
        let container = try container(); let store = PlannerStore(context: container.mainContext)
        let now = Date.now
        let event = addWork(store, title: "Pause boundary", start: now.addingTimeInterval(-600), minutes: 30)
        let candidate = store.candidates(at: now).first { $0.event?.id == event.id }!
        store.start(candidate, at: now)
        store.pauseResume(at: now.addingTimeInterval(60))
        XCTAssertTrue(store.activeSession!.isPaused)
        store.pauseResume(at: event.end)
        XCTAssertNil(store.activeSession)
        XCTAssertEqual(store.sessions.last?.endedAt, event.end)
    }
    @Test func testOutOfWindowLegacySessionIsRemovedFromActiveTimer() throws {
        let container = try container(); let store = PlannerStore(context: container.mainContext)
        let now = Date.now
        let future = addWork(store, title: "Future legacy", start: now.addingTimeInterval(3600), minutes: 60)
        let commitment = store.commitment(future.commitmentID)!
        let session = WorkSession(commitmentID: commitment.id, eventID: future.id, now: now.addingTimeInterval(-300))
        session.pause(at: now.addingTimeInterval(-60))
        store.context.insert(session); store.save()
        store.enforceScheduleBoundaries(at: now)
        XCTAssertNil(store.activeSession)
        XCTAssertNotNil(store.sessions.last?.endedAt)
    }
    @Test func testDeveloperPreviewDebtRewindsWithItsClock() throws {
        let defaults = UserDefaults.standard
        let previousMode = defaults.bool(forKey: "developerMode")
        defer { defaults.set(previousMode, forKey: "developerMode") }
        defaults.set(true, forKey: "developerMode")

        let container = try container(); let store = PlannerStore(context: container.mainContext)
        let now = Date.now
        let event = addWork(store, title: "Preview debt", start: now.addingTimeInterval(1800), minutes: 60)
        let commitment = store.commitment(event.commitmentID)!
        commitment.releasedToDebt = true

        XCTAssertTrue(store.isDebt(commitment, at: event.end.addingTimeInterval(1)))
        XCTAssertFalse(store.isDebt(commitment, at: now))
    }
    @Test func testDailyDebtResetSkipsPriorDayUnreservedDebt() throws {
        let container = try container(); let store = PlannerStore(context: container.mainContext)
        let yesterday = CalendarMath.day(-1, from: CalendarMath.calendar.startOfDay(for: .now))
        let event = addWork(store, title: "Yesterday", start: yesterday, minutes: 60)
        let commitment = store.commitment(event.commitmentID)!
        commitment.createdAt = yesterday
        XCTAssertEqual(store.availableDebt(commitment), 3600, accuracy: 1)
        store.setResetsDebtDaily(true)
        XCTAssertEqual(commitment.skippedSeconds, 3600, accuracy: 1)
        XCTAssertTrue(store.debts().isEmpty)
    }
    @Test func testNewlyAddedPastWorkSurvivesUntilNextDailyReset() throws {
        let container = try container(); let store = PlannerStore(context: container.mainContext)
        let now = Date.now
        let event = addWork(store, title: "Imported past work", start: CalendarMath.day(-2, from: now), minutes: 60)
        let commitment = store.commitment(event.commitmentID)!
        store.setResetsDebtDaily(true)
        store.applyDailyDebtReset(at: now)
        #expect(commitment.skippedSeconds == 0)
        #expect(store.debts(at: now).contains { $0.id == commitment.id })
        #expect(store.completedSeconds(for: event, at: now) == 0)
        store.applyDailyDebtReset(at: CalendarMath.day(1, from: now))
        #expect(commitment.skippedSeconds == 3600)
        #expect(store.completedSeconds(for: event, at: now) == 0)
    }
    @Test func testBlockTrackingAlwaysFollowsCategory() throws {
        let container = try container(); let store = PlannerStore(context: container.mainContext)
        let category = workCategory(store)
        let start = Date.now.addingTimeInterval(-1800)
        var draft = EventDraft(start: start, categoryID: category.id)
        draft.title = "Tracked by category"
        XCTAssertTrue(store.saveEvent(draft))
        let event = store.events.first { $0.title == draft.title }!
        XCTAssertTrue(store.tracksTime(event))
        XCTAssertNotNil(event.commitmentID)

        category.tracksWork = false
        var edit = EventDraft(start: event.start, categoryID: category.id, event: event)
        edit.title = "Now calendar only"
        edit.tracksTime = true // A stale draft flag can't override the category.
        XCTAssertTrue(store.saveEvent(edit))
        XCTAssertFalse(store.tracksTime(event))

        category.tracksWork = true
        edit = EventDraft(start: event.start, categoryID: category.id, event: event)
        XCTAssertTrue(store.saveEvent(edit))
        XCTAssertTrue(store.tracksTime(event))
        XCTAssertNotNil(event.commitmentID)

        category.tracksWork = false
        draft.title = "Calendar only"
        draft.tracksTime = true // New blocks use the category, even with a stale draft flag.
        XCTAssertTrue(store.saveEvent(draft))
        let calendarEvent = store.events.first { $0.title == draft.title }!
        XCTAssertFalse(store.tracksTime(calendarEvent))
        XCTAssertNil(calendarEvent.commitmentID)

        draft.categoryID = nil
        draft.title = "Uncategorized"
        XCTAssertTrue(store.saveEvent(draft))
        XCTAssertFalse(store.tracksTime(store.events.first { $0.title == draft.title }!))
    }
    @Test func testWorkingABlockCountsItsOwnTimeAndLeavesDebtAlone() throws {
        let container = try container(); let store = PlannerStore(context: container.mainContext)
        let now = Date.now
        // Today's case: a 1h Internship block got pushed to a 35m slot, leaving 11m in Time Debt.
        let block = addWork(store, title: "Internship", start: now.addingTimeInterval(-360), minutes: 60)
        let c = try #require(store.commitment(block.commitmentID))
        store.move(block, start: now.addingTimeInterval(-360), duration: 2100)
        block.isRescheduled = true; c.releasedToDebt = true; c.skippedSeconds = 3600 - 2100 - 660
        c.plannedSeconds = 3600; store.save()
        XCTAssertEqual(store.debtCountdown(c, at: now), 660, accuracy: 1)
        store.start(TimerCandidate(commitment: c, event: block, rank: 0, distance: 0, detail: ""), at: now, actualNow: now)
        let session = try #require(store.activeSession)
        XCTAssertEqual(store.timerRemaining(for: session, at: now), 2100, accuracy: 1)
        XCTAssertEqual(store.debtCountdown(c, at: now.addingTimeInterval(60)), 660, accuracy: 1)
        #expect(store.activeDebtPaymentEventID == nil)
        store.stop(at: now.addingTimeInterval(60))
        // Paying the debt directly counts down just the debt.
        #expect(store.startDebt(c, at: now.addingTimeInterval(60), actualNow: now.addingTimeInterval(60)))
        let payment = try #require(store.activeSession)
        XCTAssertEqual(store.timerRemaining(for: payment, at: now.addingTimeInterval(60)), 660, accuracy: 1)
    }
    @Test func testCorrectingABlockDoesNotReviveDismissedDebt() throws {
        let container = try container(); let store = PlannerStore(context: container.mainContext)
        let now = Date.now
        // Today's case: a 1h commitment squeezed into a 35m block, the other 25m dismissed from Time Debt.
        let block = addWork(store, title: "Internship", start: now.addingTimeInterval(-1020), minutes: 35)
        let c = try #require(store.commitment(block.commitmentID))
        block.isRescheduled = true; c.releasedToDebt = true; c.plannedSeconds = 3600; c.skippedSeconds = 1500
        store.save()
        #expect(store.debts(at: now).isEmpty)
        // "Up to now": record the 17 minutes worked so far.
        #expect(store.setRecordedWork(for: block, seconds: 1020))
        XCTAssertEqual(c.skippedSeconds, 1500, accuracy: 1)
        #expect(store.debts(at: now).isEmpty)
        XCTAssertEqual(store.balance(c).remaining, 1080, accuracy: 1)
    }
    @Test func testStretchingAFinishedQuickStartDoesNotMarkItMissed() throws {
        let container = try container(); let store = PlannerStore(context: container.mainContext)
        let start = Date.now.addingTimeInterval(-3600)
        #expect(store.quickStart(title: "Internship", category: workCategory(store), at: start, actualNow: start))
        store.stop(at: start.addingTimeInterval(1200))
        let block = try #require(store.events.first { $0.isAdHoc == true })
        // Worked 20 minutes against a 15-minute Quick Start budget, then the block got dragged 10 minutes longer.
        store.move(block, start: block.start, duration: block.duration + 600)
        #expect(!store.isMissed(block, at: .now, accountingAt: .now))
        #expect(store.remainingSeconds(for: block) == 0)
    }
    @Test func testDismissingPushedDebtKeepsTheRestOfTheBlockWorkable() throws {
        let container = try container(); let store = PlannerStore(context: container.mainContext)
        let now = Date.now
        // A one-hour block starting in 5 minutes; Quick Start matching work that runs 20 minutes
        // and pushes the block's first 15 minutes into Time Debt.
        let block = addWork(store, title: "Internship", start: now.addingTimeInterval(300), minutes: 60)
        let c = try #require(store.commitment(block.commitmentID))
        #expect(store.quickStart(title: "Internship", category: workCategory(store), at: now, actualNow: now))
        store.enforceScheduleBoundaries(at: now.addingTimeInterval(1200), actualNow: now.addingTimeInterval(1200), force: true)
        store.stop(at: now.addingTimeInterval(1200))
        #expect(block.start == now.addingTimeInterval(1200))
        XCTAssertEqual(store.debtCountdown(c, at: now), 900, accuracy: 1)

        store.dismissDebt(c, at: now)
        XCTAssertEqual(c.skippedSeconds, 900, accuracy: 1)
        XCTAssertEqual(store.remainingSeconds(for: block, at: now), 2700, accuracy: 1)
        #expect(!store.debts(at: now).contains { $0.id == c.id })

        // An accidental full skip can be reopened from the block itself, or undone.
        store.skip(c)
        #expect(store.balance(c).remaining <= 0.5)
        store.restoreSkippedTime(for: block)
        XCTAssertEqual(c.skippedSeconds, 900, accuracy: 1)
        store.skip(c)
        store.undoLastChange()
        XCTAssertEqual(store.balance(c).remaining, 2700, accuracy: 1)

        // Put Back restores a chosen amount, never more than was skipped.
        store.restoreSkippedTime(c, seconds: 600)
        XCTAssertEqual(c.skippedSeconds, 300, accuracy: 1)
        store.restoreSkippedTime(c, seconds: 99999)
        #expect(c.skippedSeconds == 0)
        XCTAssertEqual(store.balance(c).remaining, 3600, accuracy: 1)
    }
    @Test func testResizePreservesRecordedBudgetAndSkipIsExplicit() throws {
        let container = try container(); let store = PlannerStore(context: container.mainContext)
        let event = addWork(store, start: .now.addingTimeInterval(-10000))
        let c = store.commitment(event.commitmentID)!
        let session = WorkSession(commitmentID: c.id, eventID: event.id, now: event.start)
        session.stop(at: event.start.addingTimeInterval(4800)); store.context.insert(session); store.save()
        store.move(event, start: event.start, duration: 3600)
        XCTAssertEqual(c.plannedSeconds, 7200)
        store.skip(c)
        XCTAssertEqual(c.skippedSeconds, 2400)
        XCTAssertEqual(store.balance(c).completed, 4800)
        XCTAssertEqual(store.balance(c).remaining, 0)
    }
    @Test func testRecurrenceIsIdempotentAndDeletedOccurrenceStaysDeleted() throws {
        let container = try container(); let store = PlannerStore(context: container.mainContext)
        let start = CalendarMath.date(on: .now, minute: 540)
        var draft = EventDraft(start: start, categoryID: workCategory(store).id)
        draft.title = "Repeat"; draft.tracksTime = true; draft.repeatFrequency = "Weekly"; draft.repeatUntil = CalendarMath.day(21, from: start)
        XCTAssertTrue(store.saveEvent(draft)); XCTAssertEqual(store.events.count, 4)
        XCTAssertEqual(Set(store.events.compactMap(\.commitmentID)).count, 4)
        store.delete(store.events[1]); store.materialize(through: CalendarMath.day(60, from: start))
        XCTAssertEqual(store.events.count, 3)
        store.materialize(through: CalendarMath.day(60, from: start)); XCTAssertEqual(store.events.count, 3)
    }
    @Test func testCategoryColorOverridesOldBlockColorsAndSurvivesDeletion() throws {
        let container = try container(); let store = PlannerStore(context: container.mainContext)
        let event = addWork(store, start: .now)
        let category = workCategory(store)
        let commitment = store.commitment(event.commitmentID)!
        event.colorOverride = "FF0000"
        category.colorHex = "67A4A8"
        XCTAssertEqual(store.color(event).hex, "67A4A8")
        XCTAssertEqual(store.commitmentColor(commitment), "67A4A8")
        category.colorHex = "9275C6"
        XCTAssertEqual(store.color(event).hex, "9275C6")
        XCTAssertEqual(store.commitmentColor(commitment), "9275C6")
        store.deleteCategory(category)
        XCTAssertEqual(store.color(event).hex, "9275C6")
        XCTAssertEqual(store.commitmentColor(commitment), "9275C6")
    }
    @Test func testCategoryDeletionPreservesWorkAndColor() throws {
        let container = try container(); let store = PlannerStore(context: container.mainContext)
        let event = addWork(store, start: .now)
        let id = event.commitmentID
        let c = store.category(event.categoryID)!
        let color = c.colorHex
        store.deleteCategory(c)
        XCTAssertNil(event.categoryID); XCTAssertEqual(event.colorOverride, color)
        XCTAssertEqual(event.commitmentID, id); XCTAssertNotNil(store.commitment(id))
    }
    @Test func testCompletedSegmentReleasesItsReservation() throws {
        let container = try container(); let store = PlannerStore(context: container.mainContext)
        let original = addWork(store, start: .now.addingTimeInterval(-10000))
        let c = store.commitment(original.commitmentID)!
        let future = Date.now.addingTimeInterval(10000)
        XCTAssertTrue(store.scheduleDebt(c, start: future, seconds: 3600))
        let segment = store.events.first { $0.isRescheduled }!
        let session = WorkSession(commitmentID: c.id, eventID: segment.id, now: .now.addingTimeInterval(-1800))
        session.stop(at: session.startedAt.addingTimeInterval(1800)); store.context.insert(session); store.save()
        XCTAssertEqual(store.reserved(c), 1800)
        XCTAssertEqual(store.availableDebt(c), 3600)
    }
    @Test func testDeletingAllCategoriesDoesNotReseed() throws {
        let container = try container(); let store = PlannerStore(context: container.mainContext)
        for category in store.categories { store.deleteCategory(category) }
        let reloaded = PlannerStore(context: container.mainContext)
        XCTAssertTrue(reloaded.categories.isEmpty)
    }
    @Test func testExistingEventCanBecomeRecurring() throws {
        let container = try container(); let store = PlannerStore(context: container.mainContext)
        let event = addWork(store, start: .now)
        var draft = EventDraft(start: event.start, categoryID: event.categoryID, event: event)
        draft.repeatFrequency = "Weekly"; draft.repeatUntil = CalendarMath.day(14, from: event.start)
        XCTAssertTrue(store.saveEvent(draft))
        XCTAssertEqual(store.events.count, 3)
        XCTAssertNotNil(event.recurrenceID)
    }
    @Test func testOverlapLanesRemainSelectable() {
        let now = Date.now
        let a = ScheduleEvent(title: "A", start: now, end: now.addingTimeInterval(3600))
        let b = ScheduleEvent(title: "B", start: now.addingTimeInterval(1800), end: now.addingTimeInterval(5400))
        let c = ScheduleEvent(title: "C", start: now.addingTimeInterval(5400), end: now.addingTimeInterval(7200))
        XCTAssertEqual(EventLayout.position(a, among: [a, b, c]).count, 2)
        XCTAssertEqual(EventLayout.position(b, among: [a, b, c]).index, 1)
        XCTAssertEqual(EventLayout.position(c, among: [a, b, c]).count, 1)
    }
    @Test func testDenseOverlapLayoutKeepsEveryBlockSelectable() {
        let start = Date(timeIntervalSince1970: 100000)
        let events = (0..<120).map { index in
            ScheduleEvent(title: "Block \(index)",
                          start: start.addingTimeInterval(Double(index * 60)),
                          end: start.addingTimeInterval(Double(index * 60 + 900)))
        }
        let positions = EventLayout.positions(among: events.reversed())
        #expect(positions.count == events.count)
        for event in events {
            let lane = positions[event.id]!
            #expect(lane.index >= 0 && lane.index < lane.count)
            for other in events where event.id != other.id && event.start < other.end && other.start < event.end {
                #expect(lane.index != positions[other.id]!.index)
                #expect(lane.count == positions[other.id]!.count)
            }
        }
        #expect(EventLayout.positions(among: []).isEmpty)
    }
    @Test func testDiskPersistenceAndPausedSessionRecovery() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("commit-test-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("test.store")
        var id: UUID!
        var sourceStart: Date!, sourceEnd: Date!
        do {
            let container = try container(url: url); let store = PlannerStore(context: container.mainContext)
            let event = addWork(store, start: .now)
            id = event.commitmentID
            sourceStart = event.start; sourceEnd = event.end
            let session = WorkSession(commitmentID: id, eventID: event.id, now: Date(timeIntervalSince1970: 100000))
            session.pause(at: Date(timeIntervalSince1970: 101200)); store.context.insert(session)
            XCTAssertTrue(store.save())
        }
        do {
            let reopened = try container(url: url); let store = PlannerStore(context: reopened.mainContext)
            XCTAssertEqual(store.events.count, 1)
            XCTAssertEqual(store.activeSession?.commitmentID, id)
            XCTAssertTrue(store.activeSession!.isPaused)
            XCTAssertEqual(store.activeSession!.duration(at: .now), 1200)
            XCTAssertEqual(store.balance(store.commitment(id)!).remaining, 6000)
            let origin = store.debtOrigin(store.commitment(id)!)
            XCTAssertFalse(origin.estimated)
            XCTAssertEqual(origin.start, sourceStart)
            XCTAssertEqual(origin.end, sourceEnd)
            store.activeSession!.resume(at: Date.now.addingTimeInterval(-90)); store.save()
        }
        do {
            let reopened = try container(url: url); let store = PlannerStore(context: reopened.mainContext)
            XCTAssertFalse(store.activeSession!.isPaused)
            XCTAssertGreaterThanOrEqual(store.activeSession!.duration(at: .now), 1290)
        }
    }
}

private func XCTAssertEqual<T: Equatable>(_ lhs: T, _ rhs: T) { #expect(lhs == rhs) }
private func XCTAssertEqual(_ lhs: Double, _ rhs: Double, accuracy: Double) { #expect(abs(lhs - rhs) <= accuracy) }
private func XCTAssertGreaterThanOrEqual(_ lhs: Double, _ rhs: Double) { #expect(lhs >= rhs) }
private func XCTAssertTrue(_ value: Bool) { #expect(value) }
private func XCTAssertFalse(_ value: Bool) { #expect(!value) }
private func XCTAssertNil<T>(_ value: T?) { #expect(value == nil) }
private func XCTAssertNotNil<T>(_ value: T?) { #expect(value != nil) }
