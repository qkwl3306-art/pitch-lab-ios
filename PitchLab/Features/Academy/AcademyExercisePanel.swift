import Charts
import SwiftUI

struct AcademyCaptureControls: View {
    @ObservedObject var recording: AcademyRecording
    @Environment(\.scenePhase) private var scenePhase
    let measurement: AcademyMeasurement
    let seconds: Double
    var enabled = true
    var finishEarly = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if recording.isRecording {
                ProgressView(value: min(1, recording.elapsed / seconds)) { Text("正在采集") }
                HStack {
                    if finishEarly && recording.elapsed >= 1 {
                        Button("结束并查看结果") { recording.finish() }.buttonStyle(.borderedProminent)
                    }
                    Button("取消本次", role: .cancel) { recording.cancel() }.buttonStyle(.bordered)
                }
            } else {
                Button("开始录音", systemImage: "mic.fill") { recording.start(measurement, seconds: seconds) }
                    .buttonStyle(.borderedProminent)
                    .disabled(!enabled || recording.isPlaying)
                    .accessibilityIdentifier("academy-record")
            }
            switch recording.status {
            case .requestingPermission: Text("等待麦克风权限")
            case .denied: Text("请在系统设置中允许 PitchLab 使用麦克风。")
            case .interrupted: Text("录音已中断，请重新开始。")
            case .failed(let reason): Text(reason)
            default: EmptyView()
            }
        }
        .onChange(of: scenePhase) { _, phase in if phase == .background { recording.cancel() } }
        .onDisappear { recording.cancel() }
    }
}

struct AcademyExercisePanel: View {
    @ObservedObject var recording: AcademyRecording
    let exercise: AcademyExercise
    var exam = false

    private var activeEvent: ToneSequenceEvent? {
        exercise.events.first { ($0.onset..<($0.onset + $0.duration)).contains(recording.elapsed) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if exam, !exercise.events.isEmpty {
                Text("听起始音后，按谱跟拍演唱。").foregroundStyle(.secondary)
            } else {
                Text(exercise.drill.instruction).foregroundStyle(.secondary)
            }
            if !exercise.events.isEmpty {
                AcademySightStaff(events: exercise.events, activeOnset: activeEvent?.onset)
                if !exam {
                    Text(exercise.events.map { NoteMath.name(midi: $0.midi) }.joined(separator: "  ·  "))
                        .font(.subheadline.monospaced()).foregroundStyle(.secondary)
                }
                Text("两拍预备，第一音亮起时开始唱。").font(.footnote).foregroundStyle(.secondary)
                if recording.isRecording, let first = exercise.events.first, recording.elapsed < first.onset {
                    let beatsRemaining = recording.elapsed < first.onset / 2 ? 2 : 1
                    Text("预备 \(beatsRemaining)").font(.title2.bold().monospacedDigit())
                }
                if let first = exercise.events.first, exercise.events.count > 1 {
                    let bpm = Int((60 / first.duration).rounded())
                    Text("节拍 \(bpm) BPM · 每音一拍").font(.footnote)
                }
            }
            if !exercise.reference.isEmpty {
                let reference = exam ? Array(exercise.reference.prefix(1)) : exercise.reference
                Button(exam ? "听起始音" : "听示范", systemImage: "play.fill") { recording.play(reference) }
                    .buttonStyle(.bordered)
                    .disabled(recording.isRecording)
            }
            visual
            if !exercise.fitsExamRange {
                Text("当前舒适音域无法涵盖整段视唱。可先练习音阶，或重新测量舒适音域。").font(.footnote)
            } else if !exercise.canRecord {
                Text("请先在入学测评标记换声点，再回来测量桥接连续性。").font(.footnote)
            }
            AcademyCaptureControls(recording: recording, measurement: exercise.measurement,
                                   seconds: exercise.seconds, enabled: exercise.canRecord, finishEarly: exercise.drill == .sustain)
        }
    }

