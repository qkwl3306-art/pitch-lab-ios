import Accelerate
import Foundation

enum VocalClosureState: String, Codable {
    case breathy, balanced, pressed, insufficientSignal

    var label: String {
        switch self {
        case .breathy: AppLanguageStore.localized("偏虚漏气")
        case .balanced: AppLanguageStore.localized("平衡闭合")
        case .pressed: AppLanguageStore.localized("偏紧挤卡")
        case .insufficientSignal: AppLanguageStore.localized("等待稳定元音")
        }
    }
}

struct ClosureMetrics: Equatable {
    let f0: Double?
    let harmonicsDBFS: [Double?]
    let h1MinusH2dB: Double?
    let hnrDB: Double?
    let spectralTiltDB: Double?
    let rmsDBFS: Double
    let state: VocalClosureState
    let confidence: Double
    var onsetSlopeDBPerSec: Double? = nil

    static var disclaimer: String { AppLanguageStore.localized("声学闭合估算，非医疗喉镜诊断。元音、音高、麦克风和环境都会影响数值。") }
}

struct VocalEnvelopePoint {
    let time: Double
    let dbFS: Double
}

struct VocalReading {
    let time: Double
    let pitchHz: Double?
    let rmsDBFS: Double

    var cents: Double? {
        guard let pitchHz, pitchHz.isFinite, pitchHz > 0 else { return nil }
        return 6_900 + 1_200 * log2(pitchHz / 440)
    }
}

struct VocalOnset {
    enum State: Equatable {
        case breathy, balanced, hard

        var label: String {
            switch self {
            case .breathy: AppLanguageStore.localized("缓慢起音 · 可能漏气")
            case .balanced: AppLanguageStore.localized("平衡起音")
            case .hard: AppLanguageStore.localized("快速起音 · 可能偏硬")
            }
        }
    }

    let slopeDBPerSec: Double
    let state: State

    static func measure(_ envelope: [VocalEnvelopePoint]) -> Self? {
        let background = envelope.prefix(15).map(\.dbFS).sorted()
        guard background.count >= 5, let peak = envelope.map(\.dbFS).max() else { return nil }
        let floor = background[background.count / 5]
        guard peak > -49, peak - floor >= 17 else { return nil }
        let lower = max(floor + 6, peak - 23)
        let upper = max(lower + 9, peak - 7)
        guard let quiet = envelope.firstIndex(where: { $0.dbFS < lower }),
              let start = envelope.indices.dropFirst(quiet + 1).first(where: { envelope[$0].dbFS >= lower }),
              let finish = envelope.indices.dropFirst(start).first(where: { envelope[$0].dbFS >= upper })
        else { return nil }
        let quietTail = envelope[quiet..<start].suffix(3)
        guard quietTail.count == 3, quietTail.allSatisfy({ $0.dbFS < lower }),
              envelope[finish].time - envelope[start - 1].time <= 0.25,
              envelope[start].time - envelope[start - 1].time <= 0.035,
              envelope.count > finish + 3,
              envelope[(finish + 1)...(finish + 3)].allSatisfy({ $0.dbFS >= lower }) else { return nil }
        let elapsed = envelope[finish].time - envelope[start - 1].time
        guard elapsed > 0 else { return nil }
        let slope = (upper - lower) / elapsed
        return Self(slopeDBPerSec: slope, state: slope < 200 ? .breathy : slope > 850 ? .hard : .balanced)
    }
}

struct VibratoMetrics {
    enum State: Equatable {
        case healthyVibrato, fastTremolo, wideWobble, straightTone, irregular

        var label: String {
            switch self {
            case .healthyVibrato: AppLanguageStore.localized("目标范围内颤音")
            case .fastTremolo: AppLanguageStore.localized("偏快抖动")
            case .wideWobble: AppLanguageStore.localized("幅度过宽")
            case .straightTone: AppLanguageStore.localized("直音")
            case .irregular: AppLanguageStore.localized("颤音尚不均匀")
            }
        }
    }

    let rateHz: Double
    let extentCents: Double
    let regularity: Double
    let state: State

    var controlScore: Double {
        guard state != .straightTone else { return 0 }
        let rateError = max(4.5 - rateHz, rateHz - 7, 0)
        let extentError = max(30 - extentCents, extentCents - 80, 0)
        return vocalScore(regularity - 18 * rateError - 1.2 * extentError)
    }
}

