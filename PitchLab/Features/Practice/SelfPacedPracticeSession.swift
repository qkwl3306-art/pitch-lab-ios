import Foundation

enum SelfPacedPracticeMode: String, CaseIterable, Identifiable {
    case noteByNote
    case progressive
    case wholePhrase

    var id: String { rawValue }

    var title: String {
        switch self {
        case .noteByNote: AppLanguageStore.localized("逐音练习")
        case .progressive: AppLanguageStore.localized("递进练句")
        case .wholePhrase: AppLanguageStore.localized("整句跟唱")
        }
    }
}

struct SelfPacedPitchUpdate: Equatable {
    let cents: Double?
    let didPass: Bool
    let didExpandStage: Bool
    let didCompletePhrase: Bool
}

struct SelfPacedPracticeSession {
    let noteRange: Range<Int>
    let mode: SelfPacedPracticeMode

    private(set) var currentNoteIndex: Int?
    private(set) var progressiveEndIndex: Int?
    private(set) var passedNoteIndices: Set<Int> = []
    private(set) var skippedNoteIndices: Set<Int> = []

    private var stablePitchSince: TimeInterval?
    private var lastAccurateSampleAt: TimeInterval?
    private var hasMicroDropout = false
    private var lastObservationAt: TimeInterval?
    private var currentNotePassed = false
    private var lastPassedTargetMIDI: Int?
    private var observedPitchBreakSinceLastPass = true
    private var isRetrying = false
    private var attemptedRetryIndices: Set<Int> = []

    private let accuracyToleranceCents = 50.0
    private let stablePitchDuration = 0.25
    private let maxMicroDropout: TimeInterval = 0.08

    init(noteRange: Range<Int>, mode: SelfPacedPracticeMode,
         passed: Set<Int> = [], skipped: Set<Int> = []) {
        self.noteRange = noteRange
        self.mode = mode
        passedNoteIndices = passed.intersection(Set(noteRange))
        skippedNoteIndices = skipped.intersection(Set(noteRange)).subtracting(passedNoteIndices)
        currentNoteIndex = noteRange.isEmpty ? nil : noteRange.lowerBound
        progressiveEndIndex = mode == .progressive && !noteRange.isEmpty ? noteRange.lowerBound : nil
    }

    var isComplete: Bool { currentNoteIndex == nil }

    var holdProgress: Double {
        if currentNotePassed { return 1 }
        guard let stablePitchSince, let lastAccurateSampleAt else { return 0 }
        return min(1, max(0, (lastAccurateSampleAt - stablePitchSince) / stablePitchDuration))
    }

    var unresolvedNoteIndices: Set<Int> {
        Set(noteRange).subtracting(passedNoteIndices)
    }

    mutating func observe(frequency: Double?, targetMIDI: Int, at time: TimeInterval) -> SelfPacedPitchUpdate {
        guard let currentNoteIndex, time.isFinite else { return emptyUpdate }

        if let lastObservationAt, time < lastObservationAt {
            resetHold()
        }
        lastObservationAt = time

        let cents: Double?
        if let frequency, frequency.isFinite, frequency > 0 {
            let measuredCents = NoteMath.cents(frequency: frequency, midi: targetMIDI)
            cents = measuredCents.isFinite ? measuredCents : nil
        } else {
            cents = nil
        }

        guard let cents, abs(cents) <= accuracyToleranceCents else {
            if stablePitchSince != nil, let lastAccurateSampleAt, time <= lastAccurateSampleAt + maxMicroDropout {
                hasMicroDropout = true
            } else {
                resetHold()
            }
            observedPitchBreakSinceLastPass = true
            return SelfPacedPitchUpdate(cents: cents, didPass: false,
                                        didExpandStage: false, didCompletePhrase: false)
        }

        if currentNotePassed {
            return SelfPacedPitchUpdate(cents: cents, didPass: false,
                                        didExpandStage: false, didCompletePhrase: false)
        }

        if targetMIDI == lastPassedTargetMIDI, !observedPitchBreakSinceLastPass {
            resetHold()
            return SelfPacedPitchUpdate(cents: cents, didPass: false,
                                        didExpandStage: false, didCompletePhrase: false)
        }

        if hasMicroDropout, let lastAccurateSampleAt, let stablePitchSince {
            let gap = time - lastAccurateSampleAt
            if time <= lastAccurateSampleAt + maxMicroDropout {
                self.stablePitchSince = stablePitchSince + gap
            } else {
                resetHold()
            }
        }
        hasMicroDropout = false
        if stablePitchSince == nil { stablePitchSince = time }
        lastAccurateSampleAt = time
        guard let stablePitchSince, time - stablePitchSince >= stablePitchDuration else {
            return SelfPacedPitchUpdate(cents: cents, didPass: false,
                                        didExpandStage: false, didCompletePhrase: false)
        }

        currentNotePassed = true
        passedNoteIndices.insert(currentNoteIndex)
        skippedNoteIndices.remove(currentNoteIndex)
        lastPassedTargetMIDI = targetMIDI
        observedPitchBreakSinceLastPass = false
        resetHold()

        if isRetrying {
            attemptedRetryIndices.insert(currentNoteIndex)
            let next = nextRetryIndex
            if mode != .noteByNote || next == nil { moveTarget(to: next) }
            return SelfPacedPitchUpdate(cents: cents, didPass: true,
                                        didExpandStage: false, didCompletePhrase: isComplete)
        }

        var didExpandStage = false
        switch mode {
        case .noteByNote:
            if currentNoteIndex + 1 == noteRange.upperBound {
                self.currentNoteIndex = nil
            }
        case .progressive:
            if currentNoteIndex < (progressiveEndIndex ?? currentNoteIndex) {
                moveTarget(to: currentNoteIndex + 1)
            } else if let progressiveEndIndex {
                let stageRange = noteRange.lowerBound...(progressiveEndIndex)
                let stagePassed = stageRange.allSatisfy(passedNoteIndices.contains)
                if stagePassed, progressiveEndIndex + 1 < noteRange.upperBound {
                    let newEnd = progressiveEndIndex + 1
                    self.progressiveEndIndex = newEnd
                    for index in noteRange.lowerBound...newEnd {
                        passedNoteIndices.remove(index)
                    }
                    moveTarget(to: noteRange.lowerBound)
                    didExpandStage = true
                } else if stagePassed {
                    self.currentNoteIndex = nil
                } else {
                    moveTarget(to: stageRange.first(where: { !passedNoteIndices.contains($0) }) ?? progressiveEndIndex)
                }
            }
        case .wholePhrase:
            if currentNoteIndex + 1 < noteRange.upperBound {
                moveTarget(to: currentNoteIndex + 1)
            } else {
                self.currentNoteIndex = nil
            }
        }

        return SelfPacedPitchUpdate(cents: cents, didPass: true,
                                    didExpandStage: didExpandStage, didCompletePhrase: isComplete)
    }

