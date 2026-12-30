import Foundation
import SwiftData
import MotionCore

/// Runs the two-stage analysis (Vision → MotionCore) and stores the session.
@MainActor
final class SessionBuilder: ObservableObject {
    enum Phase: Equatable {
        case idle
        case extracting(Double)
        case analyzing
        case done
        case failed(String)
    }

    @Published var phase: Phase = .idle

    var isBusy: Bool {
        switch phase {
        case .extracting, .analyzing: return true
        default: return false
        }
    }

    func run(videoURL: URL, title: String, stroke: StrokeType, isReference: Bool, timeScale: Double, context: ModelContext) async -> SessionRecord? {
        phase = .extracting(0)
        do {
            let fileName = try Storage.importVideo(from: videoURL)
            let storedURL = Storage.videoURL(fileName)
            let track = try await PoseExtractor.extract(url: storedURL, maxFPS: AppSettings.analysisMaxFPS) { value in
                Task { @MainActor [weak self] in
                    if case .extracting = self?.phase { self?.phase = .extracting(value) }
                }
            }
            phase = .analyzing

            let trackName = fileName + ".track.json"
            try Storage.saveTrack(track, name: trackName)
            let height = AppSettings.athleteHeight
            let config = AppSettings.analysisConfig(timeScale: timeScale, height: height)
            let result = await Task.detached(priority: .userInitiated) {
                TennisAnalysis.run(track, config: config)
            }.value

            let session = SessionRecord(title: title, strokeType: stroke, isReference: isReference)
            session.videoFileName = fileName
            session.trackFileName = trackName
            session.timeScale = timeScale
            session.athleteHeight = height
            context.insert(session)
            SessionBuilder.store(result, in: session, context: context)
            try? context.save()
            phase = .done
            return session
        } catch {
            phase = .failed(error.localizedDescription)
            return nil
        }
    }

    static func store(_ result: TennisAnalysisResult, in session: SessionRecord, context: ModelContext) {
        session.fps = result.processed.fps
        session.sideRaw = result.side.rawValue
        session.scaleFromBody = result.processed.scaleFromBody
        for (i, analyzed) in result.swings.enumerated() {
            let swing = SwingRecord(index: i + 1, strokeType: session.strokeType)
            swing.fileStartTime = analyzed.fileStart
            swing.fileContactTime = analyzed.fileContact
            swing.fileEndTime = analyzed.fileEnd
            swing.metricsData = MotionCoding.encode(analyzed.metrics)
            swing.motionData = MotionCoding.encode(analyzed.motion)
            context.insert(swing)
            session.swings.append(swing)
        }
    }

    /// Re-runs the second stage with the current settings, without reading the video again.
    static func reanalyze(_ session: SessionRecord, context: ModelContext) -> Bool {
        guard let track = Storage.loadTrack(name: session.trackFileName) else { return false }
        let previousTypes = Dictionary(uniqueKeysWithValues: session.swings.map { ($0.index, $0.strokeTypeRaw) })
        session.athleteHeight = AppSettings.athleteHeight
        let config = AppSettings.analysisConfig(timeScale: session.timeScale, height: session.athleteHeight)
        let result = TennisAnalysis.run(track, config: config)
        for swing in session.swings { context.delete(swing) }
        session.swings.removeAll()
        store(result, in: session, context: context)
        for swing in session.swings {
            if let raw = previousTypes[swing.index] { swing.strokeTypeRaw = raw }
        }
        try? context.save()
        return true
    }

    /// Processed track of a stored session, for drawing the skeleton over the video.
    static func processedTrack(for session: SessionRecord) -> ProcessedTrack? {
        guard let track = Storage.loadTrack(name: session.trackFileName) else { return nil }
        let config = AppSettings.analysisConfig(timeScale: session.timeScale, height: session.athleteHeight)
        return TrackProcessor.process(track, config: config)
    }

    static func delete(_ session: SessionRecord, context: ModelContext) {
        Storage.deleteFiles(of: session)
        context.delete(session)
        try? context.save()
    }
}