final class VocalAcousticsAnalyzer {
    static let frameSize = 4_096
    private static let log2FrameSize: vDSP_Length = 12
    private let setup = vDSP_create_fftsetupD(VocalAcousticsAnalyzer.log2FrameSize, FFTRadix(kFFTRadix2))

    deinit {
        if let setup { vDSP_destroy_fftsetupD(setup) }
    }

    func closure(samples: [Float], sampleRate: Double, onset: VocalOnset? = nil) -> ClosureMetrics {
        let input = Array(samples.suffix(Self.frameSize)).map(Double.init)
        let rms = Self.level(input)
        let empty = ClosureMetrics(f0: nil, harmonicsDBFS: Array(repeating: nil, count: 8),
                                   h1MinusH2dB: nil, hnrDB: nil, spectralTiltDB: nil,
                                   rmsDBFS: rms, state: .insufficientSignal, confidence: 0,
                                   onsetSlopeDBPerSec: onset?.slopeDBPerSec)
        guard input.count == Self.frameSize, rms > -49,
              let period = Self.period(input, sampleRate: sampleRate) else { return empty }
        let spectrum = power(Self.centered(input))
        guard !spectrum.isEmpty else { return empty }
        let binHz = sampleRate / Double(Self.frameSize)
        let fundamental = period.hz
        let harmonics: [Double?] = (1...8).map { harmonic in
            let position = fundamental * Double(harmonic) / binHz
            guard position >= 2, position < Double(spectrum.count) else { return nil }
            let center = Int(position.rounded())
            let low = max(1, center - 1)
            let high = min(spectrum.count - 2, center + 1)
            guard low <= high, let peak = (low...high).max(by: { spectrum[$0] < spectrum[$1] }) else { return nil }
            let left = Self.db(spectrum[peak - 1])
            let mid = Self.db(spectrum[peak])
            let right = Self.db(spectrum[peak + 1])
            let offset = Self.peakOffset(left, mid, right)
            let gain = Double(Self.frameSize - 1) / 4 // Hann coherent gain for sine peak
            return mid - 0.25 * (left - right) * offset - 20 * log10(gain)
        }
        guard let h1 = harmonics[0], let h2 = harmonics[1] else { return empty }
        let last = min(spectrum.count - 1, Int(5_000 / binHz))
        var low = 0.0
        var brilliance = 0.0
        var harmonicPower = 0.0
        var noisePower = 0.0
        for bin in 1...last {
            let hz = Double(bin) * binHz
            let harmonic = (hz / fundamental).rounded()
            let value = spectrum[bin]
            if hz < 2_000 { low += value } else { brilliance += value }
            if hz < 70 { continue }
            if harmonic >= 1, abs(hz - harmonic * fundamental) <= min(1.55 * binHz, 0.22 * fundamental) {
                harmonicPower += value
            } else {
                noisePower += value
            }
        }
        let tilt = Self.db(low / max(brilliance, 1e-12))
        let rho = min(period.correlation, 0.999)
        let periodicHNR = Self.db(rho / (1 - rho))
        let spectralHNR = Self.db(harmonicPower / max(noisePower, 1e-12))
        let hnr = 0.65 * periodicHNR + 0.35 * spectralHNR
        let difference = h1 - h2
        let state: VocalClosureState
        if hnr < 3 || spectralHNR < 1 || difference > 32 {
            state = .insufficientSignal
        } else if difference > 8 || (hnr < 12 && difference > 2) {
            state = .breathy
        } else if difference < -4 && hnr >= 10 {
            state = .pressed
        } else {
            state = .balanced
        }
        let clarity = min(1, max(0, (period.correlation - 0.40) / 0.56))
        let audibility = min(1, max(0, (rms + 49) / 20))
        return ClosureMetrics(f0: fundamental, harmonicsDBFS: harmonics, h1MinusH2dB: difference,
                              hnrDB: hnr, spectralTiltDB: tilt, rmsDBFS: rms, state: state,
                              confidence: state == .insufficientSignal ? 0 : clarity * audibility,
                              onsetSlopeDBPerSec: onset?.slopeDBPerSec)
    }

