import Foundation

/// Body joints tracked by the app. The set matches Apple's Vision body pose joints
/// (minus eyes and ears), so it maps 1:1 to `VNHumanBodyPoseObservation.JointName`.
public enum Joint: String, CaseIterable, Codable, Sendable {
    case nose, neck
    case leftShoulder, rightShoulder
    case leftElbow, rightElbow
    case leftWrist, rightWrist
    case root
    case leftHip, rightHip
    case leftKnee, rightKnee
    case leftAnkle, rightAnkle

    public static let indexOf: [Joint: Int] = {
        var map: [Joint: Int] = [:]
        for (i, j) in Joint.allCases.enumerated() { map[j] = i }
        return map
    }()

    public var index: Int { Joint.indexOf[self] ?? 0 }

    /// The same joint on the other side of the body.
    public var mirrored: Joint {
        switch self {
        case .leftShoulder: return .rightShoulder
        case .rightShoulder: return .leftShoulder
        case .leftElbow: return .rightElbow
        case .rightElbow: return .leftElbow
        case .leftWrist: return .rightWrist
        case .rightWrist: return .leftWrist
        case .leftHip: return .rightHip
        case .rightHip: return .leftHip
        case .leftKnee: return .rightKnee
        case .rightKnee: return .leftKnee
        case .leftAnkle: return .rightAnkle
        case .rightAnkle: return .leftAnkle
        default: return self
        }
    }

    /// Label in the canonical frame, where the hitting side is always "right".
    public var canonicalLabel: String {
        switch self {
        case .nose: return "cabeça"
        case .neck: return "pescoço"
        case .root: return "quadril"
        case .rightShoulder: return "ombro do braço que bate"
        case .leftShoulder: return "outro ombro"
        case .rightElbow: return "cotovelo do braço que bate"
        case .leftElbow: return "outro cotovelo"
        case .rightWrist: return "punho do braço que bate"
        case .leftWrist: return "outro punho"
        case .rightHip: return "quadril do lado que bate"
        case .leftHip: return "quadril do outro lado"
        case .rightKnee: return "joelho do lado que bate"
        case .leftKnee: return "joelho do outro lado"
        case .rightAnkle: return "tornozelo do lado que bate"
        case .leftAnkle: return "tornozelo do outro lado"
        }
    }

    public static func shoulder(_ s: Side) -> Joint { s == .left ? .leftShoulder : .rightShoulder }
    public static func elbow(_ s: Side) -> Joint { s == .left ? .leftElbow : .rightElbow }
    public static func wrist(_ s: Side) -> Joint { s == .left ? .leftWrist : .rightWrist }
    public static func hip(_ s: Side) -> Joint { s == .left ? .leftHip : .rightHip }
    public static func knee(_ s: Side) -> Joint { s == .left ? .leftKnee : .rightKnee }
    public static func ankle(_ s: Side) -> Joint { s == .left ? .leftAnkle : .rightAnkle }
}

public enum Side: String, Codable, CaseIterable, Sendable {
    case left, right
    public var opposite: Side { self == .left ? .right : .left }
    public var label: String { self == .left ? "Esquerdo" : "Direito" }
}

public enum Handedness: String, Codable, CaseIterable, Sendable {
    case auto, right, left
    public var label: String {
        switch self {
        case .auto: return "Automático"
        case .right: return "Destro"
        case .left: return "Canhoto"
        }
    }
}

public struct Vec2: Codable, Sendable, Equatable {
    public var x: Double
    public var y: Double

    public init(_ x: Double, _ y: Double) {
        self.x = x
        self.y = y
    }

    public static let nan = Vec2(.nan, .nan)
    public static let zero = Vec2(0, 0)

    public var isValid: Bool { x.isFinite && y.isFinite }
    public var length: Double { (x * x + y * y).squareRoot() }

    public static func + (a: Vec2, b: Vec2) -> Vec2 { Vec2(a.x + b.x, a.y + b.y) }
    public static func - (a: Vec2, b: Vec2) -> Vec2 { Vec2(a.x - b.x, a.y - b.y) }
    public static func * (a: Vec2, k: Double) -> Vec2 { Vec2(a.x * k, a.y * k) }

    public func distance(to other: Vec2) -> Double { (self - other).length }

    public static func midpoint(_ a: Vec2, _ b: Vec2) -> Vec2 {
        Vec2((a.x + b.x) / 2, (a.y + b.y) / 2)
    }
}

