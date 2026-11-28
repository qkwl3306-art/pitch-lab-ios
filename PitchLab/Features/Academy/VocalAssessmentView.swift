import SwiftUI

struct VocalAssessmentView: View {
    @EnvironmentObject private var store: AcademyStore
    @Environment(\.dismiss) private var dismiss
    @StateObject private var recording = AcademyRecording()
    @State private var step = 0
    @State private var low: Int?
    @State private var high: Int?
    @State private var swept = false
    @State private var estimatedPassaggio: Int?
    @State private var passaggio: Int?
    @State private var answers: [Int] = []
    @State private var melody: MelodyPerformance?
    @State private var technique: Double?
    @State private var mpt: Double?
    @State private var closure: Double?
    @State private var measuringControl = false
    @State private var feedback: String?
    @State private var touchedPassaggio = false

    private let titles: [LocalizedStringKey] = ["舒适音域与换声区", "听辨与单音模唱", "最长稳定发声", "稳态元音闭合"]
    private var range: VocalRange? {
        guard let low, let high, high - low >= 2 else { return nil }
        return VocalRange(low: low, high: high)
    }
    private var echo: AcademyExercise {
        let tonic = low.flatMap { a in high.map { (a + $0) / 2 } } ?? 60
        return AcademyExercise(drill: .steady, profile: nil, tonicOverride: tonic)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                ProgressView(value: Double(step + 1), total: 4) { Text("入学测评 · \(step + 1) / 4") }
                    .accessibilityIdentifier("academy-assessment-progress")
                Text(titles[step]).font(.title2.bold())
                switch step {
                case 0: rangeStep
                case 1: earAndEcho
                case 2: durationStep
                default: closureStep
                }
                if let feedback { Text(feedback).font(.footnote).foregroundStyle(.secondary) }
                if step < 3 {
                    Button("下一步") { advance() }.buttonStyle(.borderedProminent)
                        .disabled(!stepReady || recording.isRecording)
                }
            }
            .padding()
            .frame(maxWidth: 700, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle("入学测评")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: recording.result?.id) { _, _ in
            if let result = recording.result { accept(result) }
        }
        .onDisappear { recording.cancel() }
    }

    private var stepReady: Bool {
        switch step {
        case 0: range != nil && swept && touchedPassaggio
        case 1: melody != nil
        case 2: mpt != nil
        default: closure != nil && technique != nil
        }
    }

    @ViewBuilder private var rangeStep: some View {
        Text("只测你能轻松维持的音高。每次录音约三秒，先唱舒适最低音，再唱舒适最高音。")
        if let low { LabeledContent("舒适低音", value: NoteMath.name(midi: low)) }
        if let high { LabeledContent("舒适高音", value: NoteMath.name(midi: high)) }
        if let range {
            if !swept {
                Text("慢慢从低到高滑音。留意声音开始换挡的位置。")
                AcademyCaptureControls(recording: recording, measurement: .sweep, seconds: 6, finishEarly: true)
            } else {
                if let estimatedPassaggio {
                    Text("录音中的变化点约在 \(NoteMath.name(midi: estimatedPassaggio))。").font(.footnote)
                }
                Picker("标记听到或感觉到的换声点", selection: $passaggio) {
                    Text("未发现明显换声点").tag(nil as Int?)
                    ForEach((range.low + 1)..<range.high, id: \.self) { note in
                        Text(NoteMath.name(midi: note)).tag(Optional(note))
                    }
                }
                .onChange(of: passaggio) { _, _ in touchedPassaggio = true }
                if !touchedPassaggio {
                    Button("确认换声区结果") { touchedPassaggio = true }.buttonStyle(.bordered)
                }
                Button("重测滑音") {
                    recording.reset()
                    swept = false
                    passaggio = nil
                    estimatedPassaggio = nil
                    touchedPassaggio = false
                }
            }
        } else {
            let prompt: LocalizedStringKey = low == nil ? "先录舒适最低音" : "再录舒适最高音"
            Text(prompt).font(.headline)
            AcademyCaptureControls(recording: recording, measurement: .hold, seconds: 3)
        }
        if low != nil, !recording.isRecording {
            Button("重新测量音域") {
                recording.reset()
                low = nil
                high = nil
                swept = false
                passaggio = nil
                estimatedPassaggio = nil
                touchedPassaggio = false
                feedback = nil
            }
        }
    }

    @ViewBuilder private var earAndEcho: some View {
        let questions = AcademyCurriculum.assessmentQuestions
        if answers.count < questions.count {
            Text("听听第二个音是上行、下行还是保持相同。")
            AcademyEarQuestionView(question: questions[answers.count], position: answers.count + 1,
                                   count: questions.count, recording: recording) { answers.append($0) }
                .id(answers.count)
        } else {
            let right = zip(questions, answers).filter { question, answer in question.correctIndex == answer }.count
            Text("听辨正确 \(right) / \(questions.count) · 接下来模唱参考音。")
            AcademyExercisePanel(recording: recording, exercise: echo)
            AcademyMetric(label: "模唱音准", value: melody?.intonation, unit: "/ 100")
            AcademyMetric(label: "进入节拍", value: melody?.rhythm, unit: "/ 100")
        }
    }

    @ViewBuilder private var durationStep: some View {
        Text("自然吸气，轻松唱一个元音。尽量维持音高，感觉需要换气时就结束。计时上限 30 秒。")
        AcademyCaptureControls(recording: recording, measurement: .hold, seconds: 30, finishEarly: true)
        AcademyMetric(label: "最长稳定发声（MPT）", value: mpt, unit: "s")
    }

    private var closureStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            if measuringControl {
                Text("元音测量完成。用同一个音练习一次弱→强→弱，取得技巧控制基线。")
                AcademyExercisePanel(recording: recording, exercise: controlExercise)
                AcademyMetric(label: "技巧控制", value: technique, unit: "/ 100")
                Button("生成并保存学员档案") { save() }
                    .buttonStyle(.borderedProminent).disabled(!stepReady || recording.isRecording)
            } else {
                Text(AcademyDrill.closure.instruction)
                ClosureDashboard(recording: recording)
                AcademyCaptureControls(recording: recording, measurement: .closure, seconds: 5)
                Button("继续定音强弱") {
                    recording.reset()
                    feedback = nil
                    measuringControl = true
                }
                .buttonStyle(.borderedProminent).disabled(closure == nil || recording.isRecording)
            }
        }
    }

    private var controlExercise: AcademyExercise {
        AcademyExercise(drill: .dynamics, profile: nil, tonicOverride: echo.tonic)
    }

    private func accept(_ result: AcademyRecordingResult) {
        feedback = nil
        switch step {
        case 0:
            if let range {
                let notes = result.readings.compactMap(\.cents)
                guard let floor = notes.min(), let ceiling = notes.max(),
                      floor <= Double(range.low + 2) * 100, ceiling >= Double(range.high - 2) * 100,
                      ceiling - floor >= 180 else {
                    feedback = AppLanguageStore.localized("滑音覆盖不足，请从舒适低音滑到舒适高音。")
                    return
                }
                estimatedPassaggio = result.suggestedPassaggio(in: range)
                passaggio = estimatedPassaggio
                swept = true
            } else if let midi = result.stableMIDINote {
                if let low {
                    if midi >= low + 2 { high = midi }
                    else { feedback = AppLanguageStore.localized("最高音需要比已记录的最低音至少高两个半音。") }
                } else { low = midi }
            } else {
                feedback = AppLanguageStore.localized("有效稳音不足。请保持同一个舒适音高再试。")
            }
        case 1:
            guard result.stableHold >= 0.65 else {
                feedback = AppLanguageStore.localized("有效稳音不足。请保持同一个舒适音高再试。")
                return
            }
            melody = VocalPerformance.melody(result.readings, events: echo.events)
        case 2:
            if result.stableHold >= 0.8 { mpt = max(mpt ?? 0, result.stableHold) }
            else { feedback = AppLanguageStore.localized("有效稳音不足。请保持同一个舒适音高再试。") }
        default:
            if measuringControl {
                technique = controlExercise.evaluate(result).measurements?.technique
                if technique == nil { feedback = AppLanguageStore.localized("请持续发声至少两秒，再测量强弱控制。") }
            } else {
                closure = result.closureScore
                if closure == nil { feedback = AppLanguageStore.localized("元音信号不足。请在安静环境中重试稳态元音。") }
            }
        }
    }

    private func advance() {
        recording.cancel()
        recording.reset()
        feedback = nil
        step += 1
    }

    private func save() {
        guard let range, let mpt, let closure, let melody, let technique else { return }
        let questions = AcademyCurriculum.assessmentQuestions
        let baseline = FiveDimensionScore.measured(melody: melody, mpt: mpt, closure: closure, technique: technique)
        let right = zip(questions, answers).filter { question, answer in question.correctIndex == answer }.count
        store.save(AcademyProfile(range: range, passaggio: passaggio, mpt: mpt,
                                  earCorrect: right, earTotal: questions.count, baseline: baseline))
        dismiss()
    }
}

struct AcademyEarQuestionView: View {
    let question: AcademyEarQuestion
    let position: Int
    let count: Int
    @ObservedObject var recording: AcademyRecording
    let answer: (Int) -> Void
    @State private var heard = false

    var body: some View {
        let options = question.options
        VStack(alignment: .leading, spacing: 10) {
            Text("听辨题 \(position) / \(count)").font(.caption).foregroundStyle(.secondary)
            Text(question.prompt).font(.headline)
            Button("播放题目", systemImage: "speaker.wave.2.fill") {
                recording.play(question.events())
                heard = true
            }
            .buttonStyle(.borderedProminent)
            ForEach(options.indices, id: \.self) { index in
                Button(options[index]) { answer(index) }
                    .buttonStyle(.bordered)
                    .disabled(!heard || recording.isPlaying)
            }
        }
        .onDisappear { recording.cancel() }
    }
}
