import Foundation

struct DynamicsAndBridgeMetrics {
    struct Bridge {
        let score: Double
        let pitchBreaks: Int
        let levelBreaks: Int
        let crossedZone: Bool
    }

    static func dynamics(_ readings: [VocalReading]) -> Double? {
        let voiced = readings.filter { $0.cents != nil }
        guard let first = voiced.first, let last = voiced.last,
              last.time - first.time >= 1.5 else { return nil }
        let segment = readings.filter { (first.time...last.time).contains($0.time) }
        let span = last.time - first.time
        let ideal = segment.map { 1 - abs(2 * ($0.time - first.time) / span - 1) }
        let levels = segment.map(\.rmsDBFS)
        let levelCenter = levels.reduce(0, +) / Double(levels.count)
        let idealCenter = ideal.reduce(0, +) / Double(ideal.count)
        let pairs = zip(levels, ideal).map { level, target in (level - levelCenter, target - idealCenter) }
        let numerator = pairs.reduce(0.0) { $0 + $1.0 * $1.1 }
        let lhs = pairs.reduce(0.0) { $0 + $1.0 * $1.0 }
        let rhs = pairs.reduce(0.0) { $0 + $1.1 * $1.1 }
        let correlation = numerator / sqrt(max(1e-12, lhs * rhs))
        let loudness = min(1, max(0, ((levels.max() ?? -120) - (levels.min() ?? -120) - 4) / 12))
        let cents = voiced.compactMap(\.cents).sorted()
        let pitchDrift = cents[(cents.count - 1) * 9 / 10] - cents[(cents.count - 1) / 10]
        let coverage = min(Double(voiced.count) / Double(segment.count), VocalPerformance.coverage(voiced, during: span))
        return vocalScore(100 * max(0, correlation) * loudness * coverage - 0.30 * max(0, pitchDrift - 20))
    }

    static func bridge(_ readings: [VocalReading], passaggio: ClosedRange<Int>) -> Bridge? {
        let voiced = readings.compactMap { reading in reading.cents.map { (reading, $0) } }
        guard let first = voiced.first, let last = voiced.last, voiced.count >= 12,
              last.0.time - first.0.time >= 0.45 else { return nil }
        let low = Double(passaggio.lowerBound) * 100
        let high = Double(passaggio.upperBound) * 100
        let focus = (low - 150)...(high + 150)
        let pitch = voiced.map { $0.1 }
        let crossed = (pitch.min() ?? low) <= low + 25 && (pitch.max() ?? high) >= high - 25
        var jumps = 0
        var dropouts = 0
        var path = 0.0
        var displacement = 0.0
        let zonePairs = zip(voiced, voiced.dropFirst()).filter { a, b in
            min(a.1, b.1) <= focus.upperBound && max(a.1, b.1) >= focus.lowerBound
        }
        for (a, b) in zonePairs {
            let change = b.1 - a.1
            path += abs(change)
            displacement += change
            if abs(change) > 220 { jumps += 1 }
            let between = readings.filter { $0.time > a.0.time && $0.time < b.0.time }
            if b.0.time - a.0.time > 0.085 || abs(a.0.rmsDBFS - b.0.rmsDBFS) > 12
                || between.contains(where: { $0.rmsDBFS < min(a.0.rmsDBFS, b.0.rmsDBFS) - 12 }) {
                dropouts += 1
            }
        }
        // A return sweep is valid too. Ignore smooth reversals and penalize local direction changes.
        let changes = zonePairs.map { start, end in end.1 - start.1 }
        let reversals = zip(changes, changes.dropFirst()).filter { a, b in a * b < 0 && abs(a) > 15 && abs(b) > 15 }.count
        let travel = min(1, max(abs(displacement), path / 2) / max(100, high - low))
        let result = 100 * travel - 30 * Double(jumps) - 25 * Double(dropouts) - 4 * Double(reversals)
        return Bridge(score: crossed ? vocalScore(result) : min(35, vocalScore(result)),
                      pitchBreaks: jumps, levelBreaks: dropouts, crossedZone: crossed)
    }
}

struct MelodyPerformance {
    let intonation: Double
    let rhythm: Double
}

struct FiveDimensionScore: Codable, Equatable {
    let intonation: Double?
    let rhythm: Double?
    let breath: Double?
    let closure: Double?
    let technique: Double?

    var values: [Double?] { [intonation, rhythm, breath, closure, technique] }

