import AVFoundation
import Combine
import Foundation
import XCTest
@testable import PitchLab

final class PhrasePracticeViewModelTests: XCTestCase {
    @MainActor
    func testStopClearsPreviousPhrasePresentation() {
        let model = PhrasePracticeViewModel(microphone: TestPitchCapture())
        model.begin(score: score, phrase: phrase, transposition: 0, mode: .wholePhrase)
        model.skipCurrent()
        model.stop()
        XCTAssertNil(model.targetNoteIndex)
        XCTAssertNil(model.targetName)
        XCTAssertTrue(model.skippedNoteIndices.isEmpty)
        XCTAssertTrue(model.readings.isEmpty)
    }

    @MainActor
    func testSkippedNotesWithoutPitchEvidenceArePendingRetry() {
        let model = PhrasePracticeViewModel(microphone: TestPitchCapture())
        model.begin(score: score, phrase: phrase, transposition: 0, mode: .wholePhrase)
        model.skipCurrent()
        model.skipCurrent()
        XCTAssertEqual(model.feedback?.notes.map(\.status), [.missed, .missed])
        model.stop()
    }

    @MainActor
    func testRepeatedBeginReusesActiveCapture() {
        let capture = TestPitchCapture()
        let model = PhrasePracticeViewModel(microphone: capture)
        model.begin(score: score, phrase: phrase, transposition: 0, mode: .wholePhrase)
        let stops = capture.stopCount
        model.skipCurrent()
        model.skipCurrent()
        model.begin(score: score, phrase: phrase, transposition: 0, mode: .noteByNote)
        XCTAssertEqual(capture.startCount, 1)
        XCTAssertEqual(capture.stopCount, stops)
        XCTAssertEqual(model.mode, .noteByNote)
        model.stop()
    }

    @MainActor
    func testCentsDisplayIsThrottledWhileEverySampleIsScored() {
        let capture = TestPitchCapture()
        var time = 100.0
        let model = PhrasePracticeViewModel(microphone: capture, now: { time })
        model.begin(score: score, phrase: phrase, transposition: 0, mode: .wholePhrase)
        var publications = 0
        let subscription = model.$targetCents.dropFirst().sink { _ in publications += 1 }
        for index in 0..<20 {
            time = 100 + Double(index) * 0.01
            capture.pitch.send(NoteMath.frequency(midi: 61))
        }
        XCTAssertEqual(publications, 1)
        time = 101
        capture.pitch.send(NoteMath.frequency(midi: 60))
        time = 101.26
        capture.pitch.send(NoteMath.frequency(midi: 60))
        XCTAssertEqual(model.targetNoteIndex, 1)
        subscription.cancel()
        model.stop()
    }

    @MainActor
    func testRestartResetsTraceClock() {
        let capture = TestPitchCapture()
        var time = 100.0
        let model = PhrasePracticeViewModel(microphone: capture, now: { time })
        model.begin(score: score, phrase: phrase, transposition: 0, mode: .wholePhrase)
        time = 160
        capture.pitch.send(NoteMath.frequency(midi: 61))
        model.restart()
        time = 160.2
        capture.pitch.send(NoteMath.frequency(midi: 61))
        XCTAssertEqual(model.readings.last?.time ?? -1, 0.2, accuracy: 0.0001)
        XCTAssertEqual(capture.startCount, 1)
        model.stop()
    }

    private var score: VocalScore {
        testScore
    }

    @MainActor
    func testHistoryRetryInitializesDisplayedPhraseAndPreservesPassedNotes() {
        let capture = TestPitchCapture()
        var time = 100.0
        let model = PhrasePracticeViewModel(microphone: capture, now: { time })
        let history = PhraseFeedback(notes: [
            NoteFeedback(noteIndex: 0, targetMIDI: 60, status: .missed, cents: nil),
            NoteFeedback(noteIndex: 1, targetMIDI: 62, status: .passed, cents: 0)
        ])
        model.retry(noteIndex: 0, score: score, phrase: phrase, transposition: 0,
                    mode: .wholePhrase, previousFeedback: history)
        XCTAssertEqual(model.targetName, "C4")
        capture.pitch.send(NoteMath.frequency(midi: 60))
        time += 0.3
        capture.pitch.send(NoteMath.frequency(midi: 60))
        XCTAssertTrue(model.feedback?.passed == true)
        XCTAssertEqual(capture.startCount, 1)
        model.stop()
        let nextPhrase = VocalPhrase(id: 1, noteRange: 1..<2, start: 1, end: 2, text: "Next")
        model.retry(noteIndex: 1, score: score, phrase: nextPhrase, transposition: -2,
                    mode: .noteByNote, previousFeedback: history)
        XCTAssertEqual(model.targetName, "C4")
        XCTAssertEqual(model.targetNoteIndex, 1)
        XCTAssertTrue(model.passedNoteIndices.isEmpty)
        model.stop()
    }

