import AVFoundation
import Combine
import Darwin
import Foundation

@MainActor
final class MicrophonePitchService: ObservableObject {
    enum Status: Equatable {
        case idle
        case requestingPermission
        case listening
        case denied
        case interrupted
        case failed(String)
    }

    @Published private(set) var pitchHz: Double?
    @Published private(set) var status: Status = .idle
    private let snapshotSubject = PassthroughSubject<VocalFrameSnapshot, Never>()
    var snapshots: AnyPublisher<VocalFrameSnapshot, Never> { snapshotSubject.eraseToAnyPublisher() }

    private let engine = AVAudioEngine()
    private let analysisQueue = DispatchQueue(label: "PitchLab.pitch-analysis", qos: .userInitiated)
    private let analysisGate = AudioAnalysisGate()
    private var captureIntent = CaptureIntent()
    private var tapInstalled = false
    private var permissionPending = false
    private var wantsListening = false
    private var interruptionObserver: NSObjectProtocol?
    private var engineConfigurationObserver: NSObjectProtocol?
    private var resumeWarmAfterInterruption = false
    private var captureMode: AVAudioSession.Mode = .measurement
    private let analyzesVocals: Bool
    private var analyzesPractice: Bool
    private var preRoll: [VocalFrameSnapshot] = []
    private(set) var practicePitchTime: TimeInterval?

    var isPrewarmed: Bool { status == .idle && tapInstalled && engine.isRunning }
    var isPrewarmedOrListening: Bool { isPrewarmed || status == .listening }

