import Foundation
import MotionCore

enum Storage {
    static var videosDirectory: URL { directory("Videos") }
    static var tracksDirectory: URL { directory("Tracks") }

    private static func directory(_ name: String) -> URL {
        let url = URL.documentsDirectory.appending(path: name, directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func videoURL(_ fileName: String) -> URL {
        videosDirectory.appending(path: fileName)
    }

    /// Copies a picked or recorded video into the app's storage and returns its file name.
    static func importVideo(from source: URL) throws -> String {
        let ext = source.pathExtension.isEmpty ? "mov" : source.pathExtension
        let name = "video-\(UUID().uuidString).\(ext)"
        let destination = videoURL(name)
        try FileManager.default.copyItem(at: source, to: destination)
        if source.path.hasPrefix(FileManager.default.temporaryDirectory.path) {
            try? FileManager.default.removeItem(at: source)
        }
        return name
    }

    static func saveTrack(_ track: PoseTrack, name: String) throws {
        try MotionCoding.encoder().encode(track).write(to: tracksDirectory.appending(path: name), options: .atomic)
    }

    static func loadTrack(name: String) -> PoseTrack? {
        guard let data = try? Data(contentsOf: tracksDirectory.appending(path: name)) else { return nil }
        return MotionCoding.decode(PoseTrack.self, from: data)
    }

    static func deleteFiles(of session: SessionRecord) {
        if !session.videoFileName.isEmpty { try? FileManager.default.removeItem(at: videoURL(session.videoFileName)) }
        if !session.trackFileName.isEmpty { try? FileManager.default.removeItem(at: tracksDirectory.appending(path: session.trackFileName)) }
    }
}

enum AppSettings {
    static let heightKey = "athleteHeight"
    static let handKey = "handedness"
    static let recordFPSKey = "recordFPS"
    static let analysisFPSKey = "analysisFPS"
    static let cutoffKey = "cutoffHz"
    static let confidenceKey = "minConfidence"

    static func double(_ key: String, _ fallback: Double) -> Double {
        UserDefaults.standard.object(forKey: key) as? Double ?? fallback
    }

    static var athleteHeight: Double { double(heightKey, 1.75) }
    static var recordFPS: Double { double(recordFPSKey, 240) }
    static var analysisMaxFPS: Double { double(analysisFPSKey, 240) }

    static func analysisConfig(timeScale: Double, height: Double? = nil) -> AnalysisConfig {
        var c = AnalysisConfig()
        c.athleteHeight = height ?? athleteHeight
        c.handedness = Handedness(rawValue: UserDefaults.standard.string(forKey: handKey) ?? "") ?? .auto
        c.cutoffHz = double(cutoffKey, 12)
        c.minConfidence = double(confidenceKey, 0.3)
        c.timeScale = timeScale
        return c
    }
}

extension Double {
    /// "12,3 m/s" in the user's locale, or "—" when missing.
    func display(_ digits: Int = 1, _ unit: String = "") -> String {
        guard isFinite else { return "—" }
        let number = formatted(.number.precision(.fractionLength(digits)))
        return unit.isEmpty ? number : "\(number) \(unit)"
    }
}

extension Bundle {
    var appVersion: String {
        let v = object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let b = object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        return "\(v) (\(b))"
    }
}