    @MainActor
    func testLiveModeChangeResetsSessionWithoutRestartingCapture() {
        let capture = TestPitchCapture()
        var time = 100.0
        let model = PhrasePracticeViewModel(microphone: capture, now: { time })
        model.begin(score: score, phrase: phrase, transposition: 0, mode: .noteByNote)
        model.changeMode(.wholePhrase)
        capture.pitch.send(NoteMath.frequency(midi: 60))
        time += 0.3
        capture.pitch.send(NoteMath.frequency(midi: 60))
        XCTAssertEqual(model.targetNoteIndex, 1)
        model.changeMode(.progressive)
        XCTAssertEqual(model.targetNoteIndex, 0)
        XCTAssertEqual(model.progressiveEndIndex, 0)
        XCTAssertTrue(model.passedNoteIndices.isEmpty)
        XCTAssertEqual(capture.startCount, 1)
        XCTAssertEqual(capture.stopCount, 0)
        model.stop()
    }

    @MainActor
    func testSkippedPitchFeedbackKeepsMeasuredDirectionAcrossSilence() {
        let capture = TestPitchCapture()
        var time = 100.0
        let model = PhrasePracticeViewModel(microphone: capture, now: { time })
        model.begin(score: score, phrase: phrase, transposition: 0, mode: .wholePhrase)
        capture.pitch.send(NoteMath.frequency(midi: 61))
        time += 0.2
        capture.pitch.send(nil)
        model.skipCurrent()
        capture.pitch.send(NoteMath.frequency(midi: 61))
        model.skipCurrent()
        XCTAssertEqual(model.feedback?.notes.map(\.status), [.high, .low])
        XCTAssertEqual(model.feedback?.notes[0].cents ?? 0, 100, accuracy: 0.001)
        XCTAssertEqual(model.feedback?.notes[1].cents ?? 0, -100, accuracy: 0.001)
        model.stop()
    }

    @MainActor
    func testNoteByNoteAutoAdvanceCanBeDisabled() {
        for enabled in [true, false] {
            let capture = TestPitchCapture()
            var time = 100.0
            let model = PhrasePracticeViewModel(microphone: capture, now: { time })
            model.autoAdvanceNoteByNote = enabled
            model.begin(score: score, phrase: phrase, transposition: 0, mode: .noteByNote)
            capture.pitch.send(NoteMath.frequency(midi: 60))
            time += 0.26
            capture.pitch.send(NoteMath.frequency(midi: 60))
            XCTAssertEqual(model.passedNoteIndices, [0])
            XCTAssertEqual(model.targetNoteIndex, enabled ? 1 : 0)
            XCTAssertEqual(model.placementAnchor?.targetNoteName, enabled ? "D4" : "C4")
            model.stop()
        }
    }

    @MainActor
    func testBeginAndRestartCreditPreRollTowardTheFirstNote() {
        let capture = FramePitchCapture()
        var time = 100.0
        let model = PhrasePracticeViewModel(microphone: capture, now: { time })
        let hz = NoteMath.frequency(midi: 60)
        for restarting in [false, true] {
            capture.preRoll = [frame(time - 0.21, hz), frame(time - 0.01, hz)]
            if restarting {
                model.restart()
            } else {
                model.begin(score: score, phrase: phrase, transposition: 0, mode: .wholePhrase)
            }
            XCTAssertEqual(model.targetNoteIndex, 0)
            XCTAssertEqual(model.holdProgress, 0.8, accuracy: 0.001)
            time += 0.045
            capture.pitch.send(hz)
            XCTAssertEqual(model.targetNoteIndex, 1)
            time += 1
        }
        XCTAssertEqual(capture.preRollRequests, [0.22, 0.22])
        XCTAssertEqual(capture.startCount, 1)
        model.stop()
    }

