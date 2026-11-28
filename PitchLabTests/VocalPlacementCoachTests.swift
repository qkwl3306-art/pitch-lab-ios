import XCTest
@testable import PitchLab

final class VocalPlacementCoachTests: XCTestCase {
    func testRegistersUseDefaultAndPersonalRangeBoundaries() {
        for (midi, zone) in [(56, VocalRegisterZone.chest), (57, .speechMix), (63, .speechMix),
                             (64, .passaggio), (68, .passaggio), (69, .headMix)] {
            XCTAssertEqual(VocalPlacementCoach.classifyRegister(midi: midi, vocalRange: nil), zone)
        }
        let range = VocalRange(low: 48, high: 68)
        for (midi, zone) in [(54, VocalRegisterZone.chest), (55, .speechMix), (62, .passaggio),
                             (65, .passaggio), (66, .headMix)] {
            XCTAssertEqual(VocalPlacementCoach.classifyRegister(midi: midi, vocalRange: range), zone)
        }
        XCTAssertEqual(VocalPlacementCoach.classifyRegister(midi: 64, vocalRange: VocalRange(low: 62, high: 69)), .passaggio)
    }

    func testAnchorCarriesLyricAndCuesBothLeapDirections() {
        let up = VocalPlacementCoach.anchorCue(targetMIDI: 64, previousMIDI: 59, lyric: "你", vocalRange: nil)
        let down = VocalPlacementCoach.anchorCue(targetMIDI: 64, previousMIDI: 69, lyric: nil, vocalRange: nil)
        XCTAssertEqual(up.targetNoteName, "E4")
        XCTAssertEqual(up.targetLyric, "你")
        XCTAssertNotNil(up.intervalJumpTip)
        XCTAssertNotNil(down.intervalJumpTip)
        XCTAssertNotEqual(up.intervalJumpTip, down.intervalJumpTip)
        XCTAssertNil(VocalPlacementCoach.anchorCue(targetMIDI: 64, previousMIDI: 60, lyric: " ", vocalRange: nil).intervalJumpTip)
    }

    func testLiveDiagnosisCombinesPitchDirectionWithClosureAndHNR() {
        func feedback(_ cents: Double?, _ state: VocalClosureState? = nil, hnr: Double? = nil) -> LivePlacementFeedback {
            VocalPlacementCoach.diagnoseLive(cents: cents, closure: state.map(Self.metrics), hnrDB: hnr, zone: .passaggio)
        }
        XCTAssertEqual(feedback(nil).severity, .adjust)
        XCTAssertEqual(feedback(28, .balanced).severity, .locked)
        XCTAssertEqual(feedback(0).severity, .locked)
        XCTAssertEqual(feedback(0, .pressed).severity, .adjust)
        XCTAssertEqual(feedback(0, .breathy).severity, .adjust)
        XCTAssertEqual(feedback(0, .balanced, hnr: 9).severity, .adjust)
        XCTAssertEqual(feedback(-50, .pressed).severity, .adjust)
        XCTAssertEqual(feedback(-51, .pressed).severity, .warning)
        XCTAssertEqual(feedback(51, .breathy).severity, .warning)
        XCTAssertNotEqual(feedback(-51, .pressed).detail, feedback(-51, .balanced).detail)
        XCTAssertNotEqual(feedback(51, .pressed).detail, feedback(51, .breathy).detail)
        XCTAssertNotEqual(feedback(-35).headline, feedback(35).headline)
    }

    static func metrics(_ state: VocalClosureState) -> ClosureMetrics {
        ClosureMetrics(f0: 261.63, harmonicsDBFS: [], h1MinusH2dB: nil, hnrDB: 20,
                       spectralTiltDB: nil, rmsDBFS: -24, state: state, confidence: 0.9)
    }
}
