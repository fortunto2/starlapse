import Testing
@testable import StackKit

struct RobustStatisticsTests {
    @Test func evenCountTakesTheUpperMiddle() {
        let (median, mad) = RobustStatistics.medianAndMAD(sorted: [1, 2, 4, 10] as [Double])
        #expect(median == 4)
        // deviations 3, 2, 0, 6 sorted: 0, 2, 3, 6 → upper middle 3
        #expect(mad == 3)
    }

    @Test func oddCountAndFloatElements() {
        let (median, mad) = RobustStatistics.medianAndMAD(sorted: [1, 2, 9] as [Float])
        #expect(median == 2)
        #expect(mad == 1)
    }
}
