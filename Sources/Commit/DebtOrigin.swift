import Foundation

struct DebtOrigin {
    let start: Date
    let end: Date
    let estimated: Bool
    let eventID: UUID?
    var dateLabel: String { start.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().year()) }
    var timeLabel: String {
        if CalendarMath.calendar.isDate(start, inSameDayAs: end) { return TimeText.range(start, end) }
        return start.formatted(.dateTime.month(.abbreviated).day().hour().minute()) + " – " + end.formatted(.dateTime.month(.abbreviated).day().hour().minute())
    }
}

extension PlannerStore {
    func debtOrigin(_ commitment: WorkCommitment) -> DebtOrigin {
        let source = event(commitment.sourceEventID)
            ?? events.first { $0.commitmentID == commitment.id && !$0.isRescheduled }
        if let start = commitment.sourceStart, let end = commitment.sourceEnd {
            return DebtOrigin(start: start, end: end, estimated: false, eventID: source?.id)
        }
        // Old stores did not retain source placement. Do not present a reconstruction as exact.
        return DebtOrigin(start: commitment.originalEnd.addingTimeInterval(-commitment.plannedSeconds),
                          end: commitment.originalEnd, estimated: true, eventID: source?.id)
    }
}
