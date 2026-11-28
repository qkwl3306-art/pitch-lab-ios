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
            if let first = exercise.events.first {
                sightReading(first: first)
            }
            if !exercise.reference.isEmpty {
                referenceButton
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

    @ViewBuilder private func sightReading(first: ToneSequenceEvent) -> some View {
        AcademySightStaff(events: exercise.events, activeOnset: activeEvent?.onset)
        if !exam {
            let noteNames: [String] = exercise.events.map { NoteMath.name(midi: $0.midi) }
            Text(noteNames.joined(separator: "  ·  "))
                .font(.subheadline.monospaced()).foregroundStyle(.secondary)
        }
        Text("两拍预备，第一音亮起时开始唱。").font(.footnote).foregroundStyle(.secondary)
        if recording.isRecording, recording.elapsed < first.onset {
            let beatsRemaining: Int = recording.elapsed < first.onset / 2 ? 2 : 1
            Text("预备 \(beatsRemaining)").font(.title2.bold().monospacedDigit())
        }
        if exercise.events.count > 1 {
            let bpm: Int = Int((60 / first.duration).rounded())
            Text("节拍 \(bpm) BPM · 每音一拍").font(.footnote)
        }
    }

    private var referenceButton: some View {
        let reference = exam ? Array(exercise.reference.prefix(1)) : exercise.reference
        let title: LocalizedStringKey = exam ? "听起始音" : "听示范"
        return Button(title, systemImage: "play.fill") { recording.play(reference) }
            .buttonStyle(.bordered)
            .disabled(recording.isRecording)
    }

    @ViewBuilder private var visual: some View {
        switch exercise.measurement {
        case .airflow:
            airflowVisual
        case .onset:
            AcademyMetric(label: "起音斜率", value: recording.onset?.slopeDBPerSec, unit: "dB/s")
            Text(recording.onset?.state.label ?? AppLanguageStore.localized("先安静一拍")).font(.footnote)
        case .hold:
            AcademyMetric(label: "最长稳定发声（MPT）", value: recording.result?.stableHold, unit: "s")
        case .closure:
            ClosureDashboard(recording: recording)
        case .vibrato:
            AcademyTrace(recordings: recording.recentReadings.suffix(125), showPitch: true)
            Text(recording.vibrato?.state.label ?? AppLanguageStore.localized("持续发声至少 1.5 秒"))
            AcademyMetric(label: "颤音频率", value: recording.vibrato?.rateHz, unit: "Hz")
            AcademyMetric(label: "上下幅度", value: recording.vibrato?.extentCents, unit: "¢")
            AcademyMetric(label: "规律度", value: recording.vibrato?.regularity, unit: "/ 100")
        case .bridge:
            if let zone = exercise.zone {
                bridgeVisual(zone: zone)
            }
        case .dynamics:
            Text("目标音 \(NoteMath.name(midi: exercise.tonic))").font(.headline)
            AcademyTrace(recordings: recording.recentReadings[...], showPitch: false, diamondSeconds: exercise.seconds)
        case .melody:
            melodyVisual
        default:
            EmptyView()
        }
    }

    private var airflowVisual: some View {
        let position: Double = recording.elapsed
        let inhale = position < 1
        let progress = CGFloat(min(1, position / exercise.seconds))
        let stage: LocalizedStringKey = inhale ? "吸气" : "sss"
        let instruction: LocalizedStringKey = inhale ? "慢慢吸气" : "均匀吐气"
        let level: Double? = recording.isRecording ? recording.level : nil
        let stability: Double? = recording.result.flatMap { VocalPerformance.airflow($0.envelope) }
        return HStack(spacing: 16) {
            ZStack {
                Circle().stroke(.secondary.opacity(0.2), lineWidth: 6)
                Circle().trim(from: 0, to: progress)
                    .stroke(.teal, style: StrokeStyle(lineWidth: 6, lineCap: .round)).rotationEffect(.degrees(-90))
                Text(stage).font(.headline.monospaced())
            }
            .frame(width: 76, height: 76)
            .accessibilityHidden(true)
            VStack(alignment: .leading) {
                Text(instruction)
                AcademyMetric(label: "音量", value: level, unit: "dBFS")
                AcademyMetric(label: "气流稳定估算", value: stability, unit: "/ 100")
            }
        }
    }

    @ViewBuilder private func bridgeVisual(zone: ClosedRange<Int>) -> some View {
        let low = NoteMath.name(midi: zone.lowerBound)
        let high = NoteMath.name(midi: zone.upperBound)
        Text("\(low) – \(high)").font(.headline.monospaced())
        AcademyTrace(recordings: recording.recentReadings[...], showPitch: true, pitchZone: zone)
        if let bridge = DynamicsAndBridgeMetrics.bridge(recording.recentReadings, passaggio: zone) {
            let status: LocalizedStringKey = bridge.crossedZone ? "已跨越换声区" : "等待跨越换声区"
            Text(status)
            Text("音高跳变 \(bridge.pitchBreaks) · 音量中断 \(bridge.levelBreaks)")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var melodyVisual: some View {
        let event = activeEvent
        if exam {
            if recording.isRecording {
                if event != nil { Text("唱").font(.title2.bold()) }
                else { Text("准备").foregroundStyle(.secondary) }
            }
        } else {
            let cents: Double? = event.flatMap { event in
                recording.latestPitch.map { NoteMath.cents(frequency: $0, midi: event.midi) }
            }
            let target: String? = event.map { NoteMath.name(midi: $0.midi) }
            AcademyPitchTarget(cents: cents, target: target)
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
            Text(target ?? AppLanguageStore.localized("等待目标音")).font(.title2.bold())
            GeometryReader { proxy in
                pitchBar(size: proxy.size)
            }
            .frame(height: 18)
            .accessibilityHidden(true)
            if let cents { Text("\(cents, format: .number.precision(.fractionLength(0))) ¢").monospacedDigit() }
        }
    }

    private func pitchBar(size: CGSize) -> some View {
        let centerX: CGFloat = size.width / 2
        let centerY: CGFloat = size.height / 2
        let targetWidth: CGFloat = size.width * 0.25
        return ZStack(alignment: .leading) {
            Capsule().fill(.secondary.opacity(0.15)).frame(height: 6)
            Capsule().fill(.teal.opacity(0.35)).frame(width: targetWidth, height: 6)
                .position(x: centerX, y: centerY)
            if let cents {
                let position: Double = min(1, max(0, (cents + 100) / 200))
                let dotX: CGFloat = CGFloat(position) * size.width
                let color: Color = abs(cents) <= 25 ? .teal : .orange
                Circle().fill(color).frame(width: 15, height: 15)
                    .position(x: dotX, y: centerY)
            }
        }
    }
}

private struct AcademyTrace: View {
    private struct TracePoint: Identifiable {
        let id: Int
        let time: Double
        let value: Double
    }

    let recordings: ArraySlice<VocalReading>
    let showPitch: Bool
    var pitchZone: ClosedRange<Int>?
    var diamondSeconds: Double?

    private var tracePoints: [TracePoint] {
        recordings.enumerated().compactMap { entry -> TracePoint? in
            let reading = entry.element
            if showPitch {
                guard let cents = reading.cents else { return nil }
                let midi: Double = cents / 100
                return TracePoint(id: entry.offset, time: reading.time, value: midi)
            }
            return TracePoint(id: entry.offset, time: reading.time, value: reading.rmsDBFS)
        }
    }

    var body: some View {
        let points = tracePoints
        let valueLabel: String = showPitch ? "MIDI" : "dBFS"
        let description: LocalizedStringKey = showPitch ? "音高变化轨迹" : "实时音量与目标包络"
        Chart {
            zoneContent
            diamondContent
            traceContent(points, valueLabel: valueLabel)
        }
        .chartYAxisLabel(valueLabel)
        .chartXAxisLabel("秒")
        .frame(height: 140)
        .accessibilityLabel(description)
    }

    @ChartContentBuilder private var zoneContent: some ChartContent {
        if let pitchZone {
            let lower: Double = Double(pitchZone.lowerBound)
            let upper: Double = Double(pitchZone.upperBound)
            let start: PlottableValue<Double> = .value("换声区低端", lower)
            let end: PlottableValue<Double> = .value("换声区高端", upper)
            RectangleMark(yStart: start, yEnd: end)
                .foregroundStyle(Color.teal.opacity(0.15))
        }
    }

    @ChartContentBuilder private var diamondContent: some ChartContent {
        if let diamondSeconds {
            ForEach(0..<3, id: \.self) { index in
                let time: Double = Double(index) * diamondSeconds / 2
                let level: Double = index == 1 ? -18.0 : -42.0
                let x: PlottableValue<Double> = .value("秒", time)
                let y: PlottableValue<Double> = .value("dBFS", level)
                let series: PlottableValue<String> = .value("数据", "目标")
                LineMark(x: x, y: y, series: series)
                    .foregroundStyle(.secondary)
                    .lineStyle(StrokeStyle(lineWidth: 2, dash: [5, 4]))
            }
        }
    }

    @ChartContentBuilder private func traceContent(_ points: [TracePoint], valueLabel: String) -> some ChartContent {
        ForEach(points) { point in
            let x: PlottableValue<Double> = .value("秒", point.time)
            let y: PlottableValue<Double> = .value(valueLabel, point.value)
            PointMark(x: x, y: y)
                .foregroundStyle(Color.teal)
                .symbolSize(9)
        }
    }
}

struct AcademySightStaff: View {
    let events: [ToneSequenceEvent]
    let activeOnset: Double?

    private let diatonicSteps = [0, 0, 1, 1, 2, 3, 3, 4, 4, 5, 5, 6]
    private let sharps = [1, 3, 6, 8, 10]
    private let spacing: CGFloat = 4.5

    var body: some View {
        let bass = (events.map(\.midi).min() ?? 60) < 59
        let reference: Int = bass ? 43 : 64  // G2 or E4, bottom staff line
        let referenceStep: Int = diatonic(reference)
        let steps: [Int] = events.map { diatonic($0.midi) - referenceStep }
        let lower: Int = min(-2, steps.min() ?? 0)
        let upper: Int = max(10, steps.max() ?? 0)
        let height: CGFloat = CGFloat(upper - lower) * spacing + 16
        let noteNames: [String] = events.map { NoteMath.name(midi: $0.midi) }
        Canvas { context, size in
            drawStaff(context: context, width: size.width, bass: bass, steps: steps, upper: upper)
        }
        .frame(height: height)
        .accessibilityLabel("视唱五线谱")
        .accessibilityValue(noteNames.joined(separator: ", "))
    }

    private func drawStaff(context: GraphicsContext, width: CGFloat, bass: Bool, steps: [Int], upper: Int) {
        func y(_ step: Int) -> CGFloat { 8 + CGFloat(upper - step) * spacing }
        func line(x1: CGFloat, x2: CGFloat, step: Int, color: Color) {
            let row: CGFloat = y(step)
            var path = Path()
            path.move(to: CGPoint(x: x1, y: row))
            path.addLine(to: CGPoint(x: x2, y: row))
            context.stroke(path, with: .color(color), lineWidth: 0.8)
        }

        for step in stride(from: 0, through: 8, by: 2) {
            line(x1: 0, x2: width, step: step, color: .secondary)
        }
        let clef: LocalizedStringKey = bass ? "𝄢" : "𝄞"
        let clefPosition = CGPoint(x: 16, y: y(4))
        context.draw(Text(clef).font(.system(size: 28)), at: clefPosition)

        let beatWidth: CGFloat = (width - 34) / CGFloat(max(1, events.count))
        var alteredSteps: Set<Int> = []
        for (index, event) in events.enumerated() {
            let step: Int = steps[index]
            let x: CGFloat = 32 + beatWidth * (CGFloat(index) + 0.5)
            let noteY: CGFloat = y(step)
            let color: Color = event.onset == activeOnset ? .teal : .primary
            if index > 0, index % 4 == 0 {
                alteredSteps.removeAll()
                let barline: CGFloat = x - beatWidth / 2
                var bar = Path()
                bar.move(to: CGPoint(x: barline, y: y(0)))
                bar.addLine(to: CGPoint(x: barline, y: y(8)))
                context.stroke(bar, with: .color(.secondary), lineWidth: 0.8)
            }
            if step < -1 {
                for ledger in stride(from: -2, through: step, by: -2) {
                    line(x1: x - 8, x2: x + 8, step: ledger, color: color)
                }
            }
            if step > 9 {
                for ledger in stride(from: 10, through: step, by: 2) {
                    line(x1: x - 8, x2: x + 8, step: ledger, color: color)
                }
            }
            let head = CGRect(x: x - 5, y: noteY - 3, width: 10, height: 6)
            context.fill(Path(ellipseIn: head), with: .color(color))
            let hasSharp = sharps.contains(event.midi % 12)
            if hasSharp != alteredSteps.contains(step) {
                let accidental: LocalizedStringKey = hasSharp ? "♯" : "♮"
                let position = CGPoint(x: x - 8, y: noteY)
                context.draw(Text(accidental).font(.system(size: 12)), at: position)
                if hasSharp { alteredSteps.insert(step) } else { alteredSteps.remove(step) }
            }
            let stemOffset: CGFloat = step >= 4 ? -4 : 4
            let stemEndStep: Int = step + (step >= 4 ? -5 : 5)
            let stemX: CGFloat = x + stemOffset
            var stem = Path()
            stem.move(to: CGPoint(x: stemX, y: noteY))
            stem.addLine(to: CGPoint(x: stemX, y: y(stemEndStep)))
            context.stroke(stem, with: .color(color), lineWidth: 0.9)
        }
    }

    private func diatonic(_ midi: Int) -> Int {
        (midi / 12) * 7 + diatonicSteps[midi % 12]
    }
}
