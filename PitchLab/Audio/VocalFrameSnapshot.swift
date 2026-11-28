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

/// One processor per practice tap. Sample history and DSP stay on the serial analysis queue.
final class PracticeVoiceFrameProcessor {
    static let hopSize = 1_024
    static let firstWindow = 2_048
    static let windowSize = 4_096

    private let sampleRate: Double
    private let analyzer = VocalAcousticsAnalyzer()
    private var ring = [Float](repeating: 0, count: PracticeVoiceFrameProcessor.windowSize)
    private var writeIndex = 0
    private var sampleCount = 0
    private var samplesInHop = 0
    private var previousSampleEnd: Int64?
    private var lastFrameTime: TimeInterval = -.infinity
    private var previousFrequency: Double?
    private var lastVoicedAt: TimeInterval?
    private var nextClosureAt: TimeInterval = 0

    init(sampleRate: Double) {
        self.sampleRate = sampleRate
    }

    func process(_ samples: [Float], bufferEndTime: TimeInterval, sampleTime: Int64?) -> [VocalFrameSnapshot] {
        if let sampleTime {
            if let previousSampleEnd, sampleTime != previousSampleEnd {
                sampleCount = 0
                samplesInHop = 0
                previousFrequency = nil
                lastVoicedAt = nil
                nextClosureAt = 0
            }
            previousSampleEnd = sampleTime + Int64(samples.count)
        } else {
            previousSampleEnd = nil
        }

        var frames: [VocalFrameSnapshot] = []
        for (index, sample) in samples.enumerated() {
            ring[writeIndex] = sample
            writeIndex = (writeIndex + 1) % Self.windowSize
            sampleCount = min(sampleCount + 1, Self.windowSize)
            samplesInHop += 1
            guard samplesInHop == Self.hopSize else { continue }
            samplesInHop = 0
            guard sampleCount >= Self.firstWindow else { continue }

            let time = max(lastFrameTime, bufferEndTime - Double(samples.count - index - 1) / sampleRate)
            lastFrameTime = time
            frames.append(analyze(at: time))
        }
        return frames
    }

    private func analyze(at time: TimeInterval) -> VocalFrameSnapshot {
        let start = (writeIndex + Self.windowSize - sampleCount) % Self.windowSize
        let end = start + sampleCount
        var window = Array(ring[start..<min(end, Self.windowSize)])
        if end > Self.windowSize { window.append(contentsOf: ring[..<writeIndex]) }
        let hop = Array(window.suffix(Self.hopSize))
        let level = VocalAcousticsAnalyzer.level(hop)
        let recentPitch = lastVoicedAt.map { time - $0 <= 0.08 } == true ? previousFrequency : nil

        var pitch: Double?
        if level > -57 {
            let full = PitchDetector.detectPracticeVoice(samples: window, sampleRate: sampleRate, previousFrequency: recentPitch)
            if sampleCount > Self.firstWindow && (recentPitch == nil || full == nil) {
                // A warm window may still contain silence when the singer first comes in.
                let onset = Array(window.suffix(Self.firstWindow))
                pitch = PitchDetector.detectPracticeVoice(samples: onset, sampleRate: sampleRate,
                                                          previousFrequency: recentPitch) ?? full
            } else {
                pitch = full
            }
            if pitch == nil {
                pitch = PitchDetector.detectPracticeVoice(samples: hop, sampleRate: sampleRate, previousFrequency: recentPitch)
            }
        }

        var closure: ClosureMetrics?
        if let pitch {
            previousFrequency = pitch
            lastVoicedAt = time
            if sampleCount == VocalAcousticsAnalyzer.frameSize, time >= nextClosureAt {
                closure = analyzer.closure(samples: window, sampleRate: sampleRate)
                nextClosureAt = time + 0.075
            }
        }
        let reading = VocalReading(time: time, pitchHz: pitch, rmsDBFS: level)
        let envelope = VocalEnvelopePoint(time: time, dbFS: level)
        return VocalFrameSnapshot(samples: hop, sampleRate: sampleRate, time: time, pitchHz: pitch,
                                  readings: [reading], envelope: [envelope], closure: closure)
    }
}
