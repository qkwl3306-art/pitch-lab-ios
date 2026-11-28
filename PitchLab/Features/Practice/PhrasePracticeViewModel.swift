import AVFoundation
import Combine
import Foundation

@MainActor
final class PhrasePracticeViewModel: ObservableObject {
    enum Phase: Equatable {
        case idle
        case starting
        case listening
        case finished
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var microphoneStatus: MicrophonePitchService.Status = .idle
    @Published private(set) var mode: SelfPacedPracticeMode = .noteByNote
    @Published private(set) var currentHz: Double?
    @Published private(set) var targetCents: Double?
    @Published private(set) var tuningCents: Double?
    @Published private(set) var readings: [TimedPitchReading] = []
    @Published private(set) var feedback: PhraseFeedback?
    @Published private(set) var targetNoteIndex: Int?
    @Published private(set) var passedNoteIndices: Set<Int> = []
    @Published private(set) var skippedNoteIndices: Set<Int> = []
    @Published private(set) var progressiveEndIndex: Int?
    @Published var vocalRange: VocalRange? {
        didSet { updatePlacementAnchor() }
    }
    @Published var autoPlayCue: Bool
    @Published var autoAdvanceNoteByNote = true
    @Published private(set) var targetLyric: String?
    @Published private(set) var holdProgress: Double = 0
    @Published private(set) var placementAnchor: PlacementAnchorCue?
    @Published private(set) var livePlacementFeedback: LivePlacementFeedback?
    @Published private(set) var liveClosureState: VocalClosureState?
    @Published private(set) var isPlayingReference = false

    private let microphone: any PracticePitchCapture
    private let now: () -> TimeInterval
    private let onPlayCue: ((Int) -> Void)?
    private let player = TonePlayer()
    private var displayLimiter = PitchDisplayLimiter()
    private var subscriptions = Set<AnyCancellable>()
    private var previewTask: Task<Void, Never>?
    private var phraseRenderTask: Task<[Float], Never>?
    private var openingCueTask: Task<Void, Never>?
    private var echoGuardTask: Task<Void, Never>?
    private var echoGuardUntil: TimeInterval = -.infinity
    private var pendingTargetStart: (replayPreRoll: Bool, cue: Bool)?
    private var score: VocalScore?
    private var phrase: VocalPhrase?
    private var transposition = 0
    private var session: SelfPacedPracticeSession?
    private var lastRawFrequency: Double?
    private var practiceStartTime: TimeInterval = 0
    private var noteCents: [Int: Double] = [:]
    private var pendingTraceBreak = false
    private var latestClosure: (metrics: ClosureMetrics, time: TimeInterval)?

    var currentName: String {
        currentHz.flatMap(NoteMath.nearestMIDINote(frequency:)).map(NoteMath.name(midi:)) ?? "—"
    }

    var targetName: String? {
        guard let index = targetNoteIndex, let score, score.notes.indices.contains(index) else { return nil }
        return NoteMath.name(midi: score.notes[index].midi + transposition)
    }

    var unresolvedNoteIndices: Set<Int> { session?.unresolvedNoteIndices ?? [] }
    var isComplete: Bool { session?.isComplete ?? false }

    init(microphone: (any PracticePitchCapture)? = nil,
         now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
         onPlayCue: ((Int) -> Void)? = nil) {
        let capture = microphone ?? Self.makeCapture()
        self.microphone = capture
        self.now = now
        self.onPlayCue = onPlayCue
        autoPlayCue = capture is MicrophonePitchService
        self.microphone.statusPublisher.sink { [weak self] status in
            guard let self else { return }
            self.microphoneStatus = status
            if status == .listening, self.phase == .starting {
                self.phase = .listening
                self.startTargetIfReady()
            } else if status == .interrupted, self.phase == .listening {
                self.phase = .starting
                self.session?.resetHold()
                self.clearLivePlacement()
                self.updateHoldProgress()
            } else if self.phase == .starting {
                switch status {
                case .denied, .failed: self.resetSessionPresentation()
                default: break
                }
            }
        }.store(in: &subscriptions)
        self.microphone.framePublisher.sink { [weak self] frame in
            guard let frame else { return }
            self?.receiveFrame(frame)
        }.store(in: &subscriptions)
        self.microphone.pitchPublisher.sink { [weak self] hz in self?.receivePitch(hz) }.store(in: &subscriptions)
    }