    @MainActor
    func testCueGuardRejectsSpeakerFramesAndResumesScoringAfterPlayback() {
        let capture = FramePitchCapture()
        let hz = NoteMath.frequency(midi: 60)
        var time = 100.0
        var cues: [Int] = []
        let model = PhrasePracticeViewModel(microphone: capture, now: { time },
                                           onPlayCue: { cues.append($0) })
        model.begin(score: score, phrase: phrase, transposition: 0, mode: .wholePhrase)
        model.playCurrentTargetCue()
        XCTAssertEqual(cues, [60])
        time = 100.05
        capture.pitch.send(hz)
        time = 100.35
        capture.frames.send(frame(time, hz, closure: VocalPlacementCoachTests.metrics(.pressed)))
        capture.pitch.send(hz)
        XCTAssertEqual(model.holdProgress, 0)
        XCTAssertNil(model.liveClosureState)
        XCTAssertNil(model.currentHz)
        time = 100.39
        capture.pitch.send(hz)
        time = 100.65
        capture.pitch.send(hz)
        XCTAssertEqual(model.targetNoteIndex, 1)
        model.stop()
    }

    @MainActor
    func testEarlySingingTakesPriorityOverAutomaticFirstCue() {
        let capture = FramePitchCapture()
        var cues: [Int] = []
        let model = PhrasePracticeViewModel(microphone: capture, now: { 100 },
                                           onPlayCue: { cues.append($0) })
        model.autoPlayCue = true
        capture.preRoll = [frame(99.95, NoteMath.frequency(midi: 60))]
        model.begin(score: score, phrase: phrase, transposition: 0, mode: .noteByNote)
        XCTAssertTrue(cues.isEmpty)
        XCTAssertEqual(model.currentHz, NoteMath.frequency(midi: 60))
        model.skipCurrent()
        XCTAssertEqual(cues, [62])
        model.stop()
    }

    @MainActor
    func testAutomaticCueSeparatesTwoIdenticalNotesWithoutScoringCueAudio() {
        let capture = TestPitchCapture()
        let hz = NoteMath.frequency(midi: 60)
        var time = 100.0
        var cues: [Int] = []
        let model = PhrasePracticeViewModel(microphone: capture, now: { time }, onPlayCue: { cues.append($0) })
        let melody = VocalScore(notes: [
            VocalNote(onset: 0, duration: 1, midi: 60, lyric: nil),
            VocalNote(onset: 1, duration: 1, midi: 60, lyric: nil)
        ], title: "Repeat")
        model.begin(score: melody, phrase: phrase, transposition: 0, mode: .noteByNote)
        model.autoPlayCue = true
        capture.pitch.send(hz)
        time = 100.26
        capture.pitch.send(hz)
        XCTAssertEqual(model.targetNoteIndex, 1)
        XCTAssertEqual(cues, [60])
        time = 100.60
        capture.pitch.send(hz)
        XCTAssertEqual(model.holdProgress, 0)
        time = 100.65
        capture.pitch.send(hz)
        time = 100.91
        capture.pitch.send(hz)
        XCTAssertTrue(model.feedback?.passed == true)
        model.stop()
    }

    @MainActor
    func testRestartRejectsPreRollCapturedDuringThePreviousCue() {
        let capture = FramePitchCapture()
        let hz = NoteMath.frequency(midi: 60)
        var time = 100.0
        let model = PhrasePracticeViewModel(microphone: capture, now: { time }, onPlayCue: { _ in })
        model.begin(score: score, phrase: phrase, transposition: 0, mode: .noteByNote)
        model.playCurrentTargetCue()
        time = 100.43
        capture.preRoll = [frame(100.22, hz), frame(100.35, hz)]
        model.restart()
        XCTAssertEqual(model.holdProgress, 0)
        XCTAssertNil(model.currentHz)
        capture.pitch.send(hz)
        time = 100.50
        capture.pitch.send(hz)
        XCTAssertEqual(model.targetNoteIndex, 0)
        model.stop()
    }

