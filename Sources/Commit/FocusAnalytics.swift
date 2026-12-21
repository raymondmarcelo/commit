import Foundation

struct FocusInterval: Codable, Equatable {
    let start: Date
    let end: Date
    var seconds: Double { max(0, end.timeIntervalSince(start)) }
}

struct FocusRun {
    var start: Date
    var end: Date
    var seconds: Double
}

struct FocusAnalytics {
    static let breakAllowance: TimeInterval = 180
    let intervals: [FocusInterval]

    // Union overlapping intervals before grouping so imported/duplicate records cannot inflate time.
    var mergedIntervals: [FocusInterval] {
        var result: [FocusInterval] = []
        for interval in intervals.filter({ $0.seconds > 0 }).sorted(by: { $0.start < $1.start }) {
            if let last = result.last, interval.start <= last.end {
                result[result.count - 1] = FocusInterval(start: last.start, end: max(last.end, interval.end))
            } else { result.append(interval) }
        }
        return result
    }
    var runs: [FocusRun] {
        var result: [FocusRun] = []
        for interval in mergedIntervals {
            if let last = result.last, interval.start.timeIntervalSince(last.end) <= Self.breakAllowance {
                result[result.count - 1].end = interval.end
                result[result.count - 1].seconds += interval.seconds
            } else {
                result.append(FocusRun(start: interval.start, end: interval.end, seconds: interval.seconds))
            }
        }
        return result
    }
    // A run belongs to the period in which it starts. Allow the full short-break window to resume.
    func settledRuns(in period: DateInterval, at now: Date) -> [FocusRun] {
        runs.filter { $0.start >= period.start && $0.start < period.end && now.timeIntervalSince($0.end) > Self.breakAllowance }
    }
    func worked(in period: DateInterval) -> Double {
        mergedIntervals.reduce(0) { $0 + max(0, min($1.end, period.end).timeIntervalSince(max($1.start, period.start))) }
    }
}

extension WorkSession {
    func focusIntervals(at now: Date) -> [FocusInterval] {
        guard isManual != true, (timeScale ?? 1) == 1 else { return [] }
        if let data = focusSegmentsData,
           var intervals = try? JSONDecoder().decode([FocusInterval].self, from: data) {
            if let start = segmentStartedAt { intervals.append(FocusInterval(start: start, end: endedAt ?? now)) }
            return intervals.compactMap {
                let end = min($0.end, now)
                return end > $0.start ? FocusInterval(start: $0.start, end: end) : nil
            }
        }
        // Legacy records with pauses have no interval history. Only use provably continuous records.
        let end = endedAt ?? pausedAt ?? now
        guard abs(duration(at: now) - end.timeIntervalSince(startedAt)) < 0.5 else { return [] }
        return end > startedAt ? [FocusInterval(start: startedAt, end: end)] : []
    }
}

struct CompletedFocusBlock: Identifiable {
    let id: UUID
    let title: String
    let category: String
    let start: Date
    let recordedSeconds: Double
    let intervals: [FocusInterval]
}

extension PlannerStore {
    /// Read-only analytics eligibility. Never changes completion or accounting state.
    func completedFocusBlocks(at now: Date) -> [CompletedFocusBlock] {
        currentEvents.compactMap { event in
            guard tracksTime(event), let commitment = commitment(event.commitmentID),
                  activeSession?.eventID != event.id else { return nil }
            let completed = completedSeconds(for: event, at: now)
            let balance = balance(commitment, at: now)
            let remaining = min(max(0, event.duration - completed), balance.remaining)
            let skipped = completed < event.duration - 0.5 && balance.skipped > 0.5
            guard completed > 0.5, remaining <= 0.5, !skipped,
                  !isMissed(event, at: scheduleTime(at: now), accountingAt: now) else { return nil }
            let intervals = sessions.filter { $0.eventID == event.id && $0.endedAt != nil }
                .flatMap { $0.focusIntervals(at: now) }
            return CompletedFocusBlock(id: event.id, title: event.title,
                category: category(event.categoryID)?.name ?? "Uncategorized", start: event.start,
                recordedSeconds: completed, intervals: intervals)
        }.sorted { $0.start < $1.start }
    }
}