    @ViewBuilder private var visual: some View {
        switch exercise.measurement {
        case .airflow:
            let position = recording.elapsed
            let inhale = position < 1
            HStack(spacing: 16) {
                ZStack {
                    Circle().stroke(.secondary.opacity(0.2), lineWidth: 6)
                    Circle().trim(from: 0, to: min(1, position / exercise.seconds))
                        .stroke(.teal, style: StrokeStyle(lineWidth: 6, lineCap: .round)).rotationEffect(.degrees(-90))
                    Text(inhale ? "吸气" : "sss").font(.headline.monospaced())
                }
                .frame(width: 76, height: 76)
                .accessibilityHidden(true)
                VStack(alignment: .leading) {
                    Text(inhale ? "慢慢吸气" : "均匀吐气")
                    AcademyMetric(label: "音量", value: recording.isRecording ? recording.level : nil, unit: "dBFS")
                    AcademyMetric(label: "气流稳定估算", value: recording.result.flatMap { VocalPerformance.airflow($0.envelope) }, unit: "/ 100")
                }
            }
        case .onset:
            AcademyMetric(label: "起音斜率", value: recording.onset?.slopeDBPerSec, unit: "dB/s")
            Text(recording.onset?.state.label ?? String(localized: "先安静一拍")).font(.footnote)
        case .hold:
            AcademyMetric(label: "最长稳定发声（MPT）", value: recording.result?.stableHold, unit: "s")
        case .closure:
            ClosureDashboard(recording: recording)
        case .vibrato:
            AcademyTrace(recordings: recording.recentReadings.suffix(125), showPitch: true)
            Text(recording.vibrato?.state.label ?? String(localized: "持续发声至少 1.5 秒"))
            AcademyMetric(label: "颤音频率", value: recording.vibrato?.rateHz, unit: "Hz")
            AcademyMetric(label: "上下幅度", value: recording.vibrato?.extentCents, unit: "¢")
            AcademyMetric(label: "规律度", value: recording.vibrato?.regularity, unit: "/ 100")
        case .bridge:
            if let zone = exercise.zone {
                Text("\(NoteMath.name(midi: zone.lowerBound)) – \(NoteMath.name(midi: zone.upperBound))").font(.headline.monospaced())
                AcademyTrace(recordings: recording.recentReadings[...], showPitch: true, pitchZone: zone)
                if let bridge = DynamicsAndBridgeMetrics.bridge(recording.recentReadings, passaggio: zone) {
                    Text(bridge.crossedZone ? "已跨越换声区" : "等待跨越换声区")
                    Text("音高跳变 \(bridge.pitchBreaks) · 音量中断 \(bridge.levelBreaks)")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
        case .dynamics:
            Text("目标音 \(NoteMath.name(midi: exercise.tonic))").font(.headline)
            AcademyTrace(recordings: recording.recentReadings[...], showPitch: false, diamondSeconds: exercise.seconds)
        case .melody:
            if exam {
                if recording.isRecording {
                    if activeEvent != nil { Text("唱").font(.title2.bold()) }
                    else { Text("准备").foregroundStyle(.secondary) }
                }
            } else {
                let cents = activeEvent.flatMap { event in
                    recording.latestPitch.map { NoteMath.cents(frequency: $0, midi: event.midi) }
                }
                AcademyPitchTarget(cents: cents, target: activeEvent.map { NoteMath.name(midi: $0.midi) })
            }
        default:
            EmptyView()
        }
    }
}

struct AcademyMetric: View {
    let label: LocalizedStringKey
    let value: Double?
    let unit: String

    var body: some View {
        LabeledContent {
            if let value {
                Text("\(value, format: .number.precision(.fractionLength(1))) \(unit)").monospacedDigit()
            } else { Text("—").foregroundStyle(.secondary) }
        } label: { Text(label) }
    }
}

private struct AcademyPitchTarget: View {
    let cents: Double?
    let target: String?

    var body: some View {
        VStack(spacing: 8) {
            Text(target ?? String(localized: "等待目标音")).font(.title2.bold())
            GeometryReader { proxy in
                let center = proxy.size.width / 2
                ZStack(alignment: .leading) {
                    Capsule().fill(.secondary.opacity(0.15)).frame(height: 6)
                    Capsule().fill(.teal.opacity(0.35)).frame(width: proxy.size.width * 0.25, height: 6)
                        .position(x: center, y: proxy.size.height / 2)
                    if let cents {
                        let position = min(1, max(0, (cents + 100) / 200))
                        Circle().fill(abs(cents) <= 25 ? Color.teal : .orange).frame(width: 15, height: 15)
                            .position(x: CGFloat(position) * proxy.size.width, y: proxy.size.height / 2)
                    }
                }
            }
            .frame(height: 18)
            .accessibilityHidden(true)
            if let cents { Text("\(cents, format: .number.precision(.fractionLength(0))) ¢").monospacedDigit() }
        }
    }
}

private struct AcademyTrace: View {
    let recordings: ArraySlice<VocalReading>
    let showPitch: Bool
    var pitchZone: ClosedRange<Int>?
    var diamondSeconds: Double?

    var body: some View {
        Chart {
            if let pitchZone {
                RectangleMark(yStart: .value("换声区低端", pitchZone.lowerBound),
                              yEnd: .value("换声区高端", pitchZone.upperBound))
                    .foregroundStyle(.teal.opacity(0.15))
            }
            if let diamondSeconds {
                ForEach(0..<3) { index in
                    LineMark(x: .value("秒", Double(index) * diamondSeconds / 2),
                             y: .value("dBFS", index == 1 ? -18.0 : -42.0),
                             series: .value("数据", "目标"))
                        .foregroundStyle(.secondary)
                        .lineStyle(StrokeStyle(lineWidth: 2, dash: [5, 4]))
                }
            }
            ForEach(Array(recordings.enumerated()), id: \.offset) { item in
                let frame = item.element
                if let value = showPitch ? frame.cents.map({ $0 / 100 }) : Optional(frame.rmsDBFS) {
                    PointMark(x: .value("秒", frame.time), y: .value(showPitch ? "MIDI" : "dBFS", value))
                        .foregroundStyle(.teal).symbolSize(9)
                }
            }
        }
        .chartYAxisLabel(showPitch ? "MIDI" : "dBFS")
        .chartXAxisLabel("秒")
        .frame(height: 140)
        .accessibilityLabel(showPitch ? "音高变化轨迹" : "实时音量与目标包络")
    }
}

struct AcademySightStaff: View {
    let events: [ToneSequenceEvent]
    let activeOnset: Double?

    private let diatonicSteps = [0, 0, 1, 1, 2, 3, 3, 4, 4, 5, 5, 6]
    private let sharps = [1, 3, 6, 8, 10]

    var body: some View {
        let bass = (events.map(\.midi).min() ?? 60) < 59
        let reference = bass ? 43 : 64  // G2 or E4, bottom staff line
        let steps = events.map { diatonic($0.midi) - diatonic(reference) }
        let lower = min(-2, steps.min() ?? 0)
        let upper = max(10, steps.max() ?? 0)
        let spacing: CGFloat = 4.5
        Canvas { context, size in
            let width = size.width
            func y(_ step: Int) -> CGFloat { 8 + CGFloat(upper - step) * spacing }
            func line(x1: CGFloat, x2: CGFloat, step: Int, color: Color) {
                var path = Path()
                path.move(to: CGPoint(x: x1, y: y(step)))
                path.addLine(to: CGPoint(x: x2, y: y(step)))
                context.stroke(path, with: .color(color), lineWidth: 0.8)
            }
            for step in stride(from: 0, through: 8, by: 2) {
                line(x1: 0, x2: width, step: step, color: .secondary)
            }
            context.draw(Text(bass ? "𝄢" : "𝄞").font(.system(size: 28)), at: CGPoint(x: 16, y: y(4)))
            let beatWidth = (width - 34) / CGFloat(max(1, events.count))
            var alteredSteps: Set<Int> = []
            for (index, event) in events.enumerated() {
                let step = steps[index]
                let x = 32 + beatWidth * (CGFloat(index) + 0.5)
                let color: Color = event.onset == activeOnset ? .teal : .primary
                if index > 0, index % 4 == 0 {
                    alteredSteps.removeAll()
                    let barline = x - beatWidth / 2
                    var bar = Path()
                    bar.move(to: CGPoint(x: barline, y: y(0)))
                    bar.addLine(to: CGPoint(x: barline, y: y(8)))
                    context.stroke(bar, with: .color(.secondary), lineWidth: 0.8)
                }
                if step < -1 {
                    for ledger in stride(from: -2, through: step, by: -2) { line(x1: x - 8, x2: x + 8, step: ledger, color: color) }
                }
                if step > 9 {
                    for ledger in stride(from: 10, through: step, by: 2) { line(x1: x - 8, x2: x + 8, step: ledger, color: color) }
                }
                context.fill(Path(ellipseIn: CGRect(x: x - 5, y: y(step) - 3, width: 10, height: 6)), with: .color(color))
                let hasSharp = sharps.contains(event.midi % 12)
                if hasSharp != alteredSteps.contains(step) {
                    context.draw(Text(hasSharp ? "♯" : "♮").font(.system(size: 12)), at: CGPoint(x: x - 8, y: y(step)))
                    if hasSharp { alteredSteps.insert(step) } else { alteredSteps.remove(step) }
                }
                let stemX = x + (step >= 4 ? -4 : 4)
                var stem = Path()
                stem.move(to: CGPoint(x: stemX, y: y(step)))
                stem.addLine(to: CGPoint(x: stemX, y: y(step + (step >= 4 ? -5 : 5))))
                context.stroke(stem, with: .color(color), lineWidth: 0.9)
            }
        }
        .frame(height: CGFloat(upper - lower) * spacing + 16)
        .accessibilityLabel("视唱五线谱")
        .accessibilityValue(events.map { NoteMath.name(midi: $0.midi) }.joined(separator: ", "))
    }

    private func diatonic(_ midi: Int) -> Int {
        (midi / 12) * 7 + diatonicSteps[midi % 12]
    }
}