    init(analyzesVocals: Bool = false, analyzesPractice: Bool = false) {
        self.analyzesVocals = analyzesVocals
        self.analyzesPractice = analyzesPractice
        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            Task { @MainActor [weak self] in
                guard let self else { return }
                guard let raw = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                      let kind = AVAudioSession.InterruptionType(rawValue: raw) else { return }
                if kind == .began, self.status == .listening || self.tapInstalled {
                    let wasListening = self.status == .listening
                    self.stop()
                    if wasListening {
                        self.status = .interrupted
                    } else {
                        self.resumeWarmAfterInterruption = true
                    }
                } else if kind == .ended {
                    if self.resumeWarmAfterInterruption {
                        self.resumeWarmAfterInterruption = false
                        self.prewarm(mode: self.captureMode)
                    } else if self.status == .interrupted, !self.analyzesVocals {
                        self.start()
                    }
                }
            }
        }
        engineConfigurationObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.analyzesPractice, self.tapInstalled, !self.engine.isRunning else { return }
                if self.wantsListening { self.status = .interrupted }
                self.requestCapture()
            }
        }
    }

    deinit {
        if let interruptionObserver { NotificationCenter.default.removeObserver(interruptionObserver) }
        if let engineConfigurationObserver { NotificationCenter.default.removeObserver(engineConfigurationObserver) }
    }

    func start(mode: AVAudioSession.Mode? = nil) {
        guard status != .listening || !engine.isRunning else { return }
        let requestedMode = mode ?? captureMode
        wantsListening = true
        if isPrewarmed, captureMode == requestedMode {
            status = .listening
            return
        }
        captureMode = requestedMode
        if permissionPending {
            status = .requestingPermission
            return
        }
        requestCapture()
    }

    func prewarm(mode: AVAudioSession.Mode? = nil) {
        guard !wantsListening, !isPrewarmed, !permissionPending else { return }
        captureMode = mode ?? .default
        analyzesPractice = true
        requestCapture()
    }

    func consumePreRollFrames(maxAge: TimeInterval) -> [VocalFrameSnapshot] {
        let cutoff = ProcessInfo.processInfo.systemUptime - min(maxAge, 0.24)
        defer { preRoll.removeAll(keepingCapacity: true) }
        return preRoll.filter { $0.time >= cutoff }
    }

    func returnToPrewarm() {
        guard tapInstalled, engine.isRunning else { stop(); return }
        wantsListening = false
        status = .idle
        practicePitchTime = nil
        pitchHz = nil
        preRoll.removeAll(keepingCapacity: true)
    }

    private func requestCapture() {
        let request = captureIntent.begin()
        switch AVAudioSession.sharedInstance().recordPermission {
        case .granted:
            startEngine(request: request)
        case .denied:
            fail(.denied)
        case .undetermined:
            permissionPending = true
            if wantsListening { status = .requestingPermission }
            AVAudioSession.sharedInstance().requestRecordPermission { [weak self] granted in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    guard self.captureIntent.isCurrent(request) else { return }
                    self.permissionPending = false
                    if granted { self.startEngine(request: request) } else { self.fail(.denied) }
                }
            }
        @unknown default:
            fail(.failed(AppLanguageStore.localized("无法读取麦克风权限状态")))
        }
    }

    func stop() {
        captureIntent.cancel()
        permissionPending = false
        wantsListening = false
        resumeWarmAfterInterruption = false
        let hadTap = tapInstalled
        removeTap()
        if hadTap {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
        practicePitchTime = nil
        pitchHz = nil
        status = .idle
    }

    private func removeTap() {
        if tapInstalled {
            engine.inputNode.removeTap(onBus: 0)
            tapInstalled = false
        }
        engine.stop()
        preRoll.removeAll(keepingCapacity: true)
    }

    private func fail(_ failure: Status) {
        wantsListening = false
        status = failure
    }

    private func startEngine(request: Int) {
        if tapInstalled { removeTap() }
        let session = AVAudioSession.sharedInstance()
        do {
            let options: AVAudioSession.CategoryOptions = analyzesPractice ? .practiceDuplex : [.defaultToSpeaker]
            try session.setCategory(.playAndRecord, mode: captureMode, options: options)
            if captureMode == .default, #available(iOS 18.2, *), session.isEchoCancelledInputAvailable {
                try? session.setPrefersEchoCancelledInput(true)
            }
            try session.setActive(true)
            let input = engine.inputNode
            let format = input.outputFormat(forBus: 0)
            guard format.sampleRate.isFinite, format.sampleRate > 0, format.channelCount > 0 else {
                try? session.setActive(false, options: .notifyOthersOnDeactivation)
                fail(.failed(AppLanguageStore.localized("未找到可用的麦克风输入")))
                return
            }
            let sampleRate = format.sampleRate
            let worker = analysisQueue
            if analyzesPractice {
                let processor = PracticeVoiceFrameProcessor(sampleRate: sampleRate)
                input.installTap(onBus: 0, bufferSize: AVAudioFrameCount(PracticeVoiceFrameProcessor.hopSize),
                                 format: format) { [weak self] buffer, when in
                    guard let channel = buffer.floatChannelData?[0] else { return }
                    let samples = Array(UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))
                    let uptime = ProcessInfo.processInfo.systemUptime
                    let bufferEndTime: TimeInterval
                    if when.isHostTimeValid {
                        let hostNow = AVAudioTime.seconds(forHostTime: mach_absolute_time())
                        let hostStart = AVAudioTime.seconds(forHostTime: when.hostTime)
                        // Convert the tap's first-sample host timestamp to the uptime clock used by the UI.
                        bufferEndTime = min(uptime, uptime + (hostStart - hostNow) + Double(samples.count) / sampleRate)
                    } else {
                        bufferEndTime = uptime
                    }
                    let sampleTime = when.isSampleTimeValid ? when.sampleTime : nil
                    worker.async {
                        let frames = processor.process(samples, bufferEndTime: bufferEndTime, sampleTime: sampleTime)
                        guard !frames.isEmpty else { return }
                        DispatchQueue.main.async { [weak self] in
                            guard let self, self.captureIntent.isCurrent(request) else { return }
                            for frame in frames {
                                guard self.captureIntent.isCurrent(request) else { break }
                                self.publishPracticeFrame(frame)
                            }
                        }
                    }
                }
            } else {
                let gate = analysisGate
                let processor = analyzesVocals ? VocalFrameProcessor() : nil
                let bufferSize: AVAudioFrameCount = analyzesVocals ? 1_024 : 4_096
                input.installTap(onBus: 0, bufferSize: bufferSize, format: format) { [weak self] buffer, when in
                    guard gate.begin() else { return }
                    guard let channel = buffer.floatChannelData?[0] else {
                        gate.end()
                        return
                    }
                    let samples = Array(UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))
                    let time = when.isSampleTimeValid ? Double(when.sampleTime) / sampleRate
                        : AVAudioTime.seconds(forHostTime: when.hostTime)
                    worker.async {
                        let snapshot = processor?.process(samples, sampleRate: sampleRate, audioTime: time)
                        let hz = processor == nil ? PitchDetector.detect(samples: samples, sampleRate: sampleRate) : snapshot?.pitchHz
                        gate.end()
                        DispatchQueue.main.async { [weak self] in
                            guard let self, self.captureIntent.isCurrent(request), self.status == .listening else { return }
                            self.pitchHz = hz
                            if let snapshot { self.snapshotSubject.send(snapshot) }
                        }
                    }
                }
            }
            tapInstalled = true
            engine.prepare()
            try engine.start()
            status = wantsListening ? .listening : .idle
        } catch {
            captureIntent.cancel()
            removeTap()
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
            fail(.failed(error.localizedDescription))
        }
    }

    private func publishPracticeFrame(_ frame: VocalFrameSnapshot) {
        let cutoff = ProcessInfo.processInfo.systemUptime - 0.24
        preRoll.removeAll { $0.time < cutoff }
        if frame.time >= cutoff { preRoll.append(frame) }
        guard status == .listening else { return }
        practicePitchTime = frame.time
        // Publish acoustics first. The pitch publisher scores the hop exactly once.
        snapshotSubject.send(frame)
        pitchHz = frame.pitchHz
    }
}
