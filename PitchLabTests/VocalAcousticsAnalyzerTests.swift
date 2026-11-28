import Foundation
import XCTest
@testable import PitchLab

final class VocalAcousticsAnalyzerTests: XCTestCase {
    func testHarmonicsAndNoiseSeparateThreeSyntheticPhonations() throws {
        let analyzer = VocalAcousticsAnalyzer()
        let breathy = analyzer.closure(samples: waveform([0.25, 0.055, 0.025], noise: 0.22), sampleRate: 48_000)
        let balanced = analyzer.closure(samples: waveform([0.25, 0.20, 0.095, 0.05], noise: 0.035), sampleRate: 48_000)
        let pressed = analyzer.closure(samples: waveform([0.14, 0.30, 0.20, 0.16, 0.12, 0.09, 0.06, 0.04], noise: 0.018), sampleRate: 48_000)
        XCTAssertEqual([breathy.state, balanced.state, pressed.state], [.breathy, .balanced, .pressed])
        XCTAssertEqual(try XCTUnwrap(balanced.f0), 234.375, accuracy: 2)
        XCTAssertEqual(balanced.harmonicsDBFS.count, 8)
        XCTAssertGreaterThan(try XCTUnwrap(breathy.h1MinusH2dB), try XCTUnwrap(balanced.h1MinusH2dB))
        XCTAssertGreaterThan(try XCTUnwrap(balanced.h1MinusH2dB), try XCTUnwrap(pressed.h1MinusH2dB))
        XCTAssertGreaterThan(try XCTUnwrap(balanced.hnrDB), try XCTUnwrap(breathy.hnrDB) + 8)
        XCTAssertEqual(analyzer.closure(samples: waveform([], noise: 0.25), sampleRate: 48_000).state, .insufficientSignal)
        XCTAssertEqual(analyzer.closure(samples: waveform([0.25], noise: 0), sampleRate: 48_000).state, .insufficientSignal)
        XCTAssertEqual(analyzer.closure(samples: [Float](repeating: 0, count: 4_096), sampleRate: 48_000).state, .insufficientSignal)
    }

    func testVibratoTrendTremoloWobbleAndGaps() throws {
        func result(_ rate: Double, _ extent: Double) -> VibratoMetrics? {
            VocalAcousticsAnalyzer().vibrato(readings { time in
                let phase: Double = 2 * .pi * rate * time
                return 20 * time + extent * sin(phase)
            })
        }
        let healthy = try XCTUnwrap(result(5.5, 45))
        XCTAssertEqual(healthy.state, .healthyVibrato)
        XCTAssertEqual(healthy.rateHz, 5.5, accuracy: 0.25)
        XCTAssertEqual(healthy.extentCents, 45, accuracy: 5)
        XCTAssertGreaterThan(healthy.regularity, 85)
        XCTAssertEqual(result(9.5, 45)?.state, .fastTremolo)
        XCTAssertEqual(result(5.5, 108)?.state, .wideWobble)
        XCTAssertEqual(result(0, 0)?.state, .straightTone)
        XCTAssertNil(VocalAcousticsAnalyzer().vibrato(readings { _ in 0 }.filter { !(0.6...1.1).contains($0.time) }))
    }

    func testDynamicsRequireDiamondAmplitudeAndSteadyPitch() {
        let diamond: (Double) -> Double = { -42 + 24 * (1 - abs($0 - 1)) }
        let perfect = DynamicsAndBridgeMetrics.dynamics(readings({ _ in 0 }, loudness: diamond))
        let drifting = DynamicsAndBridgeMetrics.dynamics(readings({ 120 * $0 }, loudness: diamond))
        let flat = DynamicsAndBridgeMetrics.dynamics(readings { _ in 0 })
        XCTAssertGreaterThan(perfect ?? 0, 95)
        XCTAssertLessThan(drifting ?? 100, 60)
        XCTAssertLessThan(flat ?? 100, 10)
    }

    func testPassaggioRequiresZoneCrossingAndPenalizesJumpsAndDropouts() throws {
        let zone = 63...65
        let smooth = readings { 400 * $0 }
        let jumped = readings { 400 * $0 + ($0 > 1 ? 1_200 : 0) }
        let levelBreak = readings({ 400 * $0 }, loudness: { $0 > 0.95 && $0 < 1.05 ? -60 : -25 })
        let clean = try XCTUnwrap(DynamicsAndBridgeMetrics.bridge(smooth, passaggio: zone))
        XCTAssertGreaterThan(clean.score, 95)
        XCTAssertTrue(clean.crossedZone)
        XCTAssertEqual(DynamicsAndBridgeMetrics.bridge(jumped, passaggio: zone)?.pitchBreaks, 1)
        XCTAssertGreaterThan(DynamicsAndBridgeMetrics.bridge(levelBreak, passaggio: zone)?.levelBreaks ?? 0, 0)
        XCTAssertLessThan(DynamicsAndBridgeMetrics.bridge(levelBreak, passaggio: zone)?.score ?? 100, 80)
        XCTAssertFalse(try XCTUnwrap(DynamicsAndBridgeMetrics.bridge(readings { 0 * $0 }, passaggio: zone)).crossedZone)
        let gap = smooth.filter { !(0.88...1.12).contains($0.time) }
        XCTAssertGreaterThan(DynamicsAndBridgeMetrics.bridge(gap, passaggio: zone)?.levelBreaks ?? 0, 0)
    }

