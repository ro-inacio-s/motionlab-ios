import Foundation

/// Signal processing helpers. Missing samples are NaN everywhere.
public enum Signal {

    // MARK: Statistics (non-finite values are ignored)

    public static func percentile(_ values: [Double], _ p: Double) -> Double {
        let s = values.filter { $0.isFinite }.sorted()
        guard !s.isEmpty else { return .nan }
        if s.count == 1 { return s[0] }
        let r = max(0, min(1, p / 100)) * Double(s.count - 1)
        let lo = Int(r.rounded(.down))
        let hi = min(s.count - 1, lo + 1)
        let f = r - Double(lo)
        return s[lo] + (s[hi] - s[lo]) * f
    }

    public static func median(_ values: [Double]) -> Double { percentile(values, 50) }

    public static func mean(_ values: [Double]) -> Double {
        let f = values.filter { $0.isFinite }
        guard !f.isEmpty else { return .nan }
        return f.reduce(0, +) / Double(f.count)
    }

    /// Sample standard deviation. 0 when there are fewer than two values.
    public static func std(_ values: [Double]) -> Double {
        let f = values.filter { $0.isFinite }
        guard f.count >= 2 else { return 0 }
        let m = f.reduce(0, +) / Double(f.count)
        let v = f.reduce(0) { $0 + ($1 - m) * ($1 - m) } / Double(f.count - 1)
        return v.squareRoot()
    }

    // MARK: Cleaning

    /// Hampel filter: marks as NaN the samples that are more than `nSigmas` robust
    /// standard deviations away from the median of their window. `floor` is the
    /// minimum deviation considered noise, so a still joint is not shredded.
    public static func hampel(_ x: [Double], halfWindow k: Int, nSigmas: Double = 3, floor: Double = 0) -> [Double] {
        let n = x.count
        guard n > 2, k > 0 else { return x }
        var out = x
        for i in 0..<n where x[i].isFinite {
            let lo = max(0, i - k)
            let hi = min(n - 1, i + k)
            let window = x[lo...hi].filter { $0.isFinite }
            if window.count < 3 { continue }
            let med = median(window)
            let mad = median(window.map { abs($0 - med) }) * 1.4826
            let threshold = nSigmas * max(mad, floor)
            if threshold > 0, abs(x[i] - med) > threshold {
                out[i] = .nan
            }
        }
        return out
    }

    /// Linearly fills interior gaps of at most `maxGap` samples. Longer gaps stay NaN.
    public static func interpolateGaps(_ x: [Double], maxGap: Int) -> [Double] {
        let n = x.count
        var out = x
        var i = 0
        while i < n {
            if x[i].isFinite {
                i += 1
                continue
            }
            let start = i
            while i < n && !x[i].isFinite { i += 1 }
            let end = i
            let length = end - start
            if start > 0 && end < n && length <= maxGap {
                let a = x[start - 1]
                let b = x[end]
                for j in start..<end {
                    let f = Double(j - start + 1) / Double(length + 1)
                    out[j] = a + (b - a) * f
                }
            }
        }
        return out
    }

    /// Ranges of consecutive finite samples.
    public static func finiteRuns(_ x: [Double]) -> [Range<Int>] {
        var runs: [Range<Int>] = []
        var start: Int? = nil
        for i in 0..<x.count {
            if x[i].isFinite {
                if start == nil { start = i }
            } else if let s = start {
                runs.append(s..<i)
                start = nil
            }
        }
        if let s = start { runs.append(s..<x.count) }
        return runs
    }

    // MARK: Butterworth filter

    /// Second order low-pass Butterworth coefficients (bilinear transform with pre-warping).
    public static func butterworth(cutoff: Double, fs: Double) -> (b: [Double], a: [Double]) {
        let fc = min(cutoff, 0.45 * fs)
        let k = tan(Double.pi * fc / fs)
        let q = 2.0.squareRoot()
        let norm = 1 / (1 + q * k + k * k)
        let b0 = k * k * norm
        let b = [b0, 2 * b0, b0]
        let a = [1, 2 * (k * k - 1) * norm, (1 - q * k + k * k) * norm]
        return (b, a)
    }

