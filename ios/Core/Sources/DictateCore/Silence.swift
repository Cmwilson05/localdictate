import Foundation

public enum Silence {
    public static let sampleRate = 16_000
    /// Window for the quietest-spot search: 100 ms.
    public static let windowSamples = 1_600
    /// Hop for the search: 10 ms.
    public static let hopSamples = 160

    /// Peak gate, same rule as FluidAudio's `isEffectivelySilent` (-60 dBFS, 1e-3).
    public static func isEffectivelySilent(_ samples: ArraySlice<Float>, peakThreshold: Float = 1e-3) -> Bool {
        guard !samples.isEmpty else { return true }
        var peak: Float = 0
        for s in samples {
            let a = abs(s)
            if a > peak { peak = a }
        }
        return peak < peakThreshold
    }

    /// Start index (absolute, into `samples`) of the quietest 100 ms window whose start lies in
    /// `range`. RMS over 1,600-sample windows, 160-sample hop. Ties go to the later window.
    /// Returns nil when the range cannot hold a window.
    public static func quietestWindowStart(in samples: [Float], range: Range<Int>) -> Int? {
        let lo = max(0, range.lowerBound)
        let hi = min(samples.count - windowSamples, range.upperBound - windowSamples)
        guard hi >= lo else { return nil }
        // Running sum of squares over the window, updated per hop.
        var best = lo
        var bestEnergy = Double.infinity
        var start = lo
        var energy = 0.0
        for i in start..<(start + windowSamples) { energy += Double(samples[i]) * Double(samples[i]) }
        while true {
            if energy <= bestEnergy {
                bestEnergy = energy
                best = start
            }
            let next = start + hopSamples
            if next > hi { break }
            for i in start..<next { energy -= Double(samples[i]) * Double(samples[i]) }
            for i in (start + windowSamples)..<(next + windowSamples) {
                energy += Double(samples[i]) * Double(samples[i])
            }
            if energy < 0 { energy = 0 }
            start = next
        }
        return best
    }

    /// The point to cut at inside `range`: the centre of the quietest 100 ms window.
    public static func quietestCutPoint(in samples: [Float], range: Range<Int>) -> Int? {
        quietestWindowStart(in: samples, range: range).map { $0 + windowSamples / 2 }
    }
}
