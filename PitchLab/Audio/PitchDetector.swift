import Accelerate
import Foundation

enum PitchDetector {
    static func detect(samples: [Float], sampleRate: Double) -> Double? {
        guard sampleRate > 0, samples.count >= 1_024 else { return nil }
        let count = min(samples.count, 4_096)
        let data = Array(samples.suffix(count)).map(Double.init)
        let mean = data.reduce(0, +) / Double(count)
        let centered = data.map { $0 - mean }
        let energy = centered.reduce(0) { $0 + $1 * $1 } / Double(count)
        guard energy > 0.000_01 else { return nil }

        let minLag = max(2, Int(sampleRate / 1_000))
        let maxLag = min(count / 2, Int(sampleRate / 80))
        guard minLag + 2 < maxLag else { return nil }
        var correlations = Array(repeating: 0.0, count: maxLag + 1)
        for lag in minLag...maxLag {
            var dot = 0.0
            var left = 0.0
            var right = 0.0
            for i in 0..<(count - lag) {
                let a = centered[i]
                let b = centered[i + lag]
                dot += a * b
                left += a * a
                right += b * b
            }
            correlations[lag] = dot / sqrt(max(left * right, 0.000_000_1))
        }
        for lag in (minLag + 1)..<maxLag {
            let peak = correlations[lag]
            if peak > 0.87, peak > correlations[lag - 1], peak >= correlations[lag + 1] {
                let a = correlations[lag - 1]
                let b = peak
                let c = correlations[lag + 1]
                let divisor = a - 2 * b + c
                let offset = abs(divisor) > 0.000_001 ? 0.5 * (a - c) / divisor : 0
                return sampleRate / (Double(lag) + offset)
            }
        }
        return nil
    }

    static func detectPracticeVoice(samples: [Float], sampleRate: Double, previousFrequency: Double? = nil) -> Double? {
        guard (8_000...192_000).contains(sampleRate), samples.count >= 1_024 else { return nil }
        let data = samples.suffix(4_096).map(Double.init)
        let count = data.count
        let mean = data.reduce(0, +) / Double(count)
        let centered = data.map { $0 - mean }
        var energy = [0.0]
        energy.reserveCapacity(count + 1)
        for sample in centered {
            energy.append(energy[energy.count - 1] + sample * sample)
        }
        let totalEnergy = energy[count]
        guard totalEnergy / Double(count) > 0.000_004 else { return nil }

        let minLag = max(2, Int(sampleRate / 1_000))
        let maxLag = min(count / 2, Int(sampleRate / 80))
        guard minLag < maxLag else { return nil }
        // Smooth each peak over the same small time span to suppress noise ripples.
        let halfWidth = max(1, Int(sampleRate / 12_000))
        let firstLag = minLag - 1 - halfWidth
        let lastLag = maxLag + 1 + halfWidth
        var raw = [Double](repeating: 0, count: lastLag + 1)
        centered.withUnsafeBufferPointer { buffer in
            guard let base = buffer.baseAddress else { return }
            for lag in firstLag...lastLag {
                var dot = 0.0
                vDSP_dotprD(base, 1, base + lag, 1, &dot, vDSP_Length(count - lag))
                let overlapEnergy = energy[count - lag] * (totalEnergy - energy[lag])
                raw[lag] = dot / sqrt(max(overlapEnergy, 1e-12))
            }
        }
        var correlations = [Double](repeating: 0, count: maxLag + 2)
        for lag in (minLag - 1)...(maxLag + 1) {
            let neighbors = (lag - halfWidth)...(lag + halfWidth)
            correlations[lag] = neighbors.reduce(0) { $0 + raw[$1] } / Double(neighbors.count)
        }
        let peaks = (minLag...maxLag).filter {
            correlations[$0 - 1] < correlations[$0] && correlations[$0] >= correlations[$0 + 1]
        }
        let floor = count >= 2_048 ? 0.72 : 0.76
        guard let best = peaks.map({ correlations[$0] }).max() else { return nil }
        let first = peaks.first { correlations[$0] > floor && correlations[$0] >= 0.92 * best }

        func frequency(at lag: Int) -> Double {
            let a = correlations[lag - 1], b = correlations[lag], c = correlations[lag + 1]
            let divisor = a - 2 * b + c
            let offset = abs(divisor) > 0.000_001 ? 0.5 * (a - c) / divisor : 0
            return sampleRate / (Double(lag) + offset)
        }
        if let previousFrequency, previousFrequency.isFinite, previousFrequency > 0 {
            for lag in peaks where correlations[lag] > 0.70 && correlations[lag] >= 0.90 * best {
                // A longer multiple needs extra evidence before it can override the first period.
                if let first, Double(lag) > 1.8 * Double(first),
                   correlations[lag] <= correlations[first] + 0.008 { continue }
                let candidate = frequency(at: lag)
                if abs(1_200 * log2(candidate / previousFrequency)) <= 150 { return candidate }
            }
        }
        return first.map { frequency(at: $0) }
    }
}
