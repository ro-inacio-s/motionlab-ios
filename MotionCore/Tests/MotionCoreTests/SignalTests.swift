import XCTest
@testable import MotionCore

final class SignalTests: XCTestCase {

    func testPercentileAndMedianIgnoreNaN() {
        XCTAssertEqual(Signal.median([3, .nan, 1, 2]), 2, accuracy: 1e-9)
        XCTAssertEqual(Signal.percentile([0, 10], 25), 2.5, accuracy: 1e-9)
        XCTAssertTrue(Signal.median([.nan]).isNaN)
    }

    func testButterworthHasUnitDCGain() {
        let (b, a) = Signal.butterworth(cutoff: 10, fs: 240)
        XCTAssertEqual(b.reduce(0, +) / a.reduce(0, +), 1, accuracy: 1e-9)
        let y = Signal.lfilter(b: b, a: a, [Double](repeating: 5, count: 50))
        XCTAssertEqual(y.last!, 5, accuracy: 1e-9)
    }

    func testFiltfiltKeepsSlowSignalWithoutDelay() {
        let fs = 240.0
        let t = (0..<480).map { Double($0) / fs }
        let x = t.map { sin(2 * Double.pi * 1 * $0) }
        let y = Signal.filtfilt(x, cutoff: 12, fs: fs)
        let mid = 60 // a peak of the sine (t = 0.25 s)
        XCTAssertEqual(y[mid], x[mid], accuracy: 0.02)
        // Zero phase: the peak stays at the same sample.
        let window = 40..<80
        let peak = window.max { y[$0] < y[$1] }!
        XCTAssertLessThanOrEqual(abs(peak - mid), 1)
    }

    func testFiltfiltRemovesFastNoise() {
        let fs = 240.0
        let x = (0..<480).map { sin(2 * Double.pi * 60 * Double($0) / fs) }
        let y = Signal.filtfilt(x, cutoff: 12, fs: fs)
        let rms = (y[50..<430].reduce(0) { $0 + $1 * $1 } / 380).squareRoot()
        XCTAssertLessThan(rms, 0.05)
    }

    func testFiltfiltKeepsGaps() {
        var x = (0..<100).map { Double($0) }
        x[50] = .nan
        let y = Signal.filtfilt(x, cutoff: 6, fs: 60)
        XCTAssertTrue(y[50].isNaN)
        XCTAssertTrue(y[10].isFinite)
    }

    func testHampelRemovesSpike() {
        var x = (0..<60).map { Double($0) * 0.5 }
        x[30] = 400
        let y = Signal.hampel(x, halfWindow: 5, nSigmas: 3)
        XCTAssertTrue(y[30].isNaN)
        XCTAssertEqual(y[29], x[29])
        XCTAssertEqual(y.filter { $0.isNaN }.count, 1)
    }

    func testHampelFloorKeepsStillJoint() {
        let x = (0..<60).map { 100 + ($0 % 2 == 0 ? 0.1 : -0.1) }
        let y = Signal.hampel(x, halfWindow: 5, nSigmas: 3, floor: 2)
        XCTAssertEqual(y.filter { $0.isNaN }.count, 0)
    }

    func testInterpolateGaps() {
        let x: [Double] = [0, .nan, .nan, 3, .nan, .nan, .nan, .nan, .nan, 9]
        let y = Signal.interpolateGaps(x, maxGap: 2)
        XCTAssertEqual(y[1], 1, accuracy: 1e-9)
        XCTAssertEqual(y[2], 2, accuracy: 1e-9)
        XCTAssertTrue(y[5].isNaN)
    }

    func testDerivative() {
        let t = (0..<10).map { Double($0) * 0.1 }
        let x = t.map { 3 * $0 }
        let d = Signal.derivative(x, times: t)
        for v in d { XCTAssertEqual(v, 3, accuracy: 1e-9) }
    }

    func testResample() {
        let t: [Double] = [0, 1, 2]
        let x: [Double] = [0, 10, 20]
        let y = Signal.resample(x, times: t, at: [0, 0.5, 1.5, 2, 3])
        XCTAssertEqual(y[1], 5, accuracy: 1e-9)
        XCTAssertEqual(y[2], 15, accuracy: 1e-9)
        XCTAssertEqual(y[3], 20, accuracy: 1e-9)
        XCTAssertTrue(y[4].isNaN)
    }

    func testCodingKeepsNaN() {
        let v = [Vec2(1, .nan)]
        let back = MotionCoding.decode([Vec2].self, from: MotionCoding.encode(v))
        XCTAssertEqual(back?.first?.x, 1)
        XCTAssertTrue(back?.first?.y.isNaN ?? false)
    }
}