    /// Direct form filter, started in steady state for the first sample.
    public static func lfilter(b: [Double], a: [Double], _ x: [Double]) -> [Double] {
        guard let x0 = x.first else { return [] }
        var y = [Double](repeating: 0, count: x.count)
        var x1 = x0, x2 = x0, y1 = x0, y2 = x0
        for i in 0..<x.count {
            let v = b[0] * x[i] + b[1] * x1 + b[2] * x2 - a[1] * y1 - a[2] * y2
            y[i] = v
            x2 = x1
            x1 = x[i]
            y2 = y1
            y1 = v
        }
        return y
    }

    /// Zero-phase low-pass filter: a 2nd order Butterworth run forwards and backwards
    /// (4th order overall, with Winter's cut-off correction for the double pass).
    /// Each run of finite samples is filtered separately; NaN gaps are kept.
    public static func filtfilt(_ x: [Double], cutoff: Double, fs: Double) -> [Double] {
        guard fs > 0, cutoff > 0 else { return x }
        let (b, a) = butterworth(cutoff: cutoff / 0.802, fs: fs)
        var out = x
        for r in finiteRuns(x) where r.count >= 4 {
            let y = filtfiltRun(Array(x[r]), b: b, a: a)
            for (k, i) in r.enumerated() { out[i] = y[k] }
        }
        return out
    }

    static func filtfiltRun(_ x: [Double], b: [Double], a: [Double]) -> [Double] {
        let n = x.count
        guard n >= 4 else { return x }
        let pad = min(n - 1, 9)
        var ext: [Double] = []
        ext.reserveCapacity(n + 2 * pad)
        for i in stride(from: pad, to: 0, by: -1) { ext.append(2 * x[0] - x[i]) }
        ext.append(contentsOf: x)
        for i in 1...pad { ext.append(2 * x[n - 1] - x[n - 1 - i]) }
        var y = lfilter(b: b, a: a, ext)
        y.reverse()
        y = lfilter(b: b, a: a, y)
        y.reverse()
        return Array(y[pad..<(pad + n)])
    }

    // MARK: Derivatives and resampling

    /// Central difference using the real sample times.
    public static func derivative(_ x: [Double], times: [Double]) -> [Double] {
        let n = min(x.count, times.count)
        var d = [Double](repeating: .nan, count: x.count)
        guard n >= 2 else { return d }
        for i in 0..<n {
            let i0 = max(0, i - 1)
            let i1 = min(n - 1, i + 1)
            let dt = times[i1] - times[i0]
            if dt > 0, x[i0].isFinite, x[i1].isFinite {
                d[i] = (x[i1] - x[i0]) / dt
            }
        }
        return d
    }

    /// Linear resampling at `newTimes` (ascending). NaN outside the original range.
    public static func resample(_ x: [Double], times: [Double], at newTimes: [Double]) -> [Double] {
        let n = min(x.count, times.count)
        guard n > 0 else { return newTimes.map { _ in Double.nan } }
        var out: [Double] = []
        out.reserveCapacity(newTimes.count)
        var j = 0
        for t in newTimes {
            if t < times[0] - 1e-9 || t > times[n - 1] + 1e-9 {
                out.append(.nan)
                continue
            }
            if n == 1 {
                out.append(x[0])
                continue
            }
            while j < n - 2 && times[j + 1] < t { j += 1 }
            let t0 = times[j]
            let t1 = times[j + 1]
            let f = t1 > t0 ? max(0, min(1, (t - t0) / (t1 - t0))) : 0
            let a = x[j]
            let b = x[j + 1]
            if a.isFinite && b.isFinite {
                out.append(a + (b - a) * f)
            } else {
                out.append(f < 0.5 ? a : b)
            }
        }
        return out
    }
}
