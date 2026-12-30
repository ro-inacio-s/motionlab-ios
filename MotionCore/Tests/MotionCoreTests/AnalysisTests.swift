import XCTest
@testable import MotionCore

/// Builds a synthetic side-view video of a 1.75 m player (body height 700 px)
/// whose right arm swings twice, at t = 1.5 s and t = 4.0 s.
enum Synthetic {
    static let fps = 240.0
    static let duration = 5.5
    static let bodyPx = 700.0
    static let swingTimes = [1.5, 4.0]

    static func track(leftHanded: Bool = false, glitchAt: Int? = nil) -> PoseTrack {
        var track = PoseTrack(imageWidth: 1920, imageHeight: 1080, nominalFPS: fps)
        let h = bodyPx
        let groundY = 1000.0
        let cx = 900.0
        // Heights from the ground as fractions of body height.
        func y(_ f: Double) -> Double { groundY - f * h }

        let frames = Int(duration * fps)
        for f in 0..<frames {
            let t = Double(f) / fps
            var pts: [Joint: Keypoint] = [:]
            func set(_ j: Joint, _ x: Double, _ yy: Double) { pts[j] = Keypoint(x: x, y: yy, confidence: 0.9) }

            // Knees bend a little before each swing.
            var bend = 0.0
            for s in swingTimes { bend = max(bend, exp(-pow((t - (s - 0.3)) / 0.25, 2))) }
            let kneeShift = 40 * bend

            set(.nose, cx, y(0.91))
            set(.neck, cx, y(0.818))
            set(.leftShoulder, cx - 60, y(0.818))
            set(.rightShoulder, cx + 60, y(0.818))
            set(.root, cx, y(0.530))
            set(.leftHip, cx - 30, y(0.530))
            set(.rightHip, cx + 30, y(0.530))
            set(.leftKnee, cx - 30 + kneeShift, y(0.285))
            set(.rightKnee, cx + 30 + kneeShift, y(0.285))
            set(.leftAnkle, cx - 30, y(0.039))
            set(.rightAnkle, cx + 30, y(0.039))
            set(.leftElbow, cx - 70, y(0.65))
            set(.leftWrist, cx - 60, y(0.55))

            // Hitting arm: fast sweep from behind to in front at each swing time,
            // then a slow return before the next one.
            var angle = -1.2
            for s in swingTimes {
                let forward = 1 / (1 + exp(-(t - s) / 0.05))
                let back = 1 / (1 + exp(-(t - (s + 0.7)) / 0.3))
                angle += 2.4 * (forward - back)
            }
            let shoulder = (cx + 60, y(0.818))
            let elbow = (shoulder.0 + 0.19 * h * sin(angle), shoulder.1 + 0.19 * h * cos(angle) * 0.4 + 60)
            let wrist = (shoulder.0 + 0.33 * h * sin(angle), shoulder.1 + 0.33 * h * cos(angle) * 0.4 + 120)
            set(.rightElbow, elbow.0, elbow.1)
            set(.rightWrist, wrist.0, wrist.1)

            if let g = glitchAt, f == g {
                set(.rightWrist, 100, 100)
            }

            if leftHanded {
                var mirrored: [Joint: Keypoint] = [:]
                for (j, p) in pts { mirrored[j.mirrored] = Keypoint(x: 1920 - p.x, y: p.y, confidence: p.confidence) }
                pts = mirrored
            }
            track.append(time: t, points: pts)
        }
        return track
    }
}

final class AnalysisTests: XCTestCase {

    func testBodyScaleMatchesHeight() {
        let track = Synthetic.track()
        let p = TrackProcessor.process(track, config: AnalysisConfig())
        XCTAssertTrue(p.scaleFromBody)
        XCTAssertEqual(p.bodyHeightPixels, Synthetic.bodyPx, accuracy: Synthetic.bodyPx * 0.06)
        XCTAssertEqual(p.fps, Synthetic.fps, accuracy: 1)
    }