    static func measured(melody: MelodyPerformance?, mpt: Double?, closure: Double?, technique: Double?) -> Self {
        Self(intonation: melody.map { vocalScore($0.intonation) },
             rhythm: melody.map { vocalScore($0.rhythm) },
             breath: mpt.map { vocalScore(100 * $0 / 12) },
             closure: closure.map(vocalScore), technique: technique.map(vocalScore))
    }
}

enum VocalPerformance {
    static func coverage(_ readings: [VocalReading], during duration: Double) -> Double {
        guard duration > 0, !readings.isEmpty else { return 0 }
        let observed = zip(readings, readings.dropFirst()).reduce(0.02) { total, next in
            total + min(0.024, max(0, next.1.time - next.0.time))
        }
        return min(1, observed / duration)
    }

    static func melody(_ readings: [VocalReading], events: [ToneSequenceEvent]) -> MelodyPerformance {
        guard !events.isEmpty else { return MelodyPerformance(intonation: 0, rhythm: 0) }
        var intonation = 0.0
        var rhythm = 0.0
        for event in events {
            let target = Double(event.midi) * 100
            let start = event.onset
            let end = start + event.duration
            let within = readings.filter { $0.time >= start && $0.time < end && $0.cents != nil }
            let errors = within.compactMap { $0.cents.map { abs($0 - target) } }
            let observed = coverage(within, during: event.duration)
            let pitchQuality = errors.reduce(0) { $0 + vocalScore(100 - $1 * 1.25) } / Double(max(1, errors.count))
            intonation += pitchQuality * observed
            let timingMargin = min(0.21, event.duration * 0.5)
            let matching = readings.filter {
                $0.time >= start - timingMargin && $0.time < end &&
                    abs(($0.cents ?? -10_000) - target) <= 75
            }
            if let onset = matching.first?.time {
                let consistency = coverage(matching.filter { $0.time >= start }, during: event.duration)
                rhythm += vocalScore(100 * (1 - abs(onset - start) / timingMargin)) * consistency
            }
        }
        return MelodyPerformance(intonation: intonation / Double(events.count), rhythm: rhythm / Double(events.count))
    }

    static func stableHold(_ readings: [VocalReading]) -> Double {
        var start: Double?
        var previous: Double?
        var center: Double?
        var count = 0
        var longest = 0.0
        for reading in readings {
            guard let cents = reading.cents else {
                start = nil
                center = nil
                continue
            }
            if let last = previous, let anchor = center,
               reading.time - last <= 0.075, abs(cents - anchor) <= 45 {
                count += 1
                center = anchor + (cents - anchor) / Double(count)
            } else {
                start = reading.time
                center = cents
                count = 1
            }
            previous = reading.time
            if let start { longest = max(longest, reading.time - start + 0.02) }
        }
        return longest
    }

    static func steadiness(_ readings: [VocalReading]) -> Double? {
        let voiced = readings.filter { $0.cents != nil }
        guard let first = voiced.first, let last = voiced.last, last.time - first.time >= 0.75 else { return nil }
        let sorted = voiced.compactMap(\.cents).sorted()
        let span = sorted[(sorted.count - 1) * 9 / 10] - sorted[(sorted.count - 1) / 10]
        return vocalScore(100 - 1.6 * span) * coverage(voiced, during: last.time - first.time)
    }

    static func closureScore(_ metrics: [ClosureMetrics]) -> Double? {
        let evidence = metrics.filter { $0.state != .insufficientSignal && $0.confidence >= 0.25 }
        guard evidence.count >= 4, evidence.count * 2 >= metrics.count else { return nil }
        let values = evidence.compactMap { frame -> Double? in
            guard let hnr = frame.hnrDB, let difference = frame.h1MinusH2dB else { return nil }
            let balancePenalty = 4 * max(-4 - difference, difference - 8, 0)
            return vocalScore(35 + hnr * 3.3 - balancePenalty)
        }.sorted()
        return values.isEmpty ? nil : values[values.count / 2]
    }

    static func airflow(_ envelope: [VocalEnvelopePoint]) -> Double? {
        guard let first = envelope.first(where: { $0.dbFS > -48 }),
              let last = envelope.last(where: { $0.dbFS > -48 }),
              last.time - first.time >= 1 else { return nil }
        let active = envelope.filter { (first.time...last.time).contains($0.time) }
        let mean = active.map(\.dbFS).reduce(0, +) / Double(active.count)
        let spread = sqrt(active.reduce(0) { $0 + pow($1.dbFS - mean, 2) } / Double(active.count))
        return vocalScore(100 - 8 * spread)
    }
}
