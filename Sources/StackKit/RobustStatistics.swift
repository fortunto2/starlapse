/// The median and the median absolute deviation, written once for every noise estimate in
/// StackKit that reads "the sky level and its scatter" off a pile of pixels.
///
/// The median is the UPPER middle sample (`count / 2`), not the mean of the two middles.
/// That is the convention the detector and the dark-frame hot-pixel map were both tuned
/// with, and it never invents a value no pixel had. `LuckySelector` and `SkyMeter` use the
/// mean of the middle two on purpose and do not share this.
enum RobustStatistics {
    /// Median and raw MAD of an already sorted, non-empty sample. The MAD is NOT scaled to a
    /// standard deviation: each caller applies 1.4826 and its own floor.
    static func medianAndMAD<T: FloatingPoint>(sorted: [T]) -> (median: T, mad: T) {
        let median = sorted[sorted.count / 2]
        let deviations = sorted.map { abs($0 - median) }.sorted()
        return (median, deviations[deviations.count / 2])
    }
}
