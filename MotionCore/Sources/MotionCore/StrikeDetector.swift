import Foundation

/// One fast movement of a limb (a tennis stroke, and later a punch).
public struct Strike: Codable, Sendable, Identifiable {
    public var id: Int { index }
    public var index: Int
    public var startIndex: Int
    public var peakIndex: Int
    public var endIndex: Int
    public var startTime: Double
    public var peakTime: Double
    public var endTime: Double
    public var peakSpeed: Double
}

/// Sport-agnostic detection of strikes from the speed of one joint.
public enum StrikeDetector {

    /// The side whose wrist moves fastest, unless the user set it.
    public static func dominantSide(_ t: ProcessedTrack, handedness: Handedness) -> Side {
        switch handedness {
        case .right: return .right
        case .left: return .left
        case .auto: break
        }
        let l = Signal.percentile(t.speed[.leftWrist] ?? [], 95)
        let r = Signal.percentile(t.speed[.rightWrist] ?? [], 95)
        if l.isFinite && (!r.isFinite || l > r) { return .left }
        return .right
    }

    /// Finds every speed peak above the threshold, at least `minStrikeSeparation`
    /// apart, with a window of `preWindow` before and `postWindow` after it
    /// (shortened halfway to a neighbouring strike).
    public static func detect(speed: [Double], times: [Double], config: AnalysisConfig) -> [Strike] {
        let n = min(speed.count, times.count)
        guard n >= 3 else { return [] }
        func v(_ i: Int) -> Double { speed[i].isFinite ? speed[i] : -Double.infinity }

        guard let globalMax = speed.prefix(n).filter({ $0.isFinite }).max() else { return [] }
        let threshold = max(config.minPeakSpeed, config.relativePeakThreshold * globalMax)

        var candidates: [Int] = []
        for i in 1..<(n - 1) where v(i) >= threshold && v(i) >= v(i - 1) && v(i) >= v(i + 1) {
            candidates.append(i)
        }
        candidates.sort { v($0) > v($1) }

        var accepted: [Int] = []
        for c in candidates {
            if accepted.allSatisfy({ abs(times[$0] - times[c]) >= config.minStrikeSeparation }) {
                accepted.append(c)
            }
        }
        accepted.sort()

        var strikes: [Strike] = []
        for (k, p) in accepted.enumerated() {
            var startT = times[p] - config.preWindow
            var endT = times[p] + config.postWindow
            if k > 0 { startT = max(startT, (times[accepted[k - 1]] + times[p]) / 2) }
            if k < accepted.count - 1 { endT = min(endT, (times[p] + times[accepted[k + 1]]) / 2) }

            var s = p
            while s > 0 && times[s - 1] >= startT { s -= 1 }
            var e = p
            while e < n - 1 && times[e + 1] <= endT { e += 1 }

            strikes.append(Strike(
                index: k + 1,
                startIndex: s, peakIndex: p, endIndex: e,
                startTime: times[s], peakTime: times[p], endTime: times[e],
                peakSpeed: speed[p]
            ))
        }
        return strikes
    }
}
