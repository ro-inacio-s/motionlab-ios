import Foundation

public struct AnalysisConfig: Codable, Sendable, Equatable {
    /// Athlete height in metres: sets the pixel-to-metre scale.
    public var athleteHeight: Double = 1.75
    public var handedness: Handedness = .auto
    /// Keypoints below this confidence are treated as missing.
    public var minConfidence: Double = 0.3
    /// Cut-off of the zero-phase Butterworth filter, in Hz.
    public var cutoffHz: Double = 12
    /// Gaps up to this long are filled by interpolation.
    public var maxGapSeconds: Double = 0.1
    /// Any joint moving faster than this between two frames is a tracking error.
    public var maxJointSpeed: Double = 35
    /// Use > 1 when the video file is a slowed-down render (e.g. 8 for a 240 fps clip exported at 30 fps).
    public var timeScale: Double = 1
    /// Strike detection on the hitting wrist speed.
    public var minPeakSpeed: Double = 2.5
    public var relativePeakThreshold: Double = 0.4
    public var minStrikeSeparation: Double = 0.9
    public var preWindow: Double = 1.0
    public var postWindow: Double = 0.7

    public init() {}
}

/// Cleaned and filtered track: the second stage of the analysis.
public struct ProcessedTrack: Sendable {
    /// Frame times as stored in the video file (for video playback).
    public let fileTimes: [Double]
    /// Real times in seconds (file time corrected by the slow-motion factor).
    public let times: [Double]
    /// Effective real frame rate.
    public let fps: Double
    public let metersPerPixel: Double
    public let bodyHeightPixels: Double
    /// True when the body height could be measured from the video.
    public let scaleFromBody: Bool
    public let imageWidth: Double
    public let imageHeight: Double
    /// Filtered positions in pixels of the upright frame (y down).
    public let pixel: [Joint: [Vec2]]
    /// Filtered positions in metres (y up).
    public let position: [Joint: [Vec2]]
    /// Joint speed in m/s.
    public let speed: [Joint: [Double]]

    public var count: Int { times.count }

    public func pos(_ j: Joint, _ i: Int) -> Vec2 {
        guard let a = position[j], i >= 0, i < a.count else { return .nan }
        return a[i]
    }

    public func px(_ j: Joint, _ i: Int) -> Vec2 {
        guard let a = pixel[j], i >= 0, i < a.count else { return .nan }
        return a[i]
    }

    public func spd(_ j: Joint, _ i: Int) -> Double {
        guard let a = speed[j], i >= 0, i < a.count else { return .nan }
        return a[i]
    }

    /// Body centre (hip centre) in metres.
    public func center(_ i: Int) -> Vec2 {
        let r = pos(.root, i)
        if r.isValid { return r }
        let l = pos(.leftHip, i)
        let rh = pos(.rightHip, i)
        if l.isValid && rh.isValid { return Vec2.midpoint(l, rh) }
        return .nan
    }

    /// Index of the frame closest to a time in the video file.
    public func nearestIndex(fileTime t: Double) -> Int {
        guard !fileTimes.isEmpty else { return 0 }
        var lo = 0
        var hi = fileTimes.count - 1
        while lo < hi {
            let mid = (lo + hi) / 2
            if fileTimes[mid] < t { lo = mid + 1 } else { hi = mid }
        }
        if lo > 0 && abs(fileTimes[lo - 1] - t) < abs(fileTimes[lo] - t) { return lo - 1 }
        return lo
    }
}

public enum TrackProcessor {

