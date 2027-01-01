import CoreMedia

/// Turns the time of a sample into its time in the recording, where pauses take no time.
struct RecordingClock: Sendable {
    private(set) var start: CMTime?
    private(set) var pausedSince: CMTime?
    private var pauses: [CMTimeRange] = []

    mutating func begin(_ time: CMTime) { if start == nil { start = time } }
    mutating func pause(_ time: CMTime) { if start != nil, pausedSince == nil { pausedSince = time } }
    mutating func resume(_ time: CMTime) {
        guard let since = pausedSince else { return }
        pausedSince = nil
        if time > since { pauses.append(CMTimeRange(start: since, end: time)) }
    }

    /// `nil` before the start and during a pause. Samples arrive late, so this looks at their time and not at the state now.
    func time(of sample: CMTime) -> CMTime? {
        guard let start, sample >= start else { return nil }
        if let pausedSince, sample >= pausedSince { return nil }
        if pauses.contains(where: { $0.containsTime(sample) }) { return nil }
        return elapsed(at: sample)
    }

    func elapsed(at time: CMTime) -> CMTime {
        guard let start else { return .zero }
        let end = pausedSince.map { min($0, time) } ?? time
        let paused = pauses.filter { $0.start < end }.reduce(CMTime.zero) { $0 + (min($1.end, end) - $1.start) }
        return max(end - start - paused, .zero)
    }
}
