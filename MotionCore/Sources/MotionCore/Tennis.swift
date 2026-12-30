import Foundation

public enum StrokeType: String, Codable, CaseIterable, Sendable {
    case forehand, backhand, serve, mixed

    public var label: String {
        switch self {
        case .forehand: return "Forehand"
        case .backhand: return "Backhand"
        case .serve: return "Saque"
        case .mixed: return "Misto"
        }
    }
}

/// Times of peak speed of each segment, in ms relative to contact (negative = before).
public struct KineticChain: Codable, Sendable {
    public var hip: Double
    public var shoulder: Double
    public var elbow: Double
    public var wrist: Double

    public init(hip: Double, shoulder: Double, elbow: Double, wrist: Double) {
        self.hip = hip
        self.shoulder = shoulder
        self.elbow = elbow
        self.wrist = wrist
    }

    /// How many of hip→shoulder, shoulder→elbow, elbow→wrist happen in order (5 ms tolerance).
    public var orderedPairs: Int {
        let seq = [hip, shoulder, elbow, wrist]
        var n = 0
        for i in 0..<3 where seq[i].isFinite && seq[i + 1].isFinite && seq[i] <= seq[i + 1] + 5 {
            n += 1
        }
        return n
    }

    public var score: Double { Double(orderedPairs) / 3 * 100 }

    /// Segments sorted by when they peaked, e.g. "quadril → ombro → cotovelo → punho".
    public var orderDescription: String {
        let items: [(String, Double)] = [("quadril", hip), ("ombro", shoulder), ("cotovelo", elbow), ("punho", wrist)]
        return items.filter { $0.1.isFinite }.sorted { $0.1 < $1.1 }.map { $0.0 }.joined(separator: " → ")
    }
}

public struct SwingMetrics: Codable, Sendable {
    /// Peak linear speed of the hitting wrist (m/s). The racket head is 2–3× faster.
    public var peakWristSpeed: Double
    /// Time from 20 % of peak speed to the peak (s): how explosive the acceleration is.
    public var accelerationTime: Double
    public var elbowAngleAtContact: Double
    /// Horizontal distance of the wrist ahead of the hip centre at contact, along the swing direction (m).
    public var contactInFront: Double
    /// Wrist height above the hip centre at contact (m).
    public var contactHeight: Double
    /// Highest wrist position after contact relative to the hitting shoulder (m).
    public var finishHeight: Double
    /// 2D estimates from the apparent shoulder / hip width (degrees).
    public var shoulderRotationRange: Double
    public var hipRotationRange: Double
    public var separationAngle: Double
    /// Largest knee flexion before contact (degrees, 0 = straight leg).
    public var kneeFlexion: Double
    public var chain: KineticChain
    /// +1 or −1: horizontal direction of the swing in the image.
    public var direction: Double
}

public struct CoachTip: Codable, Sendable, Identifiable {
    public var id: String
    public var title: String
    public var detail: String
    /// 0 = positive feedback, 1…3 = increasing priority.
    public var severity: Int
}

public enum TennisMetrics {

    /// Reference width (full projected width) for the rotation estimate.
    public static func rotationReference(_ t: ProcessedTrack, a: Joint, b: Joint, floor: Double) -> Double {
        var widths: [Double] = []
        for i in 0..<t.count {
            let p = t.pos(a, i)
            let q = t.pos(b, i)
            if p.isValid && q.isValid { widths.append(p.distance(to: q)) }
        }
        let p98 = Signal.percentile(widths, 98)
        return max(p98.isFinite ? p98 : 0, floor)
    }

    static func rotationAngle(_ t: ProcessedTrack, _ i: Int, a: Joint, b: Joint, ref: Double) -> Double {
        let p = t.pos(a, i)
        let q = t.pos(b, i)
        guard p.isValid, q.isValid, ref > 0 else { return .nan }
        return acos(min(1, p.distance(to: q) / ref)) * 180 / Double.pi
    }

    static func range(_ values: [Double]) -> Double {
        let f = values.filter { $0.isFinite }
        guard let lo = f.min(), let hi = f.max() else { return .nan }
        return hi - lo
    }

