import Combine
import Foundation

enum AcademyMeasurement: Equatable {
    case sweep, melody, hold, closure, airflow, onset, bridge, vibrato, dynamics
}

struct AcademyRecordingResult {
    let id = UUID()
    let readings: [VocalReading]
    let envelope: [VocalEnvelopePoint]
    let closures: [ClosureMetrics]
    let vibrato: VibratoMetrics?

    var stableHold: Double { VocalPerformance.stableHold(readings) }
    var closureScore: Double? {
        guard stableHold >= 0.75 else { return nil }
        return VocalPerformance.closureScore(closures)
    }
    var onset: VocalOnset? { VocalOnset.measure(envelope) }

    var stableMIDINote: Int? {
        guard stableHold >= 0.55 else { return nil }
        return VocalRangeSampling.stableMIDI(frequencies: readings.compactMap(\.pitchHz))
    }

    func suggestedPassaggio(in range: VocalRange) -> Int? {
        let voiced = readings.compactMap { r in r.cents.map { (r, $0 / 100) } }
        let candidates = zip(voiced, voiced.dropFirst()).compactMap { a, b -> (Int, Double)? in
            let midpoint = Int(((a.1 + b.1) / 2).rounded())
            let jump = abs(b.1 - a.1) * 100
            let gap = b.0.time - a.0.time
            let level = abs(b.0.rmsDBFS - a.0.rmsDBFS)
            guard midpoint > range.low, midpoint < range.high, jump < 700,
                  jump > 140 || gap > 0.10 || level > 10 else { return nil }
            return (midpoint, jump + 480 * gap + 9 * level)
        }
        return candidates.max { $0.1 < $1.1 }?.0
    }
}

@MainActor
final class AcademyRecording: ObservableObject {
    @Published private(set) var status: MicrophonePitchService.Status = .idle
    @Published private(set) var elapsed = 0.0
    @Published private(set) var latestPitch: Double?
    @Published private(set) var level = -120.0
    @Published private(set) var closure: ClosureMetrics?
    @Published private(set) var onset: VocalOnset?
    @Published private(set) var vibrato: VibratoMetrics?
    @Published private(set) var result: AcademyRecordingResult?
    @Published private(set) var isPlaying = false

    private let microphone = MicrophonePitchService(analyzesVocals: true)
    private let analyzer = VocalAcousticsAnalyzer()
    private let player = TonePlayer()
    private var observers: Set<AnyCancellable> = []
    private var playback: Task<Void, Never>?
    private var timeout: Task<Void, Never>?
    private var readings: [VocalReading] = []
    private var envelope: [VocalEnvelopePoint] = []
    private var closures: [ClosureMetrics] = []
    private var duration = 0.0
    private var measurement: AcademyMeasurement?
    private var startTime: Double?
    private var lastUsableVibrato: VibratoMetrics?

    var isRecording: Bool { measurement != nil }
    var recentReadings: [VocalReading] { Array(readings.suffix(400)) }

    init() {
        microphone.$status.sink { [weak self] status in
            guard let self else { return }
            self.status = status
            switch status {
            case .listening:
                self.armTimeout()
            case .denied, .failed, .interrupted:
                self.measurement = nil
                self.timeout?.cancel()
                self.timeout = nil
            default:
                break
            }
        }.store(in: &observers)
        microphone.snapshots.sink { [weak self] snapshot in
            self?.accept(snapshot)
        }.store(in: &observers)
    }

    func start(_ kind: AcademyMeasurement, seconds: Double) {
        guard !isRecording else { return }
        stopPlayback()
        reset()
        duration = seconds
        measurement = kind
        microphone.start()
    }

