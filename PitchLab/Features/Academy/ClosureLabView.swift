import SwiftUI

struct ClosureLabView: View {
    @EnvironmentObject private var store: AcademyStore
    @StateObject private var recording = AcademyRecording()
    @State private var lesson = 0
    @State private var completedLessons: Set<Int> = []
    @State private var customMIDI: Int?
    @State private var latestScore: Double?

    private let lessons: [(title: LocalizedStringKey, instruction: LocalizedStringKey)] = [
        ("气泡音找闭合边缘", "轻轻试一两下短促气泡音，感觉微小的声音颗粒就停。回到舒适说话音高，再用「啊」测量。"),
        ("ng / m 哼鸣", "用轻柔的 ng 或 m 维持两秒，感受鼻唇附近的振动，然后平顺打开到「啊」。"),
        ("b / p / g 带元音", "轻声交替 ba、pa、ga。用辅音引出元音，保持下巴放松。最后单独延长「啊」。"),
        ("弱声真声保持", "把「啊」唱轻一些，保持音色和音高。每次练两到三秒，留一拍休息。")
    ]

    private var targetMIDI: Int {
        min(84, max(40, customMIDI ?? AcademyCurriculum.clampedTonic(for: .closure, range: store.progress.profile?.range)))
    }

    private var isBusy: Bool { recording.isRecording || recording.isPlaying }

    var body: some View {
        List {
            Section("四步闭合实操") {
                ForEach(lessons.indices, id: \.self) { index in
                    Button {
                        selectLesson(index)
                    } label: {
                        HStack {
                            Image(systemName: lesson == index ? "largecircle.fill.circle" : "circle")
                                .foregroundStyle(lesson == index ? Color.teal : Color.secondary)
                                .accessibilityHidden(true)
                            Text(lessons[index].title)
                            Spacer()
                            if completedLessons.contains(index) {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(.green)
                                    .accessibilityLabel("已完成")
                            }
                        }
                    }
                    .disabled(isBusy)
                    .accessibilityAddTraits(lesson == index ? .isSelected : [])
                }
            }
            Section("本步实时带练") {
                guidedPractice
            }
            Section {
                Text(ClosureMetrics.disclaimer).font(.footnote).foregroundStyle(.secondary)
                NavigationLink("打开实时仪表盘") {
                    AcademyDrillView(drill: .closure)
                        .navigationTitle("实时闭合仪表盘")
                }
            }
        }
        .navigationTitle("闭合实验室")
        .onChange(of: recording.result?.id) { _, _ in
            guard let result = recording.result else { return }
            let outcome = AcademyExercise(drill: .closure, profile: store.progress.profile).evaluate(result)
            latestScore = outcome.score
            store.save(AcademyPracticeRecord(drill: .closure, score: outcome.score, measurements: outcome.measurements))
            if recording.closure?.state == .balanced || outcome.score >= 65 {
                completedLessons.insert(lesson)
            }
        }
    }

    private var guidedPractice: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(lessons[lesson].title).font(.headline)
            Text(lessons[lesson].instruction).foregroundStyle(.secondary)
            pitchControls
            Button {
                recording.play(demoEvents(for: lesson, midi: targetMIDI))
            } label: {
                Label("听本步示范", systemImage: "repeat")
            }
            .buttonStyle(.bordered)
            .disabled(isBusy)
            .accessibilityIdentifier("closure-play-demo")