    mutating func advance() {
        guard let index = currentNoteIndex else { return }
        if passedNoteIndices.contains(index) {
            moveToNextAfterManualAdvance(from: index)
        } else {
            skippedNoteIndices.insert(index)
            moveToNextAfterManualAdvance(from: index)
        }
        if currentNoteIndex == nil, mode == .progressive,
           passedNoteIndices.count == noteRange.count {
            passedNoteIndices = []
            progressiveEndIndex = noteRange.isEmpty ? nil : noteRange.lowerBound
            currentNoteIndex = noteRange.isEmpty ? nil : noteRange.lowerBound
            currentNotePassed = false
        }
    }

    mutating func skipCurrent() {
        advance()
    }

    mutating func retry(noteIndex: Int) {
        guard noteRange.contains(noteIndex) else { return }
        isRetrying = true
        attemptedRetryIndices = []
        passedNoteIndices.remove(noteIndex)
        skippedNoteIndices.remove(noteIndex)
        lastPassedTargetMIDI = nil
        observedPitchBreakSinceLastPass = true
        if mode == .progressive {
            progressiveEndIndex = max(progressiveEndIndex ?? noteIndex, noteIndex)
        }
        moveTarget(to: noteIndex)
    }

    mutating func restart() {
        isRetrying = false
        attemptedRetryIndices = []
        passedNoteIndices = []
        skippedNoteIndices = []
        progressiveEndIndex = mode == .progressive && !noteRange.isEmpty ? noteRange.lowerBound : nil
        moveTarget(to: noteRange.isEmpty ? nil : noteRange.lowerBound)
        lastPassedTargetMIDI = nil
        observedPitchBreakSinceLastPass = true
    }

    private var emptyUpdate: SelfPacedPitchUpdate {
        SelfPacedPitchUpdate(cents: nil, didPass: false, didExpandStage: false, didCompletePhrase: isComplete)
    }

    private mutating func moveToNextAfterManualAdvance(from index: Int) {
        if isRetrying {
            attemptedRetryIndices.insert(index)
            moveTarget(to: nextRetryIndex)
            observedPitchBreakSinceLastPass = true
            return
        }
        if mode == .progressive {
            guard let progressiveEndIndex else {
                moveTarget(to: nil)
                return
            }
            if index < progressiveEndIndex {
                moveTarget(to: index + 1)
            } else {
                let stageRange = noteRange.lowerBound...progressiveEndIndex
                moveTarget(to: stageRange.first(where: { !passedNoteIndices.contains($0) }))
            }
            return
        }
        moveTarget(to: index + 1 < noteRange.upperBound ? index + 1 : nil)
    }

    private mutating func moveTarget(to index: Int?) {
        currentNoteIndex = index
        resetHold()
        lastObservationAt = nil
        currentNotePassed = index.map(passedNoteIndices.contains) ?? false
    }

    mutating func resetHold() {
        stablePitchSince = nil
        lastAccurateSampleAt = nil
        hasMicroDropout = false
    }

    mutating func markPitchBreak() {
        resetHold()
        observedPitchBreakSinceLastPass = true
    }

    private var nextRetryIndex: Int? {
        noteRange.first { !passedNoteIndices.contains($0) && !attemptedRetryIndices.contains($0) }
    }
}