    func vibrato(_ readings: [VocalReading]) -> VibratoMetrics? {
        guard let latest = readings.last?.time else { return nil }
        // Trim the outer edge of an already-voiced hold, preserving interior gaps.
        let recent = readings.filter { $0.time >= latest - 2.5 }
        guard let start = recent.firstIndex(where: { $0.cents != nil }),
              let end = recent.lastIndex(where: { $0.cents != nil }), end > start else { return nil }
        let voiced = recent[start...end].compactMap { reading in reading.cents.map { (reading.time, $0) } }
        guard let first = voiced.first, let last = voiced.last else { return nil }
        let span: Double = last.0 - first.0
        guard (1.49...2.51).contains(span), voiced.count >= Int(span * 22) else { return nil }
        for index in voiced.indices.dropFirst() {
            let interval: Double = voiced[index].0 - voiced[index - 1].0
            guard (0.000_001...0.072).contains(interval) else { return nil }
        }

        let rate = 50.0
        var cursor = 0
        let interpolated = (0...Int(span * rate)).map { index -> Double in
            let time = first.0 + Double(index) / rate
            while cursor + 1 < voiced.count - 1, voiced[cursor + 1].0 < time { cursor += 1 }
            let a = voiced[cursor]
            let b = voiced[cursor + 1]
            return a.1 + (b.1 - a.1) * (time - a.0) / (b.0 - a.0)
        }
        let midpoint = Double(interpolated.count - 1) / 2
        let average = interpolated.reduce(0, +) / Double(interpolated.count)
        var numerator = 0.0
        var denominator = 0.0
        for (index, value) in interpolated.enumerated() {
            let x = Double(index) - midpoint
            numerator += x * (value - average)
            denominator += x * x
        }
        let trend = numerator / denominator
        var detrended: [Double] = []
        detrended.reserveCapacity(interpolated.count)
        var squares: Double = 0
        for (index, value) in interpolated.enumerated() {
            let x: Double = Double(index) - midpoint
            let residual: Double = value - average - trend * x
            detrended.append(residual)
            squares += residual * residual
        }
        let extent: Double = sqrt(2 * squares / Double(detrended.count))
        guard extent >= 12 else {
            return VibratoMetrics(rateHz: 0, extentCents: extent, regularity: 0, state: .straightTone)
        }
        let spectrum = power(detrended, fftCount: 512)
        guard !spectrum.isEmpty else { return nil }
        let binHz = rate / 512
        let search = Int((2 / binHz).rounded(.up))...Int((18 / binHz).rounded(.down))
        guard let peak = search.max(by: { spectrum[$0] < spectrum[$1] }) else { return nil }
        let offset = Self.peakOffset(Self.db(spectrum[peak - 1]), Self.db(spectrum[peak]), Self.db(spectrum[peak + 1]))
        let fftRate = (Double(peak) + offset) * binHz
        var crossings: [Double] = []
        for i in 1..<detrended.count where detrended[i - 1] < 0 && detrended[i] >= 0 {
            let fraction = -detrended[i - 1] / (detrended[i] - detrended[i - 1])
            crossings.append((Double(i - 1) + fraction) / rate)
        }
        var periods: [Double] = []
        var periodSum: Double = 0
        for index in crossings.indices.dropFirst() {
            let interval: Double = crossings[index] - crossings[index - 1]
            periods.append(interval)
            periodSum += interval
        }
        let period: Double = periodSum / Double(max(1, periods.count))
        let crossingRate = period > 0 ? 1 / period : fftRate
        var squaredDeviations: Double = 0
        for interval in periods {
            let deviation: Double = interval - period
            squaredDeviations += pow(deviation, 2)
        }
        let variability: Double = periods.isEmpty ? 1 : sqrt(squaredDeviations / Double(periods.count)) / period
        let neighborhood = max(1, peak - 8)...min(spectrum.count - 1, peak + 8)
        let tonalFraction = spectrum[neighborhood].reduce(0, +) / max(spectrum.dropFirst().reduce(0, +), 1e-12)
        let agreement = min(1, abs(fftRate - crossingRate) / 2)
        let regularity = vocalScore(100 * tonalFraction * max(0, 1 - 2 * variability) * (1 - agreement))
        let measuredRate = periods.count >= 3 && agreement < 0.5 ? (fftRate + crossingRate) / 2 : fftRate
        let state: VibratoMetrics.State
        if extent > 90 && regularity >= 45 { state = .wideWobble }
        else if measuredRate > 7.5 && regularity >= 45 { state = .fastTremolo }
        else if (4.5...7).contains(measuredRate), (30...80).contains(extent), regularity >= 60 { state = .healthyVibrato }
        else { state = .irregular }
        return VibratoMetrics(rateHz: measuredRate, extentCents: extent, regularity: regularity, state: state)
    }