    func prewarmCapture() {
        guard phase == .idle else { return }
        microphone.prewarm(mode: .default)
    }

    func begin(score: VocalScore, phrase: VocalPhrase, transposition: Int,
               mode: SelfPacedPracticeMode) {
        configureSession(score: score, phrase: phrase, transposition: transposition, mode: mode)
        prepareTarget(replayPreRoll: true)
    }

    private func configureSession(score: VocalScore, phrase: VocalPhrase, transposition: Int,
                                  mode: SelfPacedPracticeMode) {
        cancelReference()
        self.score = score
        self.phrase = phrase
        self.transposition = transposition
        self.mode = mode
        session = SelfPacedPracticeSession(noteRange: phrase.noteRange, mode: mode)
        targetNoteIndex = session?.currentNoteIndex
        progressiveEndIndex = session?.progressiveEndIndex
        passedNoteIndices = []
        skippedNoteIndices = []
        feedback = nil
        targetCents = nil
        lastRawFrequency = nil
        noteCents = [:]
        practiceStartTime = now()
        resetReadings()
        clearLivePlacement()
        updatePlacementAnchor()
        updateHoldProgress()
    }

    func advance() {
        moveToNextTarget()
    }

    func skipCurrent() {
        moveToNextTarget()
    }

    private func moveToNextTarget() {
        guard targetNoteIndex != nil else { return }
        cancelReference()
        session?.skipCurrent()
        refreshSessionState()
        if targetNoteIndex != nil { prepareTarget() }
    }

    func retryCurrent() {
        guard let targetNoteIndex else { return }
        retry(noteIndex: targetNoteIndex)
    }

    func retry(noteIndex: Int) {
        guard var session, session.noteRange.contains(noteIndex) else { return }
        cancelReference()
        session.retry(noteIndex: noteIndex)
        self.session = session
        feedback = nil
        targetCents = nil
        noteCents[noteIndex] = nil
        lastRawFrequency = nil
        refreshSessionState()
        prepareTarget()
    }

    func retry(noteIndex: Int, score: VocalScore, phrase: VocalPhrase,
               transposition: Int, mode: SelfPacedPracticeMode, previousFeedback: PhraseFeedback?) {
        guard phrase.noteRange.contains(noteIndex), score.notes.indices.contains(noteIndex) else { return }
        if self.score != score || self.phrase != phrase || self.transposition != transposition || self.mode != mode || session == nil {
            configureSession(score: score, phrase: phrase, transposition: transposition, mode: mode)
            let matching = previousFeedback?.notes.filter {
                phrase.noteRange.contains($0.noteIndex) && score.notes.indices.contains($0.noteIndex)
                    && $0.targetMIDI == score.notes[$0.noteIndex].midi + transposition
            } ?? []
            session = SelfPacedPracticeSession(noteRange: phrase.noteRange, mode: mode,
                passed: Set(matching.filter { $0.status == .passed }.map(\.noteIndex)),
                skipped: Set(matching.filter { $0.status != .passed }.map(\.noteIndex)))
            for note in matching { noteCents[note.noteIndex] = note.cents }
        }
        retry(noteIndex: noteIndex)
    }

    func changeMode(_ mode: SelfPacedPracticeMode) {
        guard self.mode != mode, phase != .idle, let score, let phrase else { return }
        begin(score: score, phrase: phrase, transposition: transposition, mode: mode)
    }

    func restart() {
        guard session != nil else { return }
        cancelReference()
        session?.restart()
        passedNoteIndices = []
        skippedNoteIndices = []
        feedback = nil
        targetCents = nil
        resetReadings()
        practiceStartTime = now()
        noteCents = [:]
        lastRawFrequency = nil
        refreshSessionState()
        prepareTarget(replayPreRoll: true)
    }