/// One detected joint in one frame, in pixels of the upright frame (y grows downwards).
public struct Keypoint: Sendable {
    public var x: Double
    public var y: Double
    public var confidence: Double

    public init(x: Double, y: Double, confidence: Double) {
        self.x = x
        self.y = y
        self.confidence = confidence
    }
}

public struct JointSeries: Codable, Sendable {
    public var x: [Double] = []
    public var y: [Double] = []
    public var c: [Double] = []
    public init() {}
}

/// Raw pose estimation output for a whole video: the first of the two stages.
/// It is saved to disk so the signal processing can be re-run without re-reading the video.
public struct PoseTrack: Codable, Sendable {
    /// Presentation times of each analysed frame, in seconds, as stored in the video file.
    public var times: [Double] = []
    /// Size of the upright frame in pixels.
    public var imageWidth: Double
    public var imageHeight: Double
    public var nominalFPS: Double
    public var series: [String: JointSeries]

    public init(imageWidth: Double, imageHeight: Double, nominalFPS: Double) {
        self.imageWidth = imageWidth
        self.imageHeight = imageHeight
        self.nominalFPS = nominalFPS
        var s: [String: JointSeries] = [:]
        for j in Joint.allCases { s[j.rawValue] = JointSeries() }
        self.series = s
    }

    public var count: Int { times.count }

    /// Appends one frame. Joints missing from `points` are stored with confidence 0.
    public mutating func append(time: Double, points: [Joint: Keypoint]) {
        times.append(time)
        for j in Joint.allCases {
            let p = points[j]
            series[j.rawValue, default: JointSeries()].x.append(p?.x ?? 0)
            series[j.rawValue, default: JointSeries()].y.append(p?.y ?? 0)
            series[j.rawValue, default: JointSeries()].c.append(p?.confidence ?? 0)
        }
    }

    public func values(_ j: Joint) -> JointSeries {
        series[j.rawValue] ?? JointSeries()
    }
}

/// JSON helpers that keep NaN values (JSON has no NaN).
public enum MotionCoding {
    public static func encoder() -> JSONEncoder {
        let e = JSONEncoder()
        e.nonConformingFloatEncodingStrategy = .convertToString(positiveInfinity: "inf", negativeInfinity: "-inf", nan: "nan")
        return e
    }

    public static func decoder() -> JSONDecoder {
        let d = JSONDecoder()
        d.nonConformingFloatDecodingStrategy = .convertFromString(positiveInfinity: "inf", negativeInfinity: "-inf", nan: "nan")
        return d
    }

    public static func encode<T: Encodable>(_ value: T) -> Data {
        (try? encoder().encode(value)) ?? Data()
    }

    public static func decode<T: Decodable>(_ type: T.Type, from data: Data) -> T? {
        guard !data.isEmpty else { return nil }
        return try? decoder().decode(type, from: data)
    }
}

public enum Skeleton {
    public static let bones: [(Joint, Joint)] = [
        (.neck, .nose),
        (.leftShoulder, .rightShoulder),
        (.leftShoulder, .leftElbow), (.leftElbow, .leftWrist),
        (.rightShoulder, .rightElbow), (.rightElbow, .rightWrist),
        (.leftShoulder, .leftHip), (.rightShoulder, .rightHip),
        (.leftHip, .rightHip),
        (.leftHip, .leftKnee), (.leftKnee, .leftAnkle),
        (.rightHip, .rightKnee), (.rightKnee, .rightAnkle),
    ]

    public static func isHittingArm(_ j: Joint, side: Side) -> Bool {
        j == .shoulder(side) || j == .elbow(side) || j == .wrist(side)
    }
}

public enum Geometry {
    /// Angle at `b` formed by a-b-c, in degrees (0...180). NaN if any point is missing.
    public static func angle(_ a: Vec2, _ b: Vec2, _ c: Vec2) -> Double {
        guard a.isValid, b.isValid, c.isValid else { return .nan }
        let u = a - b
        let v = c - b
        let nu = u.length
        let nv = v.length
        guard nu > 1e-9, nv > 1e-9 else { return .nan }
        let cosv = max(-1, min(1, (u.x * v.x + u.y * v.y) / (nu * nv)))
        return acos(cosv) * 180 / Double.pi
    }
}