    /// Confidence gate → body scale → Hampel outliers → impossible-jump gate →
    /// gap interpolation → zero-phase Butterworth → speeds.
    public static func process(_ track: PoseTrack, config: AnalysisConfig) -> ProcessedTrack {
        let n = track.count
        let timeScale = config.timeScale > 0 ? config.timeScale : 1
        let times = track.times.map { $0 / timeScale }
        let duration = n > 1 ? times[n - 1] - times[0] : 0
        let fps = (n > 1 && duration > 0) ? Double(n - 1) / duration : max(track.nominalFPS, 1)

        // 1. Raw pixels with the confidence gate.
        var raw: [Joint: [Vec2]] = [:]
        for j in Joint.allCases {
            let s = track.values(j)
            var arr = [Vec2](repeating: .nan, count: n)
            let m = min(n, s.x.count, s.y.count, s.c.count)
            for i in 0..<m where s.c[i] >= config.minConfidence {
                arr[i] = Vec2(s.x[i], s.y[i])
            }
            raw[j] = arr
        }

        // 2. Constant scale from the athlete's height.
        let measured = BodyScale.estimateHeightPixels(raw)
        let bodyPx = measured ?? track.imageHeight * 0.6
        let mpp = config.athleteHeight / max(bodyPx, 1)

        let halfWindow = max(3, Int((0.04 * fps).rounded()))
        let maxGap = max(1, Int((config.maxGapSeconds * fps).rounded()))
        let floorPx = max(1.0, 0.01 * bodyPx)

        var pixel: [Joint: [Vec2]] = [:]
        var position: [Joint: [Vec2]] = [:]
        var speed: [Joint: [Double]] = [:]

        for j in Joint.allCases {
            var p = raw[j] ?? [Vec2](repeating: .nan, count: n)

            // 3. Outliers (Hampel) on both axes.
            let hx = Signal.hampel(p.map { $0.x }, halfWindow: halfWindow, nSigmas: 3, floor: floorPx)
            let hy = Signal.hampel(p.map { $0.y }, halfWindow: halfWindow, nSigmas: 3, floor: floorPx)
            for i in 0..<n where !(hx[i].isFinite && hy[i].isFinite) { p[i] = .nan }

            // 4. Physically impossible jumps (e.g. left/right swaps).
            var last: Int? = nil
            for i in 0..<n where p[i].isValid {
                if let l = last {
                    let dt = times[i] - times[l]
                    if dt > 0, dt < 0.15, p[i].distance(to: p[l]) * mpp / dt > config.maxJointSpeed {
                        p[i] = .nan
                        continue
                    }
                }
                last = i
            }

            // 5. Fill short gaps, then 6. zero-phase low-pass.
            let ix = Signal.interpolateGaps(p.map { $0.x }, maxGap: maxGap)
            let iy = Signal.interpolateGaps(p.map { $0.y }, maxGap: maxGap)
            let fx = Signal.filtfilt(ix, cutoff: config.cutoffHz, fs: fps)
            let fy = Signal.filtfilt(iy, cutoff: config.cutoffHz, fs: fps)

            var pxArr = [Vec2](repeating: .nan, count: n)
            var mArr = [Vec2](repeating: .nan, count: n)
            for i in 0..<n where fx[i].isFinite && fy[i].isFinite {
                pxArr[i] = Vec2(fx[i], fy[i])
                mArr[i] = Vec2(fx[i] * mpp, (track.imageHeight - fy[i]) * mpp)
            }

            // 7. Speed from the filtered positions.
            let vx = Signal.derivative(mArr.map { $0.x }, times: times)
            let vy = Signal.derivative(mArr.map { $0.y }, times: times)
            var sp = [Double](repeating: .nan, count: n)
            for i in 0..<n { sp[i] = (vx[i] * vx[i] + vy[i] * vy[i]).squareRoot() }

            pixel[j] = pxArr
            position[j] = mArr
            speed[j] = sp
        }

        return ProcessedTrack(
            fileTimes: track.times,
            times: times,
            fps: fps,
            metersPerPixel: mpp,
            bodyHeightPixels: bodyPx,
            scaleFromBody: measured != nil,
            imageWidth: track.imageWidth,
            imageHeight: track.imageHeight,
            pixel: pixel,
            position: position,
            speed: speed
        )
    }
}

/// Estimates the athlete's height in pixels from body segment lengths
/// (anthropometric fractions of height, Drillis & Contini). Uses the 90th
/// percentile of each segment over the clip, which resists foreshortening.
public enum BodyScale {
    struct Group {
        let pairs: [(Joint, Joint)]
        let fraction: Double
        let isTrunk: Bool
    }

    static let groups: [Group] = [
        Group(pairs: [(.leftKnee, .leftAnkle), (.rightKnee, .rightAnkle)], fraction: 0.246, isTrunk: false),
        Group(pairs: [(.leftHip, .leftKnee), (.rightHip, .rightKnee)], fraction: 0.245, isTrunk: false),
        Group(pairs: [(.neck, .root)], fraction: 0.288, isTrunk: true),
        Group(pairs: [(.neck, .nose)], fraction: 0.092, isTrunk: false),
    ]

    public static func estimateHeightPixels(_ raw: [Joint: [Vec2]], minSamples: Int = 10) -> Double? {
        var total = 0.0
        var fraction = 0.0
        var hasTrunk = false
        for g in groups {
            var best = Double.nan
            for pair in g.pairs {
                guard let pa = raw[pair.0], let pb = raw[pair.1] else { continue }
                var lengths: [Double] = []
                for i in 0..<min(pa.count, pb.count) where pa[i].isValid && pb[i].isValid {
                    lengths.append(pa[i].distance(to: pb[i]))
                }
                guard lengths.count >= minSamples else { continue }
                let p90 = Signal.percentile(lengths, 90)
                if !best.isFinite || p90 > best { best = p90 }
            }
            if best.isFinite && best > 0 {
                total += best
                fraction += g.fraction
                if g.isTrunk { hasTrunk = true }
            }
        }
        guard hasTrunk, fraction > 0 else { return nil }
        return total / fraction
    }
}
