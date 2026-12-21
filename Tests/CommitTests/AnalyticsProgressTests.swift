import Testing
@testable import Commit

struct AnalyticsProgressTests {
    @Test func smallProgressIsVisibleWithoutRoundingToZero() {
        let progress = AnalyticsProgress(planned: 59 * 3600, completed: 60)
        #expect(progress.percentLabel == "<1%")
    }
    @Test func completePlanReportsFullProgress() {
        let complete = AnalyticsProgress(planned: 10000, completed: 10000)
        #expect(complete.percentLabel == "100%")
        #expect(complete.remaining == 0)
    }
    @Test func emptyAndOvercompletePlansStayBounded() {
        let empty = AnalyticsProgress(planned: 0, completed: 0)
        #expect(empty.fraction == 0)
        let extra = AnalyticsProgress(planned: 100, completed: 120)
        #expect(extra.fraction == 1)
        #expect(extra.remaining == 0)
    }
}