    func testDetectsBothSwingsOnTheRightSide() {
        let result = TennisAnalysis.run(Synthetic.track(), config: AnalysisConfig())
        XCTAssertEqual(result.side, .right)
        XCTAssertEqual(result.swings.count, 2)
        for (swing, expected) in zip(result.swings, Synthetic.swingTimes) {
            XCTAssertEqual(swing.strike.peakTime, expected, accuracy: 0.08)
            XCTAssertGreaterThan(swing.metrics.peakWristSpeed, 2.5)
            XCTAssertLessThan(swing.metrics.peakWristSpeed, 30)
            XCTAssertTrue(swing.metrics.elbowAngleAtContact.isFinite)
            XCTAssertGreaterThan(swing.metrics.kneeFlexion, 5)
            XCTAssertFalse(swing.motion.poses.isEmpty)
        }
    }

    func testLeftHandedIsMirrored() {
        let result = TennisAnalysis.run(Synthetic.track(leftHanded: true), config: AnalysisConfig())
        XCTAssertEqual(result.side, .left)
        XCTAssertEqual(result.swings.count, 2)
    }

    func testTrackingGlitchDoesNotCreateFakePeak() {
        let clean = TennisAnalysis.run(Synthetic.track(), config: AnalysisConfig())
        let glitched = TennisAnalysis.run(Synthetic.track(glitchAt: 600), config: AnalysisConfig())
        XCTAssertEqual(glitched.swings.count, clean.swings.count)
        let maxClean = clean.swings.map { $0.metrics.peakWristSpeed }.max()!
        let maxGlitch = glitched.swings.map { $0.metrics.peakWristSpeed }.max()!
        XCTAssertEqual(maxGlitch, maxClean, accuracy: maxClean * 0.1)
    }

    func testSlowMotionFactorScalesSpeed() {
        var config = AnalysisConfig()
        config.cutoffHz = 30
        let normal = TennisAnalysis.run(Synthetic.track(), config: config)
        config.timeScale = 2 // the file is twice as slow as real life
        let scaled = TennisAnalysis.run(Synthetic.track(), config: config)
        XCTAssertEqual(scaled.swings.count, normal.swings.count)
        XCTAssertEqual(scaled.swings.first!.metrics.peakWristSpeed,
                       normal.swings.first!.metrics.peakWristSpeed * 2,
                       accuracy: normal.swings.first!.metrics.peakWristSpeed * 0.15)
    }

    func testDTWIdenticalSwingsScore100() {
        let r = TennisAnalysis.run(Synthetic.track(), config: AnalysisConfig())
        let a = r.swings[0].motion
        let cmp = SwingComparator.compare(a, to: a)
        XCTAssertEqual(cmp.distance, 0, accuracy: 1e-9)
        XCTAssertEqual(cmp.score, 100, accuracy: 1e-6)
    }

    func testDTWSimilarSwingsScoreHigh() {
        let r = TennisAnalysis.run(Synthetic.track(), config: AnalysisConfig())
        let lefty = TennisAnalysis.run(Synthetic.track(leftHanded: true), config: AnalysisConfig())
        let cmp = SwingComparator.compare(r.swings[0].motion, to: lefty.swings[0].motion)
        XCTAssertGreaterThan(cmp.score, 80)
        XCTAssertFalse(cmp.path.isEmpty)
    }

    func testSessionSummary() {
        let r = TennisAnalysis.run(Synthetic.track(), config: AnalysisConfig())
        let s = SessionSummary(metrics: r.swings.map { $0.metrics })
        XCTAssertEqual(s.swingCount, 2)
        XCTAssertTrue(s.consistency.isFinite)
        XCTAssertGreaterThan(s.consistency, 50)
    }

    func testCoachAlwaysReturnsSomething() {
        let r = TennisAnalysis.run(Synthetic.track(), config: AnalysisConfig())
        XCTAssertFalse(TennisCoach.tips(for: r.swings[0].metrics, stroke: .forehand).isEmpty)
    }

    func testTrackCodingRoundTrip() {
        let t = Synthetic.track()
        let back = MotionCoding.decode(PoseTrack.self, from: MotionCoding.encode(t))
        XCTAssertEqual(back?.count, t.count)
    }
}
