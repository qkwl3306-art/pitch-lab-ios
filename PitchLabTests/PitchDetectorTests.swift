import Foundation
import XCTest
@testable import PitchLab

final class PitchDetectorTests: XCTestCase {
    func testDetectsA4Sine() {
        let rate = 44_100.0
        let samples = (0..<4_096).map { index in
            Float(sin(2 * Double.pi * 440 * Double(index) / rate))
        }
        let detected = PitchDetector.detect(samples: samples, sampleRate: rate)
        XCTAssertNotNil(detected)
        XCTAssertEqual(detected ?? 0, 440, accuracy: 3)
    }

    func testSilenceHasNoPitch() {
        XCTAssertNil(PitchDetector.detect(samples: Array(repeating: 0, count: 4_096), sampleRate: 44_100))
    }

    func testPracticeDetectorAcceptsSoftVoicedOnset() {
        let sampleRate = 48_000.0
        for count in [1_024, 2_048, 4_096] {
            let samples = softVoice(count: count, sampleRate: sampleRate, noise: 0.67)
            XCTAssertNil(PitchDetector.detect(samples: samples, sampleRate: sampleRate))
            XCTAssertEqual(PitchDetector.detectPracticeVoice(samples: samples, sampleRate: sampleRate) ?? 0,
                           220, accuracy: 4)
        }
    }

    func testShortPracticeWindowNeedsStrongerPeriodicity() {
        let rate = 48_000.0
        let samples = softVoice(count: 2_048, sampleRate: rate, noise: 0.74)
        let short = Array(samples.prefix(1_024))
        XCTAssertNil(PitchDetector.detectPracticeVoice(samples: short, sampleRate: rate))
        XCTAssertEqual(PitchDetector.detectPracticeVoice(samples: short, sampleRate: rate, previousFrequency: 220) ?? 0,
                       220, accuracy: 4)
        XCTAssertEqual(PitchDetector.detectPracticeVoice(samples: samples, sampleRate: rate) ?? 0, 220, accuracy: 4)
    }

    func testPracticeDetectorPrefersFundamentalAndUsesRecentPitchToResolveAnAmbiguousOctave() {
        let rate = 48_000.0
        let samples = (0..<4_096).map { index -> Float in
            let phase = 2 * Double.pi * 220 * Double(index) / rate
            return Float(0.22 * sin(phase) + sin(2 * phase))
        }
        XCTAssertEqual(PitchDetector.detectPracticeVoice(samples: samples, sampleRate: rate) ?? 0, 220, accuracy: 3)
        let ambiguous = (0..<4_096).map { index -> Float in
            let phase = 2 * Double.pi * 220 * Double(index) / rate
            return Float(0.12 * sin(phase) + sin(2 * phase))
        }
        XCTAssertEqual(PitchDetector.detectPracticeVoice(samples: ambiguous, sampleRate: rate) ?? 0, 440, accuracy: 4)
        XCTAssertEqual(PitchDetector.detectPracticeVoice(samples: ambiguous, sampleRate: rate,
                                                         previousFrequency: 220) ?? 0, 220, accuracy: 3)
        XCTAssertNil(PitchDetector.detectPracticeVoice(samples: Array(repeating: 0, count: 2_048), sampleRate: rate))
    }

    func testPracticeRingAnalyzesAtTwoHopsAndKeepsSlidingAcrossArbitraryTapLengths() {
        let rate = 48_000.0
        let processor = PracticeVoiceFrameProcessor(sampleRate: rate)
        func samples(_ range: Range<Int>) -> [Float] {
            range.map { index in
                let phase: Double = 2 * .pi * 220 * Double(index) / rate
                return Float(0.015 * sin(phase))
            }
        }
        func process(_ range: Range<Int>) -> [VocalFrameSnapshot] {
            processor.process(samples(range), bufferEndTime: 100 + Double(range.upperBound) / rate,
                              sampleTime: Int64(range.lowerBound))
        }
        XCTAssertTrue(process(0..<512).isEmpty)
        let first = process(512..<2_048)
        XCTAssertEqual(first.count, 1)
        XCTAssertEqual(first.first?.time ?? 0, 100 + 2_048 / rate, accuracy: 0.000_001)
        XCTAssertEqual(first.first?.pitchHz ?? 0, 220, accuracy: 3)
        let sliding = process(2_048..<6_144)
        XCTAssertEqual(sliding.count, 4)
        for (index, hop) in sliding.enumerated() {
            XCTAssertEqual(hop.samples.count, 1_024)
            XCTAssertEqual(hop.time, 100 + Double((index + 3) * 1_024) / rate, accuracy: 0.000_001)
            XCTAssertEqual(hop.pitchHz ?? 0, 220, accuracy: 3)
        }
        XCTAssertTrue(process(7_168..<8_192).isEmpty)
        XCTAssertEqual(process(8_192..<9_216).first?.pitchHz ?? 0, 220, accuracy: 3)
    }

    func testWarmSilenceDoesNotHideFirstVoicedHop() {
        let rate = 48_000.0
        let processor = PracticeVoiceFrameProcessor(sampleRate: rate)
        let quiet = processor.process(Array(repeating: 0, count: 4_096), bufferEndTime: 100, sampleTime: 0)
        XCTAssertEqual(quiet.count, 3)
        XCTAssertTrue(quiet.allSatisfy { $0.pitchHz == nil })
        let hum = (0..<1_024).map { index in
            let phase: Double = 2 * .pi * 220 * Double(index) / rate
            return Float(0.0034 * sin(phase))
        }
        let onset = processor.process(hum, bufferEndTime: 100 + 1_024 / rate, sampleTime: 4_096)
        XCTAssertEqual(onset.first?.pitchHz ?? 0, 220, accuracy: 4)
    }

    private func softVoice(count: Int, sampleRate: Double, noise: Double) -> [Float] {
        var seed: UInt32 = 21
        return (0..<count).map { index in
            let phase = 2 * Double.pi * 220 * Double(index) / sampleRate
            seed = 1_664_525 &* seed &+ 1_013_904_223
            let noiseSample = 2 * Double(seed) / Double(UInt32.max) - 1
            let tone: Double = sin(phase) + 0.22 * sin(2 * phase)
            let sample: Double = 0.0034 * (tone + noise * noiseSample)
            return Float(sample)
        }
    }
}
