import AVFoundation
import CoreGraphics
import ImageIO
import Vision
import MotionCore

struct VideoInfo {
    var fps: Double
    var duration: Double
    /// Upright frame size in pixels.
    var width: Double
    var height: Double
    var orientation: CGImagePropertyOrientation
}

enum PoseExtractorError: LocalizedError {
    case noVideoTrack
    case readerFailed(String)

    var errorDescription: String? {
        switch self {
        case .noVideoTrack: return "O arquivo não tem uma faixa de vídeo."
        case .readerFailed(let message): return "Não foi possível ler o vídeo: \(message)"
        }
    }
}

/// First stage of the analysis: Apple Vision body pose on every frame of the video.
enum PoseExtractor {

    static func info(url: URL) async throws -> (VideoInfo, AVAssetTrack, AVURLAsset) {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw PoseExtractorError.noVideoTrack
        }
        let (size, transform, rate) = try await track.load(.naturalSize, .preferredTransform, .nominalFrameRate)
        let duration = try await asset.load(.duration).seconds
        let (orientation, rotated) = orientationFor(transform)
        let w = Double(rotated ? size.height : size.width)
        let h = Double(rotated ? size.width : size.height)
        let info = VideoInfo(fps: Double(rate), duration: duration, width: abs(w), height: abs(h), orientation: orientation)
        return (info, track, asset)
    }

    static func orientationFor(_ t: CGAffineTransform) -> (CGImagePropertyOrientation, Bool) {
        if t.a == 0 && t.b == 1 && t.c == -1 && t.d == 0 { return (.right, true) }
        if t.a == 0 && t.b == -1 && t.c == 1 && t.d == 0 { return (.left, true) }
        if t.a == -1 && t.b == 0 && t.c == 0 && t.d == -1 { return (.down, false) }
        return (.up, false)
    }

    static func extract(url: URL, maxFPS: Double, progress: @escaping (Double) -> Void) async throws -> PoseTrack {
        let (videoInfo, track, asset) = try await info(url: url)
        return try await Task.detached(priority: .userInitiated) {
            try readPoses(asset: asset, track: track, info: videoInfo, maxFPS: maxFPS, progress: progress)
        }.value
    }

    private static func readPoses(asset: AVURLAsset, track: AVAssetTrack, info: VideoInfo, maxFPS: Double, progress: (Double) -> Void) throws -> PoseTrack {
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_420YpCbCr8BiPlanarFullRange)
        ])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw PoseExtractorError.readerFailed("formato não suportado") }
        reader.add(output)
        guard reader.startReading() else {
            throw PoseExtractorError.readerFailed(reader.error?.localizedDescription ?? "erro desconhecido")
        }

        let request = VNDetectHumanBodyPoseRequest()
        var result = PoseTrack(imageWidth: info.width, imageHeight: info.height, nominalFPS: info.fps)
        var previousCenter: CGPoint? = nil
        var frameIndex = 0
        let stride = max(1, Int((info.fps / max(maxFPS, 1)).rounded()))

        while reader.status == .reading {
            let finished: Bool = autoreleasepool {
                guard let sample = output.copyNextSampleBuffer() else { return true }
                let current = frameIndex
                frameIndex += 1
                if current % stride != 0 { return false }
                guard let pixelBuffer = CMSampleBufferGetImageBuffer(sample) else { return false }
                let time = CMSampleBufferGetPresentationTimeStamp(sample).seconds

                let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: info.orientation, options: [:])
                var points: [MotionCore.Joint: Keypoint] = [:]
                if (try? handler.perform([request])) != nil, let observations = request.results {
                    if let best = bestPerson(observations, previous: previousCenter, width: info.width, height: info.height) {
                        points = best.points
                        previousCenter = best.center
                    }
                }
                result.append(time: time, points: points)

                if current % 24 == 0, info.duration > 0 {
                    progress(min(0.99, time / info.duration))
                }
                return false
            }
            if finished { break }
        }

        if reader.status == .failed {
            throw PoseExtractorError.readerFailed(reader.error?.localizedDescription ?? "erro desconhecido")
        }
        progress(1)
        return result
    }

    private static let mapping: [(MotionCore.Joint, VNHumanBodyPoseObservation.JointName)] = [
        (.nose, .nose), (.neck, .neck),
        (.leftShoulder, .leftShoulder), (.rightShoulder, .rightShoulder),
        (.leftElbow, .leftElbow), (.rightElbow, .rightElbow),
        (.leftWrist, .leftWrist), (.rightWrist, .rightWrist),
        (.root, .root),
        (.leftHip, .leftHip), (.rightHip, .rightHip),
        (.leftKnee, .leftKnee), (.rightKnee, .rightKnee),
        (.leftAnkle, .leftAnkle), (.rightAnkle, .rightAnkle),
    ]

    private static func keypoints(_ observation: VNHumanBodyPoseObservation, width: Double, height: Double) -> [MotionCore.Joint: Keypoint] {
        guard let recognized = try? observation.recognizedPoints(.all) else { return [:] }
        var out: [MotionCore.Joint: Keypoint] = [:]
        for (joint, name) in mapping {
            guard let p = recognized[name], p.confidence > 0 else { continue }
            // Vision: normalised, origin at the bottom-left of the upright image.
            out[joint] = Keypoint(
                x: Double(p.location.x) * width,
                y: (1 - Double(p.location.y)) * height,
                confidence: Double(p.confidence)
            )
        }
        return out
    }

    /// The athlete: the biggest person in the first frame, then the one closest to the previous position.
    private static func bestPerson(_ observations: [VNHumanBodyPoseObservation], previous: CGPoint?, width: Double, height: Double) -> (points: [MotionCore.Joint: Keypoint], center: CGPoint)? {
        var best: (points: [MotionCore.Joint: Keypoint], center: CGPoint, score: Double)? = nil
        for observation in observations {
            let points = keypoints(observation, width: width, height: height)
            let confident = points.values.filter { $0.confidence >= 0.3 }
            guard confident.count >= 4 else { continue }
            let xs: [Double] = confident.map { $0.x }
            let ys: [Double] = confident.map { $0.y }
            let cx: Double = xs.reduce(0, +) / Double(xs.count)
            let cy: Double = ys.reduce(0, +) / Double(ys.count)
            let score: Double
            if let p = previous {
                let dx: Double = cx - Double(p.x)
                let dy: Double = cy - Double(p.y)
                score = -(dx * dx + dy * dy).squareRoot()
            } else {
                let spanX: Double = (xs.max() ?? 0) - (xs.min() ?? 0)
                let spanY: Double = (ys.max() ?? 0) - (ys.min() ?? 0)
                score = spanX * spanY
            }
            if best == nil || score > best!.score {
                best = (points, CGPoint(x: cx, y: cy), score)
            }
        }
        guard let b = best else { return nil }
        return (b.points, b.center)
    }
}