    public static func compute(track t: ProcessedTrack, strike s: Strike, side: Side, shoulderRef: Double, hipRef: Double) -> SwingMetrics {
        let c = s.peakIndex
        let wrist = Joint.wrist(side)
        let elbow = Joint.elbow(side)
        let shoulder = Joint.shoulder(side)
        let hip = Joint.hip(side)

        // Swing direction from the wrist's horizontal motion around contact.
        let d = max(1, Int((0.01 * t.fps).rounded()))
        let before = t.pos(wrist, max(0, c - d))
        let after = t.pos(wrist, min(t.count - 1, c + d))
        var direction = 1.0
        if before.isValid && after.isValid && abs(after.x - before.x) > 1e-6 {
            direction = after.x > before.x ? 1 : -1
        }

        let w = t.pos(wrist, c)
        let center = t.center(c)
        let contactInFront = (w.isValid && center.isValid) ? (w.x - center.x) * direction : .nan
        let contactHeight = (w.isValid && center.isValid) ? w.y - center.y : .nan
        let elbowAngle = Geometry.angle(t.pos(shoulder, c), t.pos(elbow, c), w)

        // Acceleration time.
        var k = c
        while k > s.startIndex {
            let v = t.spd(wrist, k - 1)
            if v.isFinite && v > 0.2 * s.peakSpeed { k -= 1 } else { break }
        }
        let accelerationTime = t.times[c] - t.times[k]

        // Finish height.
        var maxY = -Double.infinity
        for i in c...s.endIndex {
            let p = t.pos(wrist, i)
            if p.isValid { maxY = max(maxY, p.y) }
        }
        let sh = t.pos(shoulder, c)
        let finishHeight = (maxY.isFinite && sh.isValid) ? maxY - sh.y : .nan

        // Trunk rotation (2D estimate).
        var shoulderAngles: [Double] = []
        var hipAngles: [Double] = []
        var separations: [Double] = []
        for i in s.startIndex...s.endIndex {
            let r1 = rotationAngle(t, i, a: .leftShoulder, b: .rightShoulder, ref: shoulderRef)
            let r2 = rotationAngle(t, i, a: .leftHip, b: .rightHip, ref: hipRef)
            shoulderAngles.append(r1)
            hipAngles.append(r2)
            if i <= c && r1.isFinite && r2.isFinite { separations.append(abs(r1 - r2)) }
        }

        // Knee flexion during the preparation.
        var flexion = -Double.infinity
        for i in s.startIndex...c {
            let l = Geometry.angle(t.pos(.leftHip, i), t.pos(.leftKnee, i), t.pos(.leftAnkle, i))
            let r = Geometry.angle(t.pos(.rightHip, i), t.pos(.rightKnee, i), t.pos(.rightAnkle, i))
            if let m = [l, r].filter({ $0.isFinite }).min() {
                flexion = max(flexion, 180 - m)
            }
        }

        // Kinetic chain: when each segment reaches its peak speed.
        let chainEnd = min(s.endIndex, c + max(1, Int((0.05 * t.fps).rounded())))
        func peakMs(_ j: Joint) -> Double {
            var best = -Double.infinity
            var bestIndex = -1
            for i in s.startIndex...chainEnd {
                let v = t.spd(j, i)
                if v.isFinite && v > best {
                    best = v
                    bestIndex = i
                }
            }
            return bestIndex >= 0 ? (t.times[bestIndex] - t.times[c]) * 1000 : .nan
        }
        let chain = KineticChain(hip: peakMs(hip), shoulder: peakMs(shoulder), elbow: peakMs(elbow), wrist: peakMs(wrist))

        return SwingMetrics(
            peakWristSpeed: s.peakSpeed,
            accelerationTime: accelerationTime,
            elbowAngleAtContact: elbowAngle,
            contactInFront: contactInFront,
            contactHeight: contactHeight,
            finishHeight: finishHeight,
            shoulderRotationRange: range(shoulderAngles),
            hipRotationRange: range(hipAngles),
            separationAngle: separations.max() ?? .nan,
            kneeFlexion: flexion.isFinite ? flexion : .nan,
            chain: chain,
            direction: direction
        )
    }
}

/// Rule-based feedback. Thresholds assume the camera films from the side.
public enum TennisCoach {
    public static func tips(for m: SwingMetrics, stroke: StrokeType) -> [CoachTip] {
        var tips: [CoachTip] = []

        if stroke != .serve, m.contactInFront.isFinite, m.contactInFront < 0.15 {
            tips.append(CoachTip(
                id: "contact",
                title: "Contato atrasado",
                detail: "No impacto o punho estava a \(cm(m.contactInFront)) à frente do quadril. Tente encontrar a bola mais à frente do corpo (algo entre 20 e 40 cm).",
                severity: 3))
        }

        if m.chain.orderedPairs < 3, m.chain.hip.isFinite, m.chain.wrist.isFinite {
            tips.append(CoachTip(
                id: "chain",
                title: "Cadeia cinética fora de ordem",
                detail: "O ideal é quadril → ombro → cotovelo → punho atingirem a velocidade máxima nessa ordem. No seu golpe a ordem foi: \(m.chain.orderDescription). Comece o movimento pelas pernas e pelo quadril e deixe o braço por último.",
                severity: 2))
        }

        if m.kneeFlexion.isFinite, m.kneeFlexion < 20 {
            tips.append(CoachTip(
                id: "knees",
                title: "Joelhos pouco flexionados",
                detail: "A maior flexão de joelho na preparação foi de \(Int(m.kneeFlexion.rounded()))°. Flexionar mais (cerca de 30° ou mais) ajuda a gerar força a partir do chão.",
                severity: 1))
        }

        if stroke != .serve, m.shoulderRotationRange.isFinite, m.shoulderRotationRange < 35 {
            tips.append(CoachTip(
                id: "rotation",
                title: "Pouca rotação do tronco",
                detail: "Os ombros giraram cerca de \(Int(m.shoulderRotationRange.rounded()))° no golpe (estimativa 2D). Vire mais os ombros na preparação e solte a rotação no impacto.",
                severity: 1))
        }

        if stroke == .forehand, m.finishHeight.isFinite, m.finishHeight < 0 {
            tips.append(CoachTip(
                id: "finish",
                title: "Terminação baixa",
                detail: "O punho terminou abaixo da altura do ombro. No forehand, termine o movimento por cima do ombro oposto.",
                severity: 1))
        }

        if tips.isEmpty {
            tips.append(CoachTip(
                id: "ok",
                title: "Sem alertas neste golpe",
                detail: "Contato à frente, boa sequência do corpo e boa preparação. Compare com uma referência para refinar.",
                severity: 0))
        }
        return tips.sorted { $0.severity > $1.severity }
    }

