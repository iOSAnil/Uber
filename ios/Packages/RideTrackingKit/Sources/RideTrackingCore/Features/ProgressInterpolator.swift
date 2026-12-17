import Foundation

/// Turns ~2 Hz GPS samples into smooth 60 fps motion.
///
/// We interpolate *distance along the route*, not raw coordinates, so the
/// marker follows the road geometry. Each new sample starts a linear tween from
/// wherever the marker is now to the new target, lasting as long as the gap
/// since the previous sample. The marker trails reality by one sample, which
/// is the usual trade-off for motion that never jumps.
public struct ProgressInterpolator: Equatable {
    public private(set) var leg: RouteLeg?
    private var from: Double = 0
    private var to: Double = 0
    private var startedAt: Date = .distantPast
    private var duration: TimeInterval = 0
    private var lastSampleAt: Date?

    public static let minDuration: TimeInterval = 0.1
    public static let maxDuration: TimeInterval = 2.0

    public init() {}

    public mutating func push(progress: Double, leg: RouteLeg, at now: Date) {
        defer { lastSampleAt = now; startedAt = now }
        guard leg == self.leg else {
            // New leg (or first sample): jump, there is nothing to tween from.
            self.leg = leg
            from = progress
            to = progress
            duration = 0
            return
        }
        let current = value(at: now)
        from = current
        to = max(progress, current) // vehicles don't reverse along a route
        let gap = lastSampleAt.map { now.timeIntervalSince($0) } ?? Self.minDuration
        duration = min(max(gap, Self.minDuration), Self.maxDuration)
    }

    public func value(at now: Date) -> Double {
        guard duration > 0 else { return to }
        let t = min(max(now.timeIntervalSince(startedAt) / duration, 0), 1)
        return from + (to - from) * t
    }

    public func isSettled(at now: Date) -> Bool {
        duration == 0 || now.timeIntervalSince(startedAt) >= duration
    }
}
