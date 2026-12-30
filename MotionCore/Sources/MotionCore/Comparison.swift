import Foundation

/// A swing in a canonical, body-normalised frame, ready to be compared or drawn:
/// centred on the hips, in trunk lengths, y up, swing moving towards +x and the
/// hitting side always stored as "right" (so lefties and either camera side compare).
public struct SwingMotion: Codable, Sendable {
    /// Seconds relative to contact, resampled at a fixed rate.
    public var times: [Double]
    /// poses[frame][Joint.index]
    public var poses: [[Vec2]]
    public var wristSpeed: [Double]
    public var elbowAngle: [Double]
    public var side: Side
    public var direction: Double
    /// Trunk length in metres used for the normalisation.
    public var trunkLength: Double

    public var contactIndex: Int {
        var best = 0
        var bestDistance = Double.infinity
        for (i, t) in times.enumerated() where abs(t) < bestDistance {
            best = i
            bestDistance = abs(t)
        }
        return best
    }

    public func joint(_ j: Joint, _ frame: Int) -> Vec2 {
        guard frame >= 0, frame < poses.count else { return .nan }
        let p = poses[frame]
        let k = j.index
        return k < p.count ? p[k] : .nan
    }
}

public enum MotionBuilder {
    public static func build(track t: ProcessedTrack, strike s: Strike, side: Side, direction: Double, sampleRate: Double = 60) -> SwingMotion {
        let contact = t.times[s.peakIndex]
        let indices = Array(s.startIndex...s.endIndex)
        let srcTimes = indices.map { t.times[$0] - contact }

        var newTimes: [Double] = []
        let step = 1 / sampleRate
        if let first = srcTimes.first, let last = srcTimes.last {
            var x = first
            while x <= last + 1e-9 {
                newTimes.append(x)
                x += step
            }
        }

        var trunks: [Double] = []
        for i in indices {
            let a = t.pos(.neck, i)
            let b = t.center(i)
            if a.isValid && b.isValid { trunks.append(a.distance(to: b)) }
        }
        var trunk = Signal.median(trunks)
        if !trunk.isFinite || trunk <= 0 { trunk = 0.5 }

        let centers = indices.map { t.center($0) }
        var columns: [[Vec2]] = Array(repeating: [], count: Joint.allCases.count)
        for j in Joint.allCases {
            let source = side == .right ? j : j.mirrored
            var xs: [Double] = []
            var ys: [Double] = []
            for (k, i) in indices.enumerated() {
                let p = t.pos(source, i)
                let c = centers[k]
                if p.isValid && c.isValid {
                    xs.append((p.x - c.x) * direction / trunk)
                    ys.append((p.y - c.y) / trunk)
                } else {
                    xs.append(.nan)
                    ys.append(.nan)
                }
            }
            let rx = Signal.resample(xs, times: srcTimes, at: newTimes)
            let ry = Signal.resample(ys, times: srcTimes, at: newTimes)
            columns[j.index] = (0..<newTimes.count).map { Vec2(rx[$0], ry[$0]) }
        }

        var poses: [[Vec2]] = []
        for f in 0..<newTimes.count {
            poses.append(Joint.allCases.map { columns[$0.index][f] })
        }

        let wristSpeed = Signal.resample(indices.map { t.spd(.wrist(side), $0) }, times: srcTimes, at: newTimes)
        let elbowAngle = Signal.resample(indices.map {
            Geometry.angle(t.pos(.shoulder(side), $0), t.pos(.elbow(side), $0), t.pos(.wrist(side), $0))
        }, times: srcTimes, at: newTimes)

        return SwingMotion(
            times: newTimes, poses: poses, wristSpeed: wristSpeed, elbowAngle: elbowAngle,
            side: side, direction: direction, trunkLength: trunk
        )
    }
}

public struct PathPair: Codable, Sendable {
    public var a: Int
    public var b: Int
}

public struct ComparisonResult: Codable, Sendable {
    /// Mean distance between aligned frames, in trunk lengths.
    public var distance: Double
    /// 0–100 similarity.
    public var score: Double
    public var prepScore: Double
    public var followScore: Double
    public var path: [PathPair]
    /// Mean distance per joint (canonical joint raw value → trunk lengths).
    public var jointDistances: [String: Double]
    public var worstJoint: Joint?
    public var worstPhaseIsPrep: Bool
}

