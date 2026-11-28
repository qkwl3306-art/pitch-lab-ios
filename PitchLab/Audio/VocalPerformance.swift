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
        let span: Double = last.time - first.time
        let levels = segment.map(\.rmsDBFS)
        var ideal: [Double] = []
        ideal.reserveCapacity(segment.count)
        var levelSum: Double = 0
        var idealSum: Double = 0
        for reading in segment {
            let position: Double = 2 * (reading.time - first.time) / span
            let target: Double = 1 - abs(position - 1)
            ideal.append(target)
            levelSum += reading.rmsDBFS
            idealSum += target
        }
        let levelCenter: Double = levelSum / Double(segment.count)
        let idealCenter: Double = idealSum / Double(segment.count)
        var numerator: Double = 0
        var levelSquares: Double = 0
        var idealSquares: Double = 0
        for index in segment.indices {
            let levelDelta: Double = levels[index] - levelCenter
            let idealDelta: Double = ideal[index] - idealCenter
            numerator += levelDelta * idealDelta
            levelSquares += levelDelta * levelDelta
            idealSquares += idealDelta * idealDelta
        }
        let correlation: Double = numerator / sqrt(max(1e-12, levelSquares * idealSquares))
        let levelRange: Double = (levels.max() ?? -120) - (levels.min() ?? -120)
        let loudness: Double = min(1, max(0, (levelRange - 4) / 12))
        let cents = voiced.compactMap(\.cents).sorted()
        let pitchDrift = cents[(cents.count - 1) * 9 / 10] - cents[(cents.count - 1) / 10]
        let voicedFraction: Double = Double(voiced.count) / Double(segment.count)
        let coverage: Double = min(voicedFraction, VocalPerformance.coverage(voiced, during: span))
        let dynamicsScore: Double = 100 * max(0, correlation) * loudness * coverage
        let driftPenalty: Double = 0.30 * max(0, pitchDrift - 20)
        return vocalScore(dynamicsScore - driftPenalty)
    }

    static func bridge(_ readings: [VocalReading], passaggio: ClosedRange<Int>) -> Bridge? {
        let voiced: [(reading: VocalReading, cents: Double)] = readings.compactMap { reading in
            reading.cents.map { (reading, $0) }
        }
        guard let first = voiced.first, let last = voiced.last, voiced.count >= 12,
              last.reading.time - first.reading.time >= 0.45 else { return nil }
        let low = Double(passaggio.lowerBound) * 100
        let high = Double(passaggio.upperBound) * 100
        let focus = (low - 150)...(high + 150)
        let pitch = voiced.map { $0.cents }
        let crossed = (pitch.min() ?? low) <= low + 25 && (pitch.max() ?? high) >= high - 25
        var jumps = 0
        var dropouts = 0
        var reversals = 0
        var path: Double = 0
        var displacement: Double = 0
        var previousZoneChange: Double?
        for index in voiced.indices.dropFirst() {
            let start = voiced[index - 1]
            let end = voiced[index]
            guard min(start.cents, end.cents) <= focus.upperBound,
                  max(start.cents, end.cents) >= focus.lowerBound else { continue }

            let change: Double = end.cents - start.cents
            let magnitude: Double = abs(change)
            path += magnitude
            displacement += change
            if magnitude > 220 { jumps += 1 }

            // Compare consecutive in-zone changes even when intervening pairs are outside the focus.
            if let previousZoneChange, previousZoneChange * change < 0,
               abs(previousZoneChange) > 15, magnitude > 15 {
                reversals += 1
            }
            previousZoneChange = change

            let startTime: Double = start.reading.time
            let endTime: Double = end.reading.time
            let duration: Double = endTime - startTime
            let levelChange: Double = abs(start.reading.rmsDBFS - end.reading.rmsDBFS)
            if duration > 0.085 || levelChange > 12 {
                dropouts += 1
                continue
            }
            let levelFloor: Double = min(start.reading.rmsDBFS, end.reading.rmsDBFS) - 12
            for reading in readings where reading.time > startTime && reading.time < endTime {
                if reading.rmsDBFS < levelFloor {
                    dropouts += 1
                    break
                }
            }
        }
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
        var observed: Double = 0.02
        for index in readings.indices.dropFirst() {
            let interval: Double = readings[index].time - readings[index - 1].time
            observed += min(0.024, max(0, interval))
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