    static func pitch(_ samples: ArraySlice<Float>, sampleRate: Double) -> Double? {
        let data = samples.map(Double.init)
        guard level(data) > -49, let peak = period(data, sampleRate: sampleRate),
              peak.correlation >= 0.53 else { return nil }
        return peak.hz
    }

    static func level<T: BinaryFloatingPoint>(_ samples: [T]) -> Double {
        guard !samples.isEmpty, samples.allSatisfy({ $0.isFinite }) else { return -120 }
        var power: Double = 0
        for sample in samples {
            let value = Double(sample)
            power += value * value
        }
        return db(power / Double(samples.count))
    }

    private static func period(_ samples: [Double], sampleRate: Double) -> (hz: Double, correlation: Double)? {
        guard sampleRate.isFinite, (8_000...192_000).contains(sampleRate) else { return nil }
        let data = centered(samples)
        let minLag = max(2, Int(sampleRate / 1_300))
        let maxLag = min(data.count / 2, Int(sampleRate / 65))
        guard maxLag > minLag + 2 else { return nil }
        var sum = [0.0]
        sum.reserveCapacity(data.count + 1)
        for value in data { sum.append(sum[sum.count - 1] + value * value) }
        var correlation = [Double](repeating: 0, count: maxLag + 1)
        data.withUnsafeBufferPointer { pointer in
            guard let base = pointer.baseAddress else { return }
            for lag in minLag...maxLag {
                var dot = 0.0
                vDSP_dotprD(base, 1, base + lag, 1, &dot, vDSP_Length(data.count - lag))
                correlation[lag] = dot / sqrt(max(1e-12, sum[data.count - lag] * (sum[data.count] - sum[lag])))
            }
        }
        // Smoothing prevents noise ripples from being mistaken for the first periodic peak.
        let halfWidth = max(1, Int(sampleRate / 12_000))
        var smoothed = correlation
        for lag in minLag...maxLag {
            let neighborhood = max(minLag, lag - halfWidth)...min(maxLag, lag + halfWidth)
            smoothed[lag] = neighborhood.reduce(0) { $0 + correlation[$1] } / Double(neighborhood.count)
        }
        let peaks = ((minLag + 1)..<maxLag).filter {
            smoothed[$0] > smoothed[$0 - 1] && smoothed[$0] >= smoothed[$0 + 1]
        }
        let threshold = max(0.42, 0.92 * (peaks.map { smoothed[$0] }.max() ?? 0))
        guard let lag = peaks.first(where: { smoothed[$0] >= threshold }) else { return nil }
        let offset = peakOffset(smoothed[lag - 1], smoothed[lag], smoothed[lag + 1])
        return (sampleRate / (Double(lag) + offset), correlation[lag])
    }

    private static func centered(_ data: [Double]) -> [Double] {
        let mean = data.reduce(0, +) / Double(max(1, data.count))
        return data.map { $0 - mean }
    }

    private func power(_ samples: [Double], fftCount: Int = frameSize) -> [Double] {
        guard let setup, samples.count > 1, samples.count <= fftCount else { return [] }
        let log2Count = vDSP_Length(fftCount.trailingZeroBitCount)
        var real = [Double](repeating: 0, count: fftCount)
        var imaginary = real
        for (index, sample) in samples.enumerated() {
            real[index] = sample * (0.5 - 0.5 * cos(2 * .pi * Double(index) / Double(samples.count - 1)))
        }
        real.withUnsafeMutableBufferPointer { re in
            imaginary.withUnsafeMutableBufferPointer { im in
                guard let r = re.baseAddress, let i = im.baseAddress else { return }
                var split = DSPDoubleSplitComplex(realp: r, imagp: i)
                vDSP_fft_zipD(setup, &split, 1, log2Count, FFTDirection(FFT_FORWARD))
            }
        }
        return (0..<(fftCount / 2)).map { real[$0] * real[$0] + imaginary[$0] * imaginary[$0] }
    }

    private static func peakOffset(_ a: Double, _ b: Double, _ c: Double) -> Double {
        let curvature = a - 2 * b + c
        return abs(curvature) > 1e-9 ? min(0.5, max(-0.5, 0.5 * (a - c) / curvature)) : 0
    }

    private static func db(_ ratio: Double) -> Double { 10 * log10(max(1e-12, ratio)) }
}

func vocalScore(_ value: Double) -> Double {
    value.isFinite ? min(100, max(0, value)) : 0
}
