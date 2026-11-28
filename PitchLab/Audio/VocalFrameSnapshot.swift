import Foundation

/// Immutable callback data. Waveform samples remain in memory and are never written to disk.
struct VocalFrameSnapshot {
    let samples: [Float]
    let sampleRate: Double
    let time: Double
    let pitchHz: Double?
    let readings: [VocalReading]
    let envelope: [VocalEnvelopePoint]
    let closure: ClosureMetrics?
}

/// One instance per installed tap. Called only on the microphone's serial analysis queue.
final class VocalFrameProcessor {
    private let analyzer = VocalAcousticsAnalyzer()
    private var tail: [Float] = []
    private var nextPitch: Double?
    private var nextEnvelope: Double?
    private var nextClosure: Double?
    private var previousEnd: Double?
    private var origin: Double?

    func process(_ samples: [Float], sampleRate: Double, audioTime: Double) -> VocalFrameSnapshot {
        if origin == nil { origin = audioTime }
        let time = audioTime - (origin ?? audioTime)
        if let previousEnd, abs(time - previousEnd) > 2 / sampleRate {
            tail = []
            nextPitch = nil
            nextEnvelope = nil
        }
        let available = tail + samples
        let start = time - Double(tail.count) / sampleRate
        let end = time + Double(samples.count) / sampleRate
        previousEnd = end
        let pitchSpan = Int((sampleRate * 0.032).rounded())
        let envelopeSpan = Int((sampleRate * 0.010).rounded())
        var pitchAt = nextPitch ?? (time + 0.032)
        var envelopeAt = nextEnvelope ?? (time + 0.010)
        var readings: [VocalReading] = []
        var envelope: [VocalEnvelopePoint] = []
        while pitchAt <= end + 0.5 / sampleRate {
            let upper = min(available.count, Int(((pitchAt - start) * sampleRate).rounded()))
            if upper >= pitchSpan, pitchSpan > 0 {
                let window = available[(upper - pitchSpan)..<upper]
                readings.append(VocalReading(time: pitchAt - 0.016,
                                             pitchHz: VocalAcousticsAnalyzer.pitch(window, sampleRate: sampleRate),
                                             rmsDBFS: VocalAcousticsAnalyzer.level(Array(window))))
            }
            pitchAt += 0.020
        }
        while envelopeAt <= end + 0.5 / sampleRate {
            let upper = min(available.count, Int(((envelopeAt - start) * sampleRate).rounded()))
            if upper >= envelopeSpan, envelopeSpan > 0 {
                let level = VocalAcousticsAnalyzer.level(Array(available[(upper - envelopeSpan)..<upper]))
                envelope.append(VocalEnvelopePoint(time: envelopeAt - 0.005, dbFS: level))
            }
            envelopeAt += 0.010
        }
        nextPitch = pitchAt
        nextEnvelope = envelopeAt
        let closure: ClosureMetrics?
        if available.count >= VocalAcousticsAnalyzer.frameSize, end >= (nextClosure ?? 0) {
            closure = analyzer.closure(samples: available, sampleRate: sampleRate)
            nextClosure = end + 0.075
        } else {
            closure = nil
        }
        tail = Array(available.suffix(max(pitchSpan, VocalAcousticsAnalyzer.frameSize)))
        return VocalFrameSnapshot(samples: samples, sampleRate: sampleRate, time: time,
                                  pitchHz: readings.last?.pitchHz, readings: readings, envelope: envelope, closure: closure)
    }
}
