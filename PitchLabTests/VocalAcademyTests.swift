import Foundation
import XCTest
@testable import PitchLab

final class VocalAcademyTests: XCTestCase {
    func testCurriculumAndDailyPlanAdaptToWeaknessMPTAndRange() {
        XCTAssertEqual(AcademyCurriculum.levels.map(\.number), Array(0...8))
        XCTAssertEqual(AcademyCurriculum.exams.map(\.level), Array(1...8))
        XCTAssertTrue(AcademyCurriculum.exams.allSatisfy { !$0.questions.isEmpty && !$0.tasks.isEmpty })
        let score = FiveDimensionScore(intonation: 96, rhythm: 90, breath: 18, closure: 70, technique: 82)
        let range = VocalRange(low: 57, high: 68)
        let plan = AcademyCurriculum.plan(scores: score, mpt: 4, range: range)
        XCTAssertEqual(plan.entries.first?.drill, .breath)
        XCTAssertTrue((15...25).contains(plan.minutes))
        XCTAssertTrue(plan.entries.compactMap(\.targetMIDI).allSatisfy { (57...68).contains($0) })
        XCTAssertLessThan(plan.entries[0].holdSeconds, AcademyCurriculum.plan(scores: score, mpt: 20, range: range).entries[0].holdSeconds)
    }

    func testExamRequiresEveryRecordedTaskAndBothSectionMinimums() throws {
        let exam = try XCTUnwrap(AcademyCurriculum.exams.last)
        let answers = exam.questions.map(\.correctIndex)
        let good = Array(repeating: 100.0, count: exam.tasks.count)
        XCTAssertNil(exam.grade(answers: answers, taskScores: []))
        XCTAssertEqual(exam.grade(answers: answers, taskScores: good)?.passed, true)
        XCTAssertEqual(exam.grade(answers: answers, taskScores: good.map { _ in 45 })?.passed, false)
        var failedTask = good
        failedTask[0] = 0
        XCTAssertEqual(exam.grade(answers: answers, taskScores: failedTask)?.passed, false)
        let wrongAnswers = exam.questions.map { ($0.correctIndex + 1) % $0.options.count }
        XCTAssertEqual(exam.grade(answers: wrongAnswers, taskScores: good)?.passed, false)
    }

    func testProgressAndAttemptsRoundTrip() throws {
        let range = VocalRange(low: 53, high: 72)
        let scores = FiveDimensionScore(intonation: 90, rhythm: 80, breath: 50, closure: 70, technique: 60)
        let profile = AcademyProfile(range: range, passaggio: 62, mpt: 8, earCorrect: 2, earTotal: 3, baseline: scores)
        var progress = AcademyProgress(profile: profile)
        let exam = AcademyCurriculum.exams[0]
        let result = try XCTUnwrap(exam.grade(answers: exam.questions.map(\.correctIndex), taskScores: exam.tasks.map { _ in 90 }))
        progress.attempts.append(result)
        let data = try JSONEncoder().encode(progress)
        let restored = try JSONDecoder().decode(AcademyProgress.self, from: data)
        XCTAssertEqual(restored, progress)
        XCTAssertEqual(restored.currentLevel, 2)
        XCTAssertEqual(restored.radarScores, scores)
    }

    func testScoreUsesCoverageTimingAndRealMeasurements() {
        let events = [ToneSequenceEvent(midi: 60, onset: 0, duration: 1)]
        let signal = (0..<50).map {
            VocalReading(time: Double($0) / 50, pitchHz: NoteMath.frequency(midi: 60), rmsDBFS: -24)
        }
        let measured = VocalPerformance.melody(signal, events: events)
        let missing = VocalPerformance.melody(Array(signal.suffix(2)), events: events)
        XCTAssertGreaterThan(measured.intonation, 95)
        XCTAssertGreaterThan(measured.rhythm, 95)
        XCTAssertLessThan(missing.intonation, 10)
        XCTAssertLessThan(missing.rhythm, 10)
        let radar = FiveDimensionScore.measured(melody: measured, mpt: 6, closure: nil, technique: 76)
        XCTAssertEqual(radar.breath, 50)
        XCTAssertNil(radar.closure)
        XCTAssertEqual(radar.technique, 76)
    }

    @MainActor
    func testStorePersistsNewMPTAndKeepsAttemptHistory() throws {
        let suite = "PitchLabTests.Academy." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = AcademyStore(defaults: defaults)
        let profile = AcademyProfile(range: VocalRange(low: 53, high: 72), passaggio: 62,
                                     mpt: 5, earCorrect: 3, earTotal: 3,
                                     baseline: .measured(melody: nil, mpt: 5, closure: 75, technique: 60))
        store.save(profile)
        let blueprint = AcademyCurriculum.exams[0]
        let attempt = try XCTUnwrap(blueprint.grade(answers: blueprint.questions.map(\.correctIndex),
                                                   taskScores: blueprint.tasks.map { _ in 90 }))
        store.save(attempt)
        let measured = FiveDimensionScore.measured(melody: nil, mpt: 9, closure: nil, technique: nil)
        store.save(AcademyPracticeRecord(drill: .sustain, score: 75, measurements: measured, mpt: 9))
        let restored = AcademyStore(defaults: defaults).progress
        XCTAssertEqual(restored.currentLevel, 2)
        XCTAssertEqual(restored.latestMPT, 9)
        XCTAssertEqual(restored.radarScores?.breath, 75)
        XCTAssertEqual(restored.radarScores?.closure, 75)
    }
}