    func preview(score: VocalScore, phrase: VocalPhrase, transposition: Int) {
        resetForPhraseChange()
        let events = Self.events(score: score, phrase: phrase, transposition: transposition)
        let renderTask = Task.detached(priority: .userInitiated) {
            ToneSequenceRenderer.render(events: events)
        }
        phraseRenderTask = renderTask
        previewTask = Task { [weak self] in
            guard let self else { return }
            let samples = await renderTask.value
            guard !Task.isCancelled else { return }
            let duration = Double(samples.count) / 44_100
            if player.playPhrase(samples, duringCapture: microphone.isPrewarmedOrListening) {
                guardSpeakerAudio(for: duration + 0.14)
                try? await Task.sleep(for: .seconds(duration))
            }
            guard !Task.isCancelled else { return }
            player.stopPhrase()
            previewTask = nil
            phraseRenderTask = nil
        }
    }

    func stop() {
        resetSessionPresentation()
        player.stopAll()
        microphone.stop()
    }

    func resetForPhraseChange() {
        let wasActive = phase != .idle
        resetSessionPresentation()
        if wasActive {
            if let capture = microphone as? MicrophonePitchService {
                capture.returnToPrewarm()
            } else {
                microphone.stop()
            }
        }
    }

    private func resetSessionPresentation() {
        phase = .idle
        cancelReference()
        pendingTargetStart = nil
        session = nil
        score = nil
        phrase = nil
        feedback = nil
        targetNoteIndex = nil
        progressiveEndIndex = nil
        passedNoteIndices = []
        skippedNoteIndices = []
        targetCents = nil
        lastRawFrequency = nil
        noteCents = [:]
        resetReadings()
        clearLivePlacement()
        updatePlacementAnchor()
        updateHoldProgress()
    }

    private func cancelReference() {
        openingCueTask?.cancel()
        openingCueTask = nil
        previewTask?.cancel()
        previewTask = nil
        phraseRenderTask?.cancel()
        phraseRenderTask = nil
        player.stopPhrase()
        let remaining = echoGuardUntil - now()
        if remaining > 0.14 { guardSpeakerAudio(for: 0.14) }
    }

    private func prepareTarget(replayPreRoll: Bool = false) {
        guard !isComplete else { return }
        pendingTargetStart = (replayPreRoll, autoPlayCue && (microphone is MicrophonePitchService || onPlayCue != nil))
        phase = microphone.status == .listening ? .listening : .starting
        if phase == .listening { startTargetIfReady() }
        if microphone.status != .listening && microphone.status != .requestingPermission {
            microphone.start(mode: .default)
        }
    }

