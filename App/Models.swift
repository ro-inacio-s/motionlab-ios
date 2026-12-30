import Foundation
import SwiftData
import MotionCore

@Model
final class SessionRecord {
    var id: UUID = UUID()
    var date: Date = Date()
    var title: String = ""
    var strokeTypeRaw: String = StrokeType.forehand.rawValue
    /// A professional's video used to build references; left out of the evolution charts.
    var isReference: Bool = false
    var videoFileName: String = ""
    var trackFileName: String = ""
    var fps: Double = 0
    var timeScale: Double = 1
    var athleteHeight: Double = 1.75
    var sideRaw: String = Side.right.rawValue
    var scaleFromBody: Bool = true
    var notes: String = ""
    @Relationship(deleteRule: .cascade, inverse: \SwingRecord.session)
    var swings: [SwingRecord] = []

    init(title: String, strokeType: StrokeType, isReference: Bool) {
        self.id = UUID()
        self.date = Date()
        self.title = title
        self.strokeTypeRaw = strokeType.rawValue
        self.isReference = isReference
    }

    var strokeType: StrokeType { StrokeType(rawValue: strokeTypeRaw) ?? .forehand }
    var side: Side { Side(rawValue: sideRaw) ?? .right }
    var sortedSwings: [SwingRecord] { swings.sorted { $0.index < $1.index } }

    var displayTitle: String {
        if !title.isEmpty { return title }
        return "\(strokeType.label) · \(date.formatted(date: .abbreviated, time: .shortened))"
    }
}

@Model
final class SwingRecord {
    var id: UUID = UUID()
    var index: Int = 0
    var strokeTypeRaw: String = StrokeType.forehand.rawValue
    /// Times in the video file, for playback.
    var fileStartTime: Double = 0
    var fileContactTime: Double = 0
    var fileEndTime: Double = 0
    var metricsData: Data = Data()
    var motionData: Data = Data()
    var session: SessionRecord?

    init(index: Int, strokeType: StrokeType) {
        self.id = UUID()
        self.index = index
        self.strokeTypeRaw = strokeType.rawValue
    }

    var strokeType: StrokeType { StrokeType(rawValue: strokeTypeRaw) ?? .forehand }
    var metrics: SwingMetrics? { MotionCoding.decode(SwingMetrics.self, from: metricsData) }
    var motion: SwingMotion? { MotionCoding.decode(SwingMotion.self, from: motionData) }
}

/// A saved swing (usually a professional's) to compare against.
@Model
final class ReferenceRecord {
    var id: UUID = UUID()
    var name: String = ""
    var strokeTypeRaw: String = StrokeType.forehand.rawValue
    var createdAt: Date = Date()
    var metricsData: Data = Data()
    var motionData: Data = Data()

    init(name: String, strokeType: StrokeType, metricsData: Data, motionData: Data) {
        self.id = UUID()
        self.name = name
        self.strokeTypeRaw = strokeType.rawValue
        self.createdAt = Date()
        self.metricsData = metricsData
        self.motionData = motionData
    }

    var strokeType: StrokeType { StrokeType(rawValue: strokeTypeRaw) ?? .forehand }
    var metrics: SwingMetrics? { MotionCoding.decode(SwingMetrics.self, from: metricsData) }
    var motion: SwingMotion? { MotionCoding.decode(SwingMotion.self, from: motionData) }
}