    private func armTimeout() {
        timeout?.cancel()
        let seconds = duration
        timeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds + 4))
            guard !Task.isCancelled, let self, self.isRecording else { return }
            self.cancel()
            self.status = .failed(AppLanguageStore.localized("没有收到足够的麦克风数据，请重试。"))
        }
    }

    func finish() {
        guard let kind = measurement else { return }
        measurement = nil
        timeout?.cancel()
        timeout = nil
        microphone.stop()
        guard !readings.isEmpty else { return }
        let vibratoResult = kind == .vibrato ? lastUsableVibrato : nil
        if kind == .vibrato { vibrato = vibratoResult }
        if kind == .closure, let steady = closures.last(where: { $0.state != .insufficientSignal }) { closure = steady }
        result = AcademyRecordingResult(readings: readings, envelope: envelope, closures: closures, vibrato: vibratoResult)
    }

    func cancel() {
        if measurement != nil || status == .interrupted || status == .requestingPermission || status == .listening {
            microphone.stop()
        }
        measurement = nil
        timeout?.cancel()
        timeout = nil
        stopPlayback()
    }

    func play(_ events: [ToneSequenceEvent]) {
        guard !isRecording, !events.isEmpty else { return }
        stopPlayback()
        let origin = events[0].onset
        let shifted = events.map {
            ToneSequenceEvent(midi: $0.midi, onset: $0.onset - origin, duration: $0.duration)
        }
        player.playPhrase(ToneSequenceRenderer.render(events: shifted), duringCapture: false)
        isPlaying = true
        let length = shifted.map { $0.onset + $0.duration }.max() ?? 0
        playback = Task { [weak self] in
            try? await Task.sleep(for: .seconds(length + ToneSequenceRenderer.releaseDuration))
            guard !Task.isCancelled else { return }
            self?.stopPlayback()
        }
    }

    func reset() {
        result = nil
        elapsed = 0
        latestPitch = nil
        level = -120
        closure = nil
        onset = nil
        vibrato = nil
        lastUsableVibrato = nil
        readings = []
        envelope = []
        closures = []
        startTime = nil
    }

    private func stopPlayback() {
        playback?.cancel()
        playback = nil
        isPlaying = false
        player.stopAll()
    }

    private func accept(_ snapshot: VocalFrameSnapshot) {
        guard let measurement else { return }
        if startTime == nil { startTime = snapshot.time }
        let origin = startTime ?? snapshot.time
        let advanced = snapshot.readings.map {
            VocalReading(time: $0.time - origin, pitchHz: $0.pitchHz, rmsDBFS: $0.rmsDBFS)
        }.filter { $0.time <= duration }
        envelope.append(contentsOf: snapshot.envelope.map {
            VocalEnvelopePoint(time: $0.time - origin, dbFS: $0.dbFS)
        }.filter { $0.time <= duration })
        guard let latest = advanced.last else {
            if snapshot.time - origin >= duration { finish() }
            return
        }
        readings.append(contentsOf: advanced)
        latestPitch = latest.pitchHz
        level = latest.rmsDBFS
        elapsed = latest.time
        if onset == nil, measurement == .onset || measurement == .closure {
            onset = VocalOnset.measure(Array(envelope.suffix(120)))
        }
        if measurement == .closure, var frame = snapshot.closure {
            frame.onsetSlopeDBPerSec = onset?.slopeDBPerSec
            let stable = VocalPerformance.stableHold(Array(readings.suffix(12))) >= 0.12
            if stable || frame.state == .insufficientSignal {
                closure = frame
                if elapsed > 0.65 { closures.append(frame) }
            } else {
                closure = nil
            }
        }
        if measurement == .vibrato {
            vibrato = latest.pitchHz.flatMap { _ in analyzer.vibrato(Array(readings.suffix(126))) }
            if let vibrato { lastUsableVibrato = vibrato }
        }
        if snapshot.time - origin + Double(snapshot.samples.count) / snapshot.sampleRate >= duration { finish() }
    }
}

struct AcademyExercise {
    let drill: AcademyDrill
    let range: VocalRange?
    let zone: ClosedRange<Int>?
    let tonic: Int
    let seconds: Double
    let events: [ToneSequenceEvent]
    let fitsExamRange: Bool