    private func startTargetIfReady() {
        guard let pending = pendingTargetStart else { return }
        pendingTargetStart = nil
        var hasOnset = false
        if pending.replayPreRoll {
            let firstTarget = targetNoteIndex
            let readyAt = now()
            for frame in microphone.consumePreRollFrames(maxAge: 0.22).sorted(by: { $0.time < $1.time }) {
                guard targetNoteIndex == firstTarget else { break }
                guard frame.time >= readyAt - 0.22, frame.time <= readyAt else { continue }
                receiveFrame(frame)
                receivePitch(frame.pitchHz, at: frame.time)
            }
            hasOnset = lastRawFrequency != nil || holdProgress > 0
        }
        guard pending.cue, !hasOnset, targetNoteIndex != nil, !isComplete else { return }
        if pending.replayPreRoll, microphone is MicrophonePitchService {
            // Give a singer who starts with the Ready tap time to reach the first analysis hop.
            openingCueTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(55))
                guard !Task.isCancelled, let self else { return }
                self.openingCueTask = nil
                guard self.autoPlayCue, self.lastRawFrequency == nil, self.holdProgress == 0,
                      self.phase == .listening else { return }
                self.playCurrentTargetCue()
            }
        } else {
            playCurrentTargetCue()
        }
    }

    func playCurrentTargetCue() {
        guard let index = targetNoteIndex, let score, score.notes.indices.contains(index) else { return }
        cancelReference()
        let midi = score.notes[index].midi + transposition
        if let onPlayCue {
            onPlayCue(midi)
        } else if !player.playCueNote(midi: midi, duration: 0.32, duringCapture: microphone.isPrewarmedOrListening) {
            return
        }
        guardSpeakerAudio(for: 0.38)
        // The cue provides a deliberate separation before the next sung attack.
        session?.markPitchBreak()
        updateHoldProgress()
        currentHz = nil
        targetCents = nil
        lastRawFrequency = nil
        pendingTraceBreak = true
        displayLimiter.reset()
        clearLivePlacement()
    }

    private func guardSpeakerAudio(for duration: TimeInterval) {
        echoGuardUntil = now() + duration
        isPlayingReference = true
        echoGuardTask?.cancel()
        echoGuardTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(duration))
            guard !Task.isCancelled, let self else { return }
            self.isPlayingReference = false
            self.echoGuardTask = nil
        }
    }

    private func receiveFrame(_ frame: VocalFrameSnapshot) {
        guard phase == .listening, targetNoteIndex != nil, frame.time >= echoGuardUntil else { return }
        if let closure = frame.closure {
            latestClosure = (closure, frame.time)
        } else if frame.pitchHz == nil || latestClosure.map({ frame.time - $0.time > 0.18 }) == true {
            latestClosure = nil
        }
        let state = latestClosure?.metrics.state
        if liveClosureState != state { liveClosureState = state }
        updateLivePlacement()
    }

    private func receivePitch(_ frequency: Double?, at sampleTime: TimeInterval? = nil) {
        let now = sampleTime ?? (microphone as? MicrophonePitchService)?.practicePitchTime ?? self.now()
        guard now >= echoGuardUntil else { return }
        if phase == .listening, let index = targetNoteIndex,
           let score, score.notes.indices.contains(index), var session {
            let midi = score.notes[index].midi + transposition
            let update = session.observe(frequency: frequency, targetMIDI: midi, at: now)
            self.session = session
            if tuningCents != update.cents { tuningCents = update.cents }
            updateLivePlacement()
            if holdProgress != session.holdProgress { holdProgress = session.holdProgress }
            if let cents = update.cents, update.didPass || !session.passedNoteIndices.contains(index) {
                noteCents[index] = cents
            }
            let hasPitchBreak = frequency == nil || frequency.map { !isContinuousPitch($0, previous: lastRawFrequency) } == true
            pendingTraceBreak = pendingTraceBreak || hasPitchBreak
            if displayLimiter.shouldPublish(at: now) {
                currentHz = frequency
                targetCents = update.cents
                let relativeTime = max(0, now - practiceStartTime)
                var recent = readings.filter { $0.time >= relativeTime - RollingPitchTrace.duration }
                if pendingTraceBreak { recent.append(TimedPitchReading(time: relativeTime, frequency: nil)) }
                recent.append(TimedPitchReading(time: relativeTime, frequency: frequency))
                readings = recent
                pendingTraceBreak = false
            }
            lastRawFrequency = frequency
            if update.didPass { handlePassedNote(index) }
            return
        }
        guard phase == .finished, displayLimiter.shouldPublish(at: now) else { return }
        currentHz = frequency
    }

    private func isContinuousPitch(_ frequency: Double, previous: Double?) -> Bool {
        guard frequency.isFinite, frequency > 0, let previous, previous.isFinite, previous > 0 else { return false }
        return abs(NoteMath.cents(frequency: frequency, midi: NoteMath.nearestMIDINote(frequency: previous) ?? 0)) < 100
    }

    private func handlePassedNote(_ index: Int) {
        let autoAdvance = mode == .noteByNote && autoAdvanceNoteByNote && session?.isComplete == false
        if autoAdvance { session?.advance() }
        let waitsForAdvance = mode == .noteByNote && session?.currentNoteIndex == index
        refreshSessionState(clearAcoustics: !waitsForAdvance)
        if waitsForAdvance {
            targetCents = 0
        } else if autoAdvance, targetNoteIndex != nil {
            prepareTarget()
        }
    }

    private func refreshSessionState(clearAcoustics: Bool = true) {
        guard let session else { return }
        targetNoteIndex = session.currentNoteIndex
        progressiveEndIndex = session.progressiveEndIndex
        passedNoteIndices = session.passedNoteIndices
        skippedNoteIndices = session.skippedNoteIndices
        targetCents = nil
        if clearAcoustics { clearLivePlacement() }
        updatePlacementAnchor()
        updateHoldProgress()
        if session.isComplete { finishSession() }
    }

    private func updatePlacementAnchor() {
        guard let index = targetNoteIndex, let score, score.notes.indices.contains(index) else {
            placementAnchor = nil
            targetLyric = nil
            livePlacementFeedback = nil
            return
        }
        let note = score.notes[index]
        let previousMIDI = index > (phrase?.noteRange.lowerBound ?? 0) && score.notes.indices.contains(index - 1)
            ? score.notes[index - 1].midi + transposition : nil
        let anchor = VocalPlacementCoach.anchorCue(targetMIDI: note.midi + transposition, previousMIDI: previousMIDI,
                                                  lyric: note.lyric, vocalRange: vocalRange)
        if targetLyric != anchor.targetLyric { targetLyric = anchor.targetLyric }
        if placementAnchor != anchor { placementAnchor = anchor }
        updateLivePlacement()
    }

    private func updateLivePlacement() {
        guard let placementAnchor else { return }
        let metrics = latestClosure?.metrics
        let diagnosis = VocalPlacementCoach.diagnoseLive(cents: tuningCents, closure: metrics, hnrDB: metrics?.hnrDB,
                                                         zone: placementAnchor.zone)
        if livePlacementFeedback != diagnosis { livePlacementFeedback = diagnosis }
    }

    private func clearLivePlacement() {
        latestClosure = nil
        if tuningCents != nil { tuningCents = nil }
        if liveClosureState != nil { liveClosureState = nil }
        updateLivePlacement()
    }

    private func updateHoldProgress() {
        let progress = targetNoteIndex == nil ? 0 : session?.holdProgress ?? 0
        if progress != holdProgress { holdProgress = progress }
    }

    private func finishSession() {
        guard let phrase, let score else { return }
        phase = .finished
        passedNoteIndices = session?.passedNoteIndices ?? passedNoteIndices
        skippedNoteIndices = session?.skippedNoteIndices ?? skippedNoteIndices
        targetNoteIndex = nil
        targetCents = nil
        let notes = phrase.noteRange.compactMap { index -> NoteFeedback? in
            guard score.notes.indices.contains(index) else { return nil }
            let target = score.notes[index].midi + transposition
            let status: NoteFeedbackStatus
            if passedNoteIndices.contains(index) { status = .passed }
            else if let cents = noteCents[index], abs(cents) > 50 {
                status = cents > 0 ? .high : .low
            } else { status = .missed }
            return NoteFeedback(noteIndex: index, targetMIDI: target, status: status,
                               cents: noteCents[index])
        }
        feedback = PhraseFeedback(notes: notes)
        // Keep the capture engine active so an unresolved note can be retried immediately.
    }

    private func resetReadings() {
        readings = []
        displayLimiter.reset()
        pendingTraceBreak = false
        currentHz = nil
    }

    private static func events(score: VocalScore, phrase: VocalPhrase, transposition: Int) -> [ToneSequenceEvent] {
        let events = phrase.noteRange.compactMap { index -> ToneSequenceEvent? in
            guard score.notes.indices.contains(index) else { return nil }
            let note = score.notes[index]
            return ToneSequenceEvent(midi: note.midi,
                                     onset: max(0, note.onset - phrase.start), duration: note.duration)
        }
        return ToneSequenceRenderer.transposed(events, by: transposition)
    }

    private static func makeCapture() -> any PracticePitchCapture {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("--ui-test-practice-capture") || arguments.contains("--ui-test-vocal-score") {
            return UITestPracticeCapture()
        }
        #endif
        return MicrophonePitchService(analyzesPractice: true)
    }
}
