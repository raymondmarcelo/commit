import Foundation
import SwiftData
import Testing
@testable import Commit

struct FocusAnalyticsTests {
    private let origin = Date(timeIntervalSince1970: 1_700_000_000)
    private func interval(_ start: Double, _ end: Double) -> FocusInterval {
        FocusInterval(start: origin.addingTimeInterval(start), end: origin.addingTimeInterval(end))
    }
    @Test func threeMinuteBreakJoinsTenAndFortyMinutes() {
        let stats = FocusAnalytics(intervals: [interval(0, 600), interval(780, 3180)])
        #expect(stats.runs.count == 1)
        #expect(stats.runs.first?.seconds == 3000)
        #expect(stats.worked(in: DateInterval(start: origin, duration: 4000)) == 3000)
    }
    @Test func longerBreakSplitsAndShortWorkStillCounts() {
        let stats = FocusAnalytics(intervals: [interval(0, 60), interval(241, 841)])
        #expect(stats.runs.count == 2)
        #expect(stats.runs.map(\.seconds) == [60, 600])
    }
    @Test func overlappingRecordsDoNotDoubleCount() {
        let stats = FocusAnalytics(intervals: [interval(100, 600), interval(0, 300), interval(600, 900)])
        #expect(stats.runs.count == 1)
        #expect(stats.runs.first?.seconds == 900)
    }
    @Test func pendingRunWaitsForResumeWindowAndPeriodUsesStart() {
        let stats = FocusAnalytics(intervals: [interval(0, 600)])
        let period = DateInterval(start: origin, duration: 500)
        #expect(stats.settledRuns(in: period, at: origin.addingTimeInterval(780)).isEmpty)
        #expect(stats.settledRuns(in: period, at: origin.addingTimeInterval(781)).count == 1)
        #expect(stats.worked(in: DateInterval(start: origin.addingTimeInterval(300), duration: 600)) == 300)
    }
    @Test func pauseHistorySplitsLongBreaksWithinOneTimer() {
        let session = WorkSession(commitmentID: UUID(), eventID: nil, now: origin)
        session.pause(at: origin.addingTimeInterval(600))
        session.resume(at: origin.addingTimeInterval(780))
        session.pause(at: origin.addingTimeInterval(3180))
        session.resume(at: origin.addingTimeInterval(3540))
        session.stop(at: origin.addingTimeInterval(4140))
        let stats = FocusAnalytics(intervals: session.focusIntervals(at: origin.addingTimeInterval(5000)))
        #expect(stats.runs.map(\.seconds) == [3000, 600])
        #expect(session.duration(at: origin.addingTimeInterval(5000)) == 3600)
    }
    @Test func manualAcceleratedAndAmbiguousLegacyRecordsAreExcluded() {
        let session = WorkSession(commitmentID: UUID(), eventID: nil, now: origin)
        session.stop(at: origin.addingTimeInterval(600))
        session.isManual = true
        #expect(session.focusIntervals(at: origin.addingTimeInterval(1000)).isEmpty)
        session.isManual = false; session.timeScale = 60
        #expect(session.focusIntervals(at: origin.addingTimeInterval(1000)).isEmpty)
        session.timeScale = 1; session.focusSegmentsData = nil
        #expect(session.focusIntervals(at: origin.addingTimeInterval(1000)).count == 1)
        session.accumulatedSeconds = 300
        #expect(session.focusIntervals(at: origin.addingTimeInterval(1000)).isEmpty)
    }
    @MainActor @Test func pauseIntervalsSurviveDiskReopen() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("focus-\(UUID()).store")
        defer {
            for suffix in ["", "-shm", "-wal"] { try? FileManager.default.removeItem(atPath: url.path + suffix) }
        }
        let schema = Schema([WorkSession.self])
        let config = ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)
        func write() throws {
            let container = try ModelContainer(for: schema, configurations: [config])
            let session = WorkSession(commitmentID: UUID(), eventID: nil, now: origin)
            container.mainContext.insert(session)
            session.pause(at: origin.addingTimeInterval(600))
            session.resume(at: origin.addingTimeInterval(780))
            session.stop(at: origin.addingTimeInterval(3180))
            try container.mainContext.save()
        }
        try write()
        let reopened = try ModelContainer(for: schema, configurations: [config])
        let session = try #require(reopened.mainContext.fetch(FetchDescriptor<WorkSession>()).first)
        #expect(FocusAnalytics(intervals: session.focusIntervals(at: origin.addingTimeInterval(4000))).runs.first?.seconds == 3000)
    }
}