            if recording.isRecording {
                Text(liveStagePrompt(step: lesson, elapsed: recording.elapsed))
                    .font(.headline)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.teal.opacity(0.14), in: RoundedRectangle(cornerRadius: 12))
            }
            AcademyCaptureControls(recording: recording, measurement: .closure, seconds: 5, enabled: true, finishEarly: true)
            if recording.result != nil {
                practiceFeedback
            }
            Divider()
            DisclosureGroup("实时闭合仪表盘") {
                ClosureDashboard(recording: recording)
            }
        }
        .padding(.vertical, 4)
    }

    private var pitchControls: some View {
        HStack {
            Text("目标参考音 \(NoteMath.name(midi: targetMIDI))").font(.subheadline.weight(.semibold))
            Spacer()
            Button {
                customMIDI = targetMIDI - 1
            } label: {
                Image(systemName: "minus")
            }
            .disabled(targetMIDI <= 40)
            .accessibilityLabel("降低半音")
            .accessibilityIdentifier("closure-pitch-down")

            Button {
                customMIDI = targetMIDI + 1
            } label: {
                Image(systemName: "plus")
            }
            .disabled(targetMIDI >= 84)
            .accessibilityLabel("升高半音")
            .accessibilityIdentifier("closure-pitch-up")
        }
        .buttonStyle(.bordered)
        .disabled(isBusy)
    }

    private var practiceFeedback: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("闭合带练反馈").font(.headline)
            Text(coachFeedback(for: recording.closure?.state ?? .insufficientSignal))
            AcademyMetric(label: "本次练习得分", value: latestScore, unit: "/ 100")
            if completedLessons.contains(lesson) && lesson < 3 {
                Button {
                    selectLesson(lesson + 1)
                } label: {
                    Label("已达标 · 进入下一步带练", systemImage: "checkmark.circle.fill")
                }
                .buttonStyle(.borderedProminent)
                .disabled(isBusy)
                .accessibilityIdentifier("closure-next-step")
            }
        }
    }

    private func selectLesson(_ index: Int) {
        guard lesson != index else { return }
        lesson = index
        latestScore = nil
        recording.reset()
    }

    private func demoEvents(for step: Int, midi: Int) -> [ToneSequenceEvent] {
        switch step {
        case 0:
            [
                ToneSequenceEvent(midi: midi, onset: 0, duration: 0.25),
                ToneSequenceEvent(midi: midi, onset: 0.5, duration: 0.25),
                ToneSequenceEvent(midi: midi, onset: 1.1, duration: 2.5)
            ]
        case 1:
            [
                ToneSequenceEvent(midi: midi, onset: 0, duration: 1.6),
                ToneSequenceEvent(midi: midi, onset: 1.75, duration: 2.4)
            ]
        case 2:
            [
                ToneSequenceEvent(midi: midi, onset: 0, duration: 0.35),
                ToneSequenceEvent(midi: midi, onset: 0.55, duration: 0.35),
                ToneSequenceEvent(midi: midi, onset: 1.1, duration: 0.35),
                ToneSequenceEvent(midi: midi, onset: 1.65, duration: 2.0)
            ]
        default:
            [ToneSequenceEvent(midi: midi, onset: 0, duration: 3.0)]
        }
    }

    private func liveStagePrompt(step: Int, elapsed: Double) -> LocalizedStringKey {
        switch step {
        case 0:
            elapsed < 1.5
                ? "第 1 阶段：轻轻发一两下短促气泡音，找声带轻碰的颗粒感"
                : "第 2 阶段：顺势连接到舒适的「啊」，保持稳定发声"
        case 1:
            elapsed < 2.0
                ? "第 1 阶段：用 ng 或 m 轻柔哼鸣，感受鼻唇振动"
                : "第 2 阶段：位置不变，平顺张口打开到「啊」"
        case 2:
            elapsed < 2.0
                ? "第 1 阶段：轻读 ba · pa · ga，借辅音带出元音"
                : "第 2 阶段：下巴放松，单独延长稳定的「啊」"
        default:
            elapsed < 1.0
                ? "第 1 阶段：轻吸气准备，喉部放松不憋气"
                : "第 2 阶段：用偏轻音量稳住「啊」两到三秒"
        }
    }

    private func coachFeedback(for state: VocalClosureState) -> LocalizedStringKey {
        switch state {
        case .balanced:
            "闭合均衡：声音核心清晰，不漏气也不挤卡，本步达标。"
        case .breathy:
            "偏漏气：气声偏多，先用前 1 秒动作找回轻碰感，再连到「啊」。"
        case .pressed:
            "偏挤卡：喉部用力偏多，降低一点音量，放松下巴再试。"
        case .insufficientSignal:
            "未录到足够稳定的元音。请在后半段持续唱出至少 1.5 秒清晰的「啊」。"
        }
    }
}

struct ClosureDashboard: View {
    @ObservedObject var recording: AcademyRecording

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            let metrics = recording.closure
            let state = metrics?.state ?? .insufficientSignal
            Label(state.label, systemImage: state == .balanced ? "waveform.circle.fill" : "waveform.circle")
                .font(.headline)
                .foregroundStyle(state == .balanced ? Color.teal : .primary)
            AcademyMetric(label: "H1–H2", value: metrics?.h1MinusH2dB, unit: "dB")
            AcademyMetric(label: "HNR", value: metrics?.hnrDB, unit: "dB")
            AcademyMetric(label: "低频 / 2–5 kHz", value: metrics?.spectralTiltDB, unit: "dB")
            AcademyMetric(label: "基频", value: metrics?.f0, unit: "Hz")
            AcademyMetric(label: "音量", value: recording.isRecording ? recording.level : metrics?.rmsDBFS, unit: "dBFS")
            AcademyMetric(label: "置信度", value: metrics.map { $0.confidence * 100 }, unit: "%")
            if let metrics, metrics.state != .insufficientSignal {
                DisclosureGroup("谐波 H1–H8") {
                    ForEach(metrics.harmonicsDBFS.indices, id: \.self) { index in
                        AcademyMetric(label: "H\(index + 1)", value: metrics.harmonicsDBFS[index], unit: "dBFS")
                    }
                }
            }
            AcademyMetric(label: "起音斜率", value: recording.onset?.slopeDBPerSec, unit: "dB/s")
            if let onset = recording.onset {
                Label(onset.state.label, systemImage: "circle.fill")
                    .font(.footnote).foregroundStyle(onset.state == .balanced ? Color.teal : .orange)
            }
            Text(ClosureMetrics.disclaimer).font(.caption).foregroundStyle(.secondary)
        }
        .padding(14)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 16))
    }
}