    @MainActor
    func testPlacementUpdatesWithLyricsTargetRangeAndAcousticFrames() {
        let capture = FramePitchCapture()
        var time = 100.0
        let model = PhrasePracticeViewModel(microphone: capture, now: { time })
        let melody = VocalScore(notes: [
            VocalNote(onset: 0, duration: 1, midi: 60, lyric: "你"),
            VocalNote(onset: 1, duration: 1, midi: 67, lyric: "好")
        ], title: "Test")
        model.vocalRange = VocalRange(low: 48, high: 64)
        model.begin(score: melody, phrase: phrase, transposition: 0, mode: .noteByNote)
        XCTAssertEqual(model.targetLyric, "你")
        XCTAssertEqual(model.placementAnchor?.zone, .passaggio)
        let hz = NoteMath.frequency(midi: 60)
        capture.frames.send(frame(time, hz, closure: VocalPlacementCoachTests.metrics(.pressed)))
        XCTAssertEqual(model.liveClosureState, .pressed)
        XCTAssertEqual(model.holdProgress, 0)
        capture.pitch.send(hz)
        XCTAssertEqual(model.livePlacementFeedback?.severity, .adjust)
        time += 0.26
        capture.pitch.send(hz)
        XCTAssertEqual(model.targetLyric, "好")
        XCTAssertEqual(model.placementAnchor?.zone, .headMix)
        XCTAssertNotNil(model.placementAnchor?.intervalJumpTip)
        XCTAssertNil(model.liveClosureState)
        model.stop()
    }

    @MainActor
    func testIdlePreviewKeepsCaptureWarm() {
        let capture = FramePitchCapture()
        let model = PhrasePracticeViewModel(microphone: capture)
        model.prewarmCapture()
        model.preview(score: score, phrase: phrase, transposition: 0)
        XCTAssertEqual(capture.prewarmCount, 1)
        XCTAssertEqual(capture.startCount, 0)
        XCTAssertEqual(capture.stopCount, 0)
        XCTAssertEqual(model.phase, .idle)
        XCTAssertNil(model.targetName)
        model.stop()
    }

    private func frame(_ time: TimeInterval, _ pitch: Double?, closure: ClosureMetrics? = nil) -> VocalFrameSnapshot {
        VocalFrameSnapshot(samples: [], sampleRate: 48_000, time: time, pitchHz: pitch,
                           readings: [], envelope: [], closure: closure)
    }

    private var testScore: VocalScore {
        VocalScore(notes: [60, 62].enumerated().map {
            VocalNote(onset: Double($0.offset), duration: 1, midi: $0.element, lyric: nil)
        }, title: "Test")
    }
    private var phrase: VocalPhrase {
        VocalPhrase(id: 0, noteRange: 0..<2, start: 0, end: 2, text: "Test")
    }
}

@MainActor
private final class FramePitchCapture: PracticePitchCapture {
    private let base = TestPitchCapture()
    let frames = PassthroughSubject<VocalFrameSnapshot?, Never>()
    var preRoll: [VocalFrameSnapshot] = []
    private(set) var preRollRequests: [TimeInterval] = []
    private(set) var prewarmCount = 0
    var startCount: Int { base.startCount }
    var stopCount: Int { base.stopCount }
    var pitch: PassthroughSubject<Double?, Never> { base.pitch }
    var status: MicrophonePitchService.Status { base.status }
    var statusPublisher: AnyPublisher<MicrophonePitchService.Status, Never> { base.statusPublisher }
    var pitchPublisher: AnyPublisher<Double?, Never> { base.pitchPublisher }
    var framePublisher: AnyPublisher<VocalFrameSnapshot?, Never> { frames.eraseToAnyPublisher() }
    func start(mode: AVAudioSession.Mode?) { base.start(mode: mode) }
    func stop() { base.stop() }
    func prewarm(mode: AVAudioSession.Mode?) { prewarmCount += 1 }
    func consumePreRollFrames(maxAge: TimeInterval) -> [VocalFrameSnapshot] {
        preRollRequests.append(maxAge)
        defer { preRoll = [] }
        return preRoll
    }
}

@MainActor
final class TestPitchCapture: PracticePitchCapture {
    let pitch = PassthroughSubject<Double?, Never>()
    private let statuses = CurrentValueSubject<MicrophonePitchService.Status, Never>(.idle)
    var status: MicrophonePitchService.Status { statuses.value }
    var statusPublisher: AnyPublisher<MicrophonePitchService.Status, Never> { statuses.eraseToAnyPublisher() }
    var pitchPublisher: AnyPublisher<Double?, Never> { pitch.eraseToAnyPublisher() }
    private(set) var startCount = 0
    private(set) var stopCount = 0
    func start(mode: AVAudioSession.Mode?) {
        startCount += 1
        statuses.send(.listening)
    }
    func stop() {
        stopCount += 1
        statuses.send(.idle)
    }
}