    init(drill: AcademyDrill, profile: AcademyProfile?, entry: AcademyDayPlan.Entry? = nil,
         task: AcademyExamTask? = nil, slower: Bool = false, tonicOverride: Int? = nil) {
        self.drill = drill
        range = profile?.range
        zone = profile?.passaggioZone
        tonic = tonicOverride ?? entry?.targetMIDI ?? AcademyCurriculum.clampedTonic(for: drill, range: profile?.range)
        let hold = task != nil ? 2.4 : entry?.holdSeconds ?? 3
        let notes = AcademyCurriculum.events(for: drill, tonic: tonic, range: profile?.range, hold: hold, exam: task != nil, slower: slower)
        events = notes
        fitsExamRange = task == nil || notes.count == drill.intervals.count
        var duration = task?.seconds ?? 5
        if drill == .breath { duration = task?.seconds ?? max(4, hold + 2) }
        if drill == .sustain { duration = 30 }
        if drill == .bridge || drill == .dynamics { duration = task?.seconds ?? 7 }
        if let last = notes.last { duration = max(duration, last.onset + last.duration + 0.24) }
        seconds = duration
    }

    var measurement: AcademyMeasurement {
        switch drill {
        case .breath: .airflow
        case .sustain: .hold
        case .onset: .onset
        case .closure: .closure
        case .bridge: .bridge
        case .vibrato: .vibrato
        case .dynamics: .dynamics
        default: .melody
        }
    }

    var canRecord: Bool { fitsExamRange && (drill != .bridge || zone != nil) }
    var reference: [ToneSequenceEvent] {
        if !events.isEmpty { return events }
        if drill == .breath || drill == .sustain || drill == .bridge { return [] }
        return [ToneSequenceEvent(midi: tonic, onset: 0, duration: 0.6)]
    }

    func evaluate(_ result: AcademyRecordingResult) -> (score: Double, measurements: FiveDimensionScore?) {
        switch drill {
        case .breath:
            guard let airflow = VocalPerformance.airflow(result.envelope),
                  let first = result.envelope.first(where: { $0.dbFS > -48 }),
                  let last = result.envelope.last(where: { $0.dbFS > -48 }) else { return (0, nil) }
            let voiced = result.readings.filter { (first.time...last.time).contains($0.time) && $0.cents != nil }
            let nonVoicedShare = 1 - VocalPerformance.coverage(voiced, during: last.time - first.time)
            let sustained = min(1, (last.time - first.time) / min(3, seconds - 1))
            return (airflow * nonVoicedShare * sustained, nil)
        case .sustain:
            let hold = result.stableHold
            guard hold >= 0.65 else { return (0, nil) }
            let radar = FiveDimensionScore.measured(melody: nil, mpt: hold, closure: nil, technique: nil)
            return (radar.breath ?? 0, radar)
        case .onset:
            guard let onset = result.onset, result.stableHold >= 0.70 else { return (0, nil) }
            switch onset.state {
            case .balanced: return (95, nil)
            case .breathy: return (vocalScore(60 - (200 - onset.slopeDBPerSec) * 0.22), nil)
            case .hard: return (vocalScore(65 - (onset.slopeDBPerSec - 850) * 0.07), nil)
            }
        case .closure:
            guard let closure = result.closureScore else { return (0, nil) }
            return (closure, .measured(melody: nil, mpt: nil, closure: closure, technique: nil))
        case .bridge:
            guard let zone, let bridge = DynamicsAndBridgeMetrics.bridge(result.readings, passaggio: zone) else { return (0, nil) }
            return (bridge.score, .measured(melody: nil, mpt: nil, closure: nil, technique: bridge.score))
        case .vibrato:
            guard let vibrato = result.vibrato else { return (0, nil) }
            return (vibrato.controlScore, .measured(melody: nil, mpt: nil, closure: nil, technique: vibrato.controlScore))
        case .dynamics:
            guard let dynamics = DynamicsAndBridgeMetrics.dynamics(result.readings) else { return (0, nil) }
            let cents = result.readings.compactMap(\.cents).sorted()
            let offset = abs(cents[cents.count / 2] - Double(tonic) * 100)
            let score = vocalScore(dynamics - max(0, offset - 35) * 0.30)
            return (score, .measured(melody: nil, mpt: nil, closure: nil, technique: score))
        default:
            let melody = VocalPerformance.melody(result.readings, events: events)
            let precision = 0.65 * melody.intonation + 0.35 * melody.rhythm
            let steadiness = drill == .steady ? VocalPerformance.steadiness(result.readings) ?? 0 : precision
            let score = 0.85 * precision + 0.15 * steadiness
            return (score, .measured(melody: melody, mpt: nil, closure: nil, technique: drill == .riffs ? score : nil))
        }
    }
}