    func testPassaggioCountsReversalAcrossPairsOutsideTheFocusZone() throws {
        let offsets: [Double] = [400, 380, 350, 310, 270, 230, 190, 160, 140, 120,
                                 140, 160, 200, 250, 300, 350, 400, 450, 500]
        let tonic = NoteMath.frequency(midi: 60)
        let sweep = offsets.enumerated().map { index, cents in
            let frequency = tonic * pow(2, cents / 1_200)
            return VocalReading(time: Double(index) * 0.04, pitchHz: frequency, rmsDBFS: -25)
        }
        let result = try XCTUnwrap(DynamicsAndBridgeMetrics.bridge(sweep, passaggio: 63...65))
        XCTAssertEqual(result.score, 96)
        XCTAssertEqual(result.pitchBreaks, 0)
        XCTAssertEqual(result.levelBreaks, 0)
        XCTAssertTrue(result.crossedZone)
    }

    func testOnsetIsMeasuredFromEnvelopeAndRequiresQuietLeadIn() {
        func rise(_ step: Double) -> [VocalEnvelopePoint] {
            (0..<24).map { i in
                let riseSteps = max(0, i - 3)
                let level: Double = -60 + step * Double(riseSteps)
                return VocalEnvelopePoint(time: 0.01 * Double(i), dbFS: min(-20, level))
            }
        }
        XCTAssertEqual(VocalOnset.measure(rise(4))?.state, .balanced)
        XCTAssertEqual(VocalOnset.measure(rise(2))?.state, .breathy)
        XCTAssertEqual(VocalOnset.measure(rise(40))?.state, .hard)
        XCTAssertNil(VocalOnset.measure(Array(rise(4).suffix(5))))
        let aQuietOnset = rise(4).map { VocalEnvelopePoint(time: $0.time, dbFS: $0.dbFS - 14) }
        XCTAssertEqual(VocalOnset.measure(aQuietOnset)?.state, .balanced)
    }

    func testRawSnapshotsKeepPitchSamplingFastEnoughForTremolo() throws {
        let sampleRate = 48_000.0
        let processor = VocalFrameProcessor()
        var phase = 0.0
        var readings: [VocalReading] = []
        for start in stride(from: 0, to: 120_000, by: 1_024) {
            let samples: [Float] = (start..<min(start + 1_024, 120_000)).map { index in
                let time = Double(index) / sampleRate
                let modulationPhase: Double = 2 * .pi * 9.5 * time
                let cents: Double = 50 * sin(modulationPhase)
                let hz: Double = 250 * pow(2, cents / 1_200)
                phase += 2 * .pi * hz / sampleRate
                let sample: Double = 0.25 * sin(phase) + 0.12 * sin(phase * 2)
                return Float(sample)
            }
            let snapshot = processor.process(samples, sampleRate: sampleRate, audioTime: 10 + Double(start) / sampleRate)
            XCTAssertEqual(snapshot.samples, samples)
            XCTAssertEqual(snapshot.sampleRate, sampleRate)
            readings.append(contentsOf: snapshot.readings)
        }
        XCTAssertGreaterThan(readings.count, 115)
        for index in readings.indices.dropFirst() {
            let spacing: Double = readings[index].time - readings[index - 1].time
            XCTAssertLessThan(abs(spacing - 0.02), 0.0001, "Reading \(index)")
        }
        let tremolo = try XCTUnwrap(VocalAcousticsAnalyzer().vibrato(readings))
        XCTAssertEqual(tremolo.state, .fastTremolo)
        XCTAssertEqual(tremolo.rateHz, 9.5, accuracy: 0.4)
    }

    private func waveform(_ levels: [Double], noise: Double) -> [Float] {
        var seed: UInt32 = 91
        return (0..<4_096).map { index in
            let phase = 2 * Double.pi * 234.375 * Double(index) / 48_000
            var harmonics: Double = 0
            for (offset, level) in levels.enumerated() {
                let harmonicPhase: Double = phase * Double(offset + 1)
                harmonics += level * sin(harmonicPhase)
            }
            seed = 1_664_525 &* seed &+ 1_013_904_223
            let noiseSample: Double = 2 * Double(seed) / Double(UInt32.max) - 1
            return Float(harmonics + noise * noiseSample)
        }
    }

    private func readings(_ cents: (Double) -> Double, loudness: (Double) -> Double = { _ in -25 }) -> [VocalReading] {
        (0...100).map { i in
            let time = Double(i) / 50
            return VocalReading(time: time, pitchHz: NoteMath.frequency(midi: 60) * pow(2, cents(time) / 1_200), rmsDBFS: loudness(time))
        }
    }
}