    static func cm(_ meters: Double) -> String {
        "\(Int((meters * 100).rounded())) cm"
    }
}

public struct MetricStat: Codable, Sendable {
    public var mean: Double
    public var sd: Double
    public var count: Int

    public init(_ values: [Double]) {
        let f = values.filter { $0.isFinite }
        count = f.count
        mean = Signal.mean(f)
        sd = Signal.std(f)
    }
}

/// Session-level averages and consistency.
public struct SessionSummary: Codable, Sendable {
    public var swingCount: Int
    public var peakSpeed: MetricStat
    public var contactInFront: MetricStat
    public var contactHeight: MetricStat
    public var elbowAngle: MetricStat
    public var kneeFlexion: MetricStat
    public var shoulderRotation: MetricStat
    public var chainScore: Double
    /// 0–100: how repeatable the swings are (speed, elbow, contact point).
    public var consistency: Double

    public init(metrics: [SwingMetrics]) {
        swingCount = metrics.count
        peakSpeed = MetricStat(metrics.map { $0.peakWristSpeed })
        contactInFront = MetricStat(metrics.map { $0.contactInFront })
        contactHeight = MetricStat(metrics.map { $0.contactHeight })
        elbowAngle = MetricStat(metrics.map { $0.elbowAngleAtContact })
        kneeFlexion = MetricStat(metrics.map { $0.kneeFlexion })
        shoulderRotation = MetricStat(metrics.map { $0.shoulderRotationRange })
        chainScore = Signal.mean(metrics.map { $0.chain.score })

        var parts: [Double] = []
        if peakSpeed.count >= 2, peakSpeed.mean > 0 {
            parts.append(max(0, 1 - (peakSpeed.sd / peakSpeed.mean) / 0.3))
        }
        if elbowAngle.count >= 2 { parts.append(max(0, 1 - elbowAngle.sd / 25)) }
        if contactInFront.count >= 2 { parts.append(max(0, 1 - contactInFront.sd / 0.2)) }
        if contactHeight.count >= 2 { parts.append(max(0, 1 - contactHeight.sd / 0.2)) }
        consistency = parts.isEmpty ? .nan : Signal.mean(parts) * 100
    }
}

public struct AnalyzedSwing: Sendable {
    public var strike: Strike
    public var metrics: SwingMetrics
    public var motion: SwingMotion
    /// Times in the video file, for playback.
    public var fileStart: Double
    public var fileContact: Double
    public var fileEnd: Double
}

public struct TennisAnalysisResult: Sendable {
    public var processed: ProcessedTrack
    public var side: Side
    public var swings: [AnalyzedSwing]
}

public enum TennisAnalysis {
    public static func run(_ track: PoseTrack, config: AnalysisConfig) -> TennisAnalysisResult {
        let p = TrackProcessor.process(track, config: config)
        let side = StrikeDetector.dominantSide(p, handedness: config.handedness)
        let strikes = StrikeDetector.detect(speed: p.speed[.wrist(side)] ?? [], times: p.times, config: config)
        let shoulderRef = TennisMetrics.rotationReference(p, a: .leftShoulder, b: .rightShoulder, floor: 0.18 * config.athleteHeight)
        let hipRef = TennisMetrics.rotationReference(p, a: .leftHip, b: .rightHip, floor: 0.09 * config.athleteHeight)

        let swings = strikes.map { s -> AnalyzedSwing in
            let m = TennisMetrics.compute(track: p, strike: s, side: side, shoulderRef: shoulderRef, hipRef: hipRef)
            let motion = MotionBuilder.build(track: p, strike: s, side: side, direction: m.direction)
            return AnalyzedSwing(
                strike: s, metrics: m, motion: motion,
                fileStart: p.fileTimes[s.startIndex],
                fileContact: p.fileTimes[s.peakIndex],
                fileEnd: p.fileTimes[s.endIndex]
            )
        }
        return TennisAnalysisResult(processed: p, side: side, swings: swings)
    }
}