/// Dynamic Time Warping between two swings (aligns phases even when one is faster).
public enum SwingComparator {
    public static let featureJoints: [Joint] = [
        .rightShoulder, .rightElbow, .rightWrist,
        .leftShoulder, .leftElbow, .leftWrist,
        .leftHip, .rightHip, .leftKnee, .rightKnee,
    ]
    /// Cost of a joint seen in one swing only.
    public static let missingPenalty = 1.2
    /// Distance that maps to a score of 37 (100·e^−1).
    public static let scoreScale = 0.5

    public static func frameDistance(_ a: [Vec2], _ b: [Vec2]) -> Double {
        var total = 0.0
        var n = 0
        for j in featureJoints {
            let k = j.index
            let pa = k < a.count ? a[k] : Vec2.nan
            let pb = k < b.count ? b[k] : Vec2.nan
            switch (pa.isValid, pb.isValid) {
            case (true, true):
                total += pa.distance(to: pb)
                n += 1
            case (false, false):
                continue
            default:
                total += missingPenalty
                n += 1
            }
        }
        return n == 0 ? missingPenalty : total / Double(n)
    }

    public static func score(_ distance: Double) -> Double {
        distance.isFinite ? 100 * exp(-distance / scoreScale) : 0
    }

    public static func compare(_ a: SwingMotion, to b: SwingMotion) -> ComparisonResult {
        let n = a.poses.count
        let m = b.poses.count
        guard n > 0, m > 0 else {
            return ComparisonResult(distance: .nan, score: 0, prepScore: 0, followScore: 0, path: [], jointDistances: [:], worstJoint: nil, worstPhaseIsPrep: true)
        }

        var cost = [[Double]](repeating: [Double](repeating: 0, count: m), count: n)
        for i in 0..<n {
            for j in 0..<m { cost[i][j] = frameDistance(a.poses[i], b.poses[j]) }
        }

        var acc = [[Double]](repeating: [Double](repeating: .infinity, count: m), count: n)
        for i in 0..<n {
            for j in 0..<m {
                let c = cost[i][j]
                if i == 0 && j == 0 {
                    acc[i][j] = c
                    continue
                }
                var best = Double.infinity
                if i > 0 { best = min(best, acc[i - 1][j]) }
                if j > 0 { best = min(best, acc[i][j - 1]) }
                if i > 0 && j > 0 { best = min(best, acc[i - 1][j - 1]) }
                acc[i][j] = c + best
            }
        }

        var path: [PathPair] = []
        var i = n - 1
        var j = m - 1
        path.append(PathPair(a: i, b: j))
        while i > 0 || j > 0 {
            if i == 0 {
                j -= 1
            } else if j == 0 {
                i -= 1
            } else {
                let diag = acc[i - 1][j - 1]
                let up = acc[i - 1][j]
                let left = acc[i][j - 1]
                if diag <= up && diag <= left {
                    i -= 1
                    j -= 1
                } else if up <= left {
                    i -= 1
                } else {
                    j -= 1
                }
            }
            path.append(PathPair(a: i, b: j))
        }
        path.reverse()

        let distance = acc[n - 1][m - 1] / Double(path.count)

        var prep: [Double] = []
        var follow: [Double] = []
        var jointSum: [Joint: Double] = [:]
        var jointCount: [Joint: Int] = [:]
        for p in path {
            let c = cost[p.a][p.b]
            if p.a < a.times.count && a.times[p.a] < 0 { prep.append(c) } else { follow.append(c) }
            for jt in featureJoints {
                let pa = a.joint(jt, p.a)
                let pb = b.joint(jt, p.b)
                guard pa.isValid, pb.isValid else { continue }
                jointSum[jt, default: 0] += pa.distance(to: pb)
                jointCount[jt, default: 0] += 1
            }
        }

        var jointDistances: [String: Double] = [:]
        var worst: Joint? = nil
        var worstValue = -1.0
        for jt in featureJoints {
            guard let s = jointSum[jt], let c = jointCount[jt], c > 0 else { continue }
            let v = s / Double(c)
            jointDistances[jt.rawValue] = v
            if v > worstValue {
                worstValue = v
                worst = jt
            }
        }

        let prepMean = Signal.mean(prep)
        let followMean = Signal.mean(follow)
        return ComparisonResult(
            distance: distance,
            score: score(distance),
            prepScore: score(prepMean),
            followScore: score(followMean),
            path: path,
            jointDistances: jointDistances,
            worstJoint: worst,
            worstPhaseIsPrep: (prepMean.isFinite ? prepMean : 0) >= (followMean.isFinite ? followMean : 0)
        )
    }
}
