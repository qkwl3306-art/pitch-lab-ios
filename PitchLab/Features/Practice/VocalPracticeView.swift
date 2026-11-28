import Combine
import SwiftUI
import UniformTypeIdentifiers

private struct SavedPhraseProgress: Codable {
    var shift: Int
    var attempts: [Int: Int]
    var passed: Set<Int>
    var lastFeedback: [Int: PhraseFeedback]
}

struct VocalPracticeView: View {
    @EnvironmentObject private var access: PracticeAccessStore
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject var store: ScoreStore
    let score: StoredScore
    @StateObject private var model = PhrasePracticeViewModel()
    @State private var selectedPhrase = 0
    @State private var shift = 0
    @State private var showLyricsFile = false
    @State private var showPaste = false
    @State private var showPhraseText = false
    @State private var phraseText = ""
    @State private var pastedLyrics = ""
    @State private var showRange = false
    @State private var practiceMode: SelfPacedPracticeMode = .noteByNote
    @State private var rangeLow = UserDefaults.standard.integer(forKey: "vocal-range-low")
    @State private var rangeHigh = UserDefaults.standard.integer(forKey: "vocal-range-high")
    @State private var attempts: [Int: Int] = [:]
    @State private var passed: Set<Int> = []
    @State private var lastFeedback: [Int: PhraseFeedback] = [:]
    @State private var errorMessage: String?

    private var current: StoredScore { store.items.first { $0.id == score.id } ?? score }
    private var melody: VocalScore? { current.vocalScore }
    private var phrases: [VocalPhrase] { current.phrases }
    private var phrase: VocalPhrase? { phrases.indices.contains(selectedPhrase) ? phrases[selectedPhrase] : nil }
    private var range: VocalRange? {
        rangeLow > 0 && rangeHigh >= rangeLow ? VocalRange(low: rangeLow, high: rangeHigh) : nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("人声旋律 · \(melody?.notes.count ?? 0) 个音符 · \(phrases.count) 句")
                .font(.headline)
            if let melody, let phrase {
                practiceContent(melody: melody, phrase: phrase)
            } else {
                ContentUnavailableView(String(localized: "没有可练习的旋律"), systemImage: "music.note")
            }
            lyricControls
            rangeControls.disabled(!access.access.allowsPractice)
        }
        .sheet(isPresented: $showLyricsFile) {
            FileDocumentPicker(onPick: importLyrics, onCancel: { showLyricsFile = false })
                .ignoresSafeArea()
        }
        .sheet(isPresented: $showPaste) {
            pasteLyricsSheet
        }
        .sheet(isPresented: $showRange) {
            VocalRangeCaptureView { captured in
                rangeLow = captured.low
                rangeHigh = captured.high
                UserDefaults.standard.set(captured.low, forKey: "vocal-range-low")
                UserDefaults.standard.set(captured.high, forKey: "vocal-range-high")
            }
        }
        .sheet(isPresented: $showPhraseText) {
            phraseTextSheet
        }
        .alert(String(localized: "操作失败"), isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button(String(localized: "好")) { errorMessage = nil }
        } message: { Text(errorMessage ?? String(localized: "未知错误")) }
        .onChange(of: model.feedback) { _, feedback in
            guard let feedback else { return }
            attempts[selectedPhrase, default: 0] += 1
            lastFeedback[selectedPhrase] = feedback
            if feedback.passed { passed.insert(selectedPhrase) }
            saveProgress()
        }
        .onAppear {
            loadProgress()
            prewarmIfAllowed()
        }
        .onChange(of: range, initial: true) { _, range in model.vocalRange = range }
        .onChange(of: selectedPhrase) { _, _ in prewarmIfAllowed() }
        .onChange(of: showRange) { _, showing in
            if !showing { prewarmIfAllowed() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { prewarmIfAllowed() }
            if phase == .background, model.phase == .idle { model.stop() }
        }
        .onChange(of: practiceMode) { _, mode in model.changeMode(mode) }
        .onDisappear { model.stop() }
        .onChange(of: access.access.allowsPractice) { _, allowed in
            if allowed { prewarmIfAllowed() }
            else { model.stop(); showRange = false }
        }
    }

    @ViewBuilder
    private func practiceContent(melody: VocalScore, phrase: VocalPhrase) -> some View {
        let savedFeedback: PhraseFeedback? = model.phase == .idle ? lastFeedback[selectedPhrase] : nil
        let feedback: PhraseFeedback? = model.feedback ?? savedFeedback
        phraseControls(melody: melody, phrase: phrase)
        practiceControls(melody: melody, phrase: phrase)
            .disabled(!access.access.allowsPractice)
        PitchLane(score: melody, phrase: phrase, shift: shift, readings: model.readings,
                  targetNoteIndex: model.targetNoteIndex, targetCents: model.tuningCents,
                  holdProgress: model.holdProgress, passedNotes: model.passedNoteIndices,
                  skippedNotes: model.skippedNoteIndices, feedback: feedback)
            .frame(height: 170)
            .padding(12)
            .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 18))
        if let anchor = model.placementAnchor {
            VocalPlacementPanel(anchor: anchor, live: model.livePlacementFeedback,
                                isPlayingReference: model.isPlayingReference)
        }
        if !access.access.allowsPractice { PracticeAccessPanel() }
        if let feedback { results(feedback) }
    }

    private var pasteLyricsSheet: some View {
        NavigationStack {
            VStack(alignment: .leading) {
                Text(String(localized: "每行一句歌词，依次对应自动分出的句子。"))
                    .foregroundStyle(.secondary)
                TextEditor(text: $pastedLyrics)
                    .border(.secondary.opacity(0.3))
            }
            .padding()
            .navigationTitle(String(localized: "粘贴歌词"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(String(localized: "取消")) { showPaste = false } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "保存")) {
                        do {
                            let lines = try LyricsParser.parseTXT(data: Data(pastedLyrics.utf8))
                            try store.setLyrics(lines, for: current)
                            showPaste = false
                        } catch { errorMessage = error.localizedDescription }
                    }
                }
            }
        }
    }

    private var phraseTextSheet: some View {
        NavigationStack {
            TextEditor(text: $phraseText)
                .padding()
                .navigationTitle(String(localized: "编辑本句歌词"))
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button(String(localized: "取消")) { showPhraseText = false } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(String(localized: "保存")) {
                            guard phrases.indices.contains(selectedPhrase) else { return }
                            var changed = phrases
                            changed[selectedPhrase].text = phraseText.trimmingCharacters(in: .whitespacesAndNewlines)
                            do { try store.updatePhrases(changed, for: current); showPhraseText = false }
                            catch { errorMessage = error.localizedDescription }
                        }
                    }
                }
        }
    }

    private func prewarmIfAllowed() {
        if access.access.allowsPractice, !showRange, melody != nil, phrase != nil { model.prewarmCapture() }
    }

    private var lyricControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(String(localized: "歌词")).font(.headline)
            Text(String(localized: "导入 LRC／TXT，或按每行一句粘贴。LRC 时间会匹配最近的句子。"))
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Button(String(localized: "导入歌词"), systemImage: "doc.text") { showLyricsFile = true }
                Button(String(localized: "粘贴歌词"), systemImage: "doc.on.clipboard") { showPaste = true }
            }
            .buttonStyle(.bordered)
        }
        .padding(16)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 18))
    }

    private func importLyrics(_ url: URL) {
        showLyricsFile = false
        do {
            guard FileImportTypes.isSupportedLyricsExtension(url.pathExtension) else {
                throw ScoreImportError.unsupportedFormat
            }
            try store.importLyrics(at: url, for: current)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private var rangeControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(String(localized: "适合我的调")).font(.headline)
                Spacer()
                Button(range == nil ? String(localized: "测量音域") : String(localized: "重测音域")) { model.stop(); showRange = true }
            }
            if let range {
                Text("舒适音域 \(NoteMath.name(midi: range.low))～\(NoteMath.name(midi: range.high))")
                    .font(.subheadline)
                if let melody {
                    recommendation(melody: melody, range: range)
                }
            } else {
                Text(String(localized: "先唱出舒适的最低音和最高音，便可推荐整首歌的调。"))
                    .font(.caption).foregroundStyle(.secondary)
            }
            transposeControls
        }
        .padding(16)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 18))
    }

    private func recommendation(melody: VocalScore, range: VocalRange) -> some View {
        let advice = KeyRecommendation.recommend(notes: melody.notes.map(\.midi), range: range)
        let keyName = advice.semitones == 0 ? String(localized: "原调") : String(format: String(localized: "%+d 半音"), advice.semitones)
        let lowName = advice.lowestNote.map(NoteMath.name(midi:)) ?? "—"
        let highName = advice.highestNote.map(NoteMath.name(midi:)) ?? "—"
        return VStack(alignment: .leading, spacing: 5) {
            Text("建议 \(keyName) · 覆盖 \(advice.coveredNoteCount)/\(advice.totalNoteCount) 个音")
            Text("原调覆盖 \(advice.originalCoveredNoteCount)/\(advice.totalNoteCount) · 建议调 \(lowName)～\(highName)")
                .font(.caption).foregroundStyle(.secondary)
            if advice.outOfRangeNoteCount > 0 {
                Text("仍有 \(advice.outOfRangeNoteCount) 个音超出舒适音域")
                    .font(.caption).foregroundStyle(.orange)
            }
            Button(String(localized: "应用建议调")) { changeShift(to: advice.semitones) }
                .buttonStyle(.bordered)
        }
    }

    private var transposeControls: some View {
        HStack {
            Text(String(localized: "整首移调")).font(.subheadline)
            Spacer()
            Button { changeShift(to: shift - 1) } label: { Image(systemName: "minus.circle.fill") }
                .disabled(shift <= -12)
            Text(shift == 0 ? String(localized: "原调") : String(format: "%+d", shift))
                .frame(minWidth: 48).monospacedDigit()
            Button { changeShift(to: shift + 1) } label: { Image(systemName: "plus.circle.fill") }
                .disabled(shift >= 12)
        }
        .buttonStyle(.borderless)
    }

    private func phraseControls(melody: VocalScore, phrase: VocalPhrase) -> some View {
        let title: String = phrase.text == "第 \(phrase.id + 1) 句"
            ? String(localized: "第 \(phrase.id + 1) 句")
            : phrase.text
        return VStack(alignment: .leading, spacing: 10) {
            Text("第 \(selectedPhrase + 1) / \(phrases.count) 句")
                .font(.headline)
            Text(title).font(.title3.bold())
            Button(String(localized: "编辑本句歌词")) { phraseText = phrase.text; showPhraseText = true }
                .font(.caption)
            let result = passed.contains(selectedPhrase) ? String(localized: "已达标") : String(localized: "待达标")
            Text("\(phrase.noteRange.count) 个音 · 已练 \(attempts[selectedPhrase, default: 0]) 次 · \(result)")
                .font(.caption).foregroundStyle(.secondary)
            noteStrip(melody: melody, phrase: phrase)
            ScrollView(.horizontal) {
                HStack {
                    ForEach(phrases.indices, id: \.self) { index in
                        Button("\(index + 1)\(passed.contains(index) ? " ✓" : "")") {
                            model.resetForPhraseChange()
                            selectedPhrase = index
                        }
                        .buttonStyle(.bordered)
                        .tint(index == selectedPhrase ? .mint : .gray)
                    }
                }
            }
            HStack {
                Button(String(localized: "上句")) { model.resetForPhraseChange(); selectedPhrase -= 1 }.disabled(selectedPhrase == 0)
                Button(String(localized: "下句")) { model.resetForPhraseChange(); selectedPhrase += 1 }.disabled(selectedPhrase >= phrases.count - 1)
            }
            .buttonStyle(.bordered)
            if selectedPhrase < phrases.count - 1 {
                HStack {
                    Text(String(localized: "调整本句结尾"))
                    Button(String(localized: "少一个音")) { moveBoundary(by: -1, melody: melody) }
                    Button(String(localized: "多一个音")) { moveBoundary(by: 1, melody: melody) }
                }
                .font(.caption)
                .buttonStyle(.bordered)
            }
        }
        .padding(16)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 18))
    }

    private func noteStrip(melody: VocalScore, phrase: VocalPhrase) -> some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(phrase.noteRange, id: \.self) { index in
                        noteCard(index: index, midi: melody.notes[index].midi + shift)
                            .id(index)
                    }
                }
            }
            .accessibilityIdentifier("self-paced-note-strip")
            .onChange(of: model.targetNoteIndex) { _, index in
                guard let index else { return }
                withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(index, anchor: .center) }
            }
        }
    }

    private func noteCard(index: Int, midi: Int) -> some View {
        let isTarget = model.targetNoteIndex == index
        let status = model.feedback?.notes.first(where: { $0.noteIndex == index })?.status
        let fill: Color = isTarget ? .yellow.opacity(0.35) : .mint.opacity(0.12)
        let border: Color = isTarget ? .orange : .clear
        return VStack(spacing: 4) {
            Text(NoteMath.name(midi: midi))
                .font(.headline.monospacedDigit())
            if status == .passed || model.passedNoteIndices.contains(index) {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            } else if model.skippedNoteIndices.contains(index) {
                Text(String(localized: "重练")).font(.caption2).foregroundStyle(.orange)
            } else if isTarget {
                let cents = model.targetCents.map { String(format: "%+.0f¢", $0) }
                Text(cents ?? String(localized: "唱这个音"))
                    .font(.caption2).foregroundStyle(.orange)
            } else { Text(" ").font(.caption2) }
        }
        .frame(minWidth: 60, minHeight: 60)
        .background(fill, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(border, lineWidth: 2))
    }

    private func practiceControls(melody: VocalScore, phrase: VocalPhrase) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("当前音高：\(model.currentName)")
                Spacer()
                switch model.phase {
                case .idle: Text(String(localized: "准备好了"))
                case .starting: Text(String(localized: "正在开启麦克风"))
                case .listening: Text(String(localized: "持续识别中"))
                case .finished: Text(String(localized: "本句完成 · 可立即重练"))
                }
            }
            .font(.subheadline)
            Picker(String(localized: "练习方式"), selection: $practiceMode) {
                ForEach(SelfPacedPracticeMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("self-paced-mode-picker")
            if let targetName = model.targetName {
                targetHeader(targetName: targetName, phrase: phrase)
            }
            practiceButtons(melody: melody, phrase: phrase)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { cueOptions }
                VStack(alignment: .leading, spacing: 8) { cueOptions }
            }
            .font(.caption)
            .controlSize(.small)
            if model.microphoneStatus == .denied {
                Text(String(localized: "请到系统设置中开启麦克风权限。"))
                    .foregroundStyle(.orange)
            } else if case .failed(let message) = model.microphoneStatus {
                Text("麦克风启动失败：\(message)").foregroundStyle(.red)
            }
            Text(String(localized: "保持开启即可持续识别。音高稳定落在目标 ±50 音分内即算唱准；短暂停顿不会漏判，可反复尝试。"))
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(16)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 18))
    }

    private func targetHeader(targetName: String, phrase: VocalPhrase) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(String(localized: "当前目标音")).font(.caption).foregroundStyle(.secondary)
            Text(targetName).font(.largeTitle.bold().monospacedDigit()).foregroundStyle(.orange)
                .accessibilityIdentifier("practice-target-note")
            Spacer()
            if practiceMode == .progressive, let end = model.progressiveEndIndex {
                let prefixCount: Int = end - phrase.noteRange.lowerBound + 1
                Text("练前缀 · \(prefixCount) / \(phrase.noteRange.count) 音")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func practiceButtons(melody: VocalScore, phrase: VocalPhrase) -> some View {
        HStack {
            Button(String(localized: "听示范"), systemImage: "play.fill") {
                prewarmIfAllowed()
                model.preview(score: melody, phrase: phrase, transposition: shift)
            }
            if model.phase == .idle || model.phase == .finished {
                Button(String(localized: "准备好了"), systemImage: "mic.fill") {
                    if model.phase == .finished {
                        model.restart()
                    } else {
                        model.begin(score: melody, phrase: phrase, transposition: shift, mode: practiceMode)
                    }
                }
                .buttonStyle(.borderedProminent)
            } else {
                if practiceMode == .noteByNote {
                    Button(String(localized: "下一个音")) { model.advance() }.buttonStyle(.borderedProminent)
                }
                Button(String(localized: "跳过")) { model.skipCurrent() }.buttonStyle(.bordered)
            }
            Button(String(localized: "停止")) { model.stop() }
        }
        .buttonStyle(.bordered)
    }

    @ViewBuilder
    private var cueOptions: some View {
        Toggle(String(localized: "导音提示"), isOn: $model.autoPlayCue)
        if practiceMode == .noteByNote {
            Toggle(String(localized: "自动进音"), isOn: $model.autoAdvanceNoteByNote)
        }
        if model.targetNoteIndex != nil {
            Button(String(localized: "听本音"), systemImage: "speaker.wave.2") {
                model.playCurrentTargetCue()
            }
            .buttonStyle(.bordered)
        }
    }

    private func results(_ feedback: PhraseFeedback) -> some View {
        let title: String = feedback.passed ? String(localized: "本句通过，可以练下一句") : String(localized: "标出的音再练一次")
        let color: Color = feedback.passed ? .green : .orange
        return VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.headline)
                .foregroundStyle(color)
            ForEach(feedback.notes, id: \.noteIndex) { note in
                noteResult(note, feedback: feedback)
            }
        }
        .padding(16)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 18))
    }

    private func noteResult(_ note: NoteFeedback, feedback: PhraseFeedback) -> some View {
        let firstIndex: Int = phrase?.noteRange.lowerBound ?? 0
        let number: Int = note.noteIndex - firstIndex + 1
        let color: Color = note.status == .passed ? .green : .primary
        return HStack {
            Text("第 \(number) 音 · \(NoteMath.name(midi: note.targetMIDI))")
            Spacer()
            Text(statusText(note.status))
            if let cents = note.cents { Text(String(format: String(localized: "%+.0f 音分"), cents)) }
            if note.status != .passed {
                Button(String(localized: "重练")) {
                    guard access.access.allowsPractice, let melody, let phrase else { return }
                    model.retry(noteIndex: note.noteIndex, score: melody, phrase: phrase,
                                transposition: shift, mode: practiceMode, previousFeedback: feedback)
                }
                .font(.caption)
            }
        }
        .font(.subheadline)
        .foregroundStyle(color)
    }

    private func statusText(_ status: NoteFeedbackStatus) -> String {
        switch status {
        case .passed: String(localized: "唱准")
        case .high: String(localized: "偏高")
        case .low: String(localized: "偏低")
        case .missed: String(localized: "待重练")
        }
    }

    private func changeShift(to value: Int) {
        guard (-12...12).contains(value), shift != value else { return }
        model.resetForPhraseChange()
        shift = value
        attempts = [:]
        passed = []
        lastFeedback = [:]
        saveProgress()
    }

    private func moveBoundary(by delta: Int, melody: VocalScore) {
        guard let changed = PhraseBuilder.moveBoundary(after: selectedPhrase, by: delta, in: phrases, score: melody) else { return }
        do {
            model.resetForPhraseChange()
            try store.updatePhrases(changed, for: current)
            attempts = [:]
            passed = []
            lastFeedback = [:]
            saveProgress()
        } catch { errorMessage = error.localizedDescription }
    }

    private var progressKey: String { "phrase-progress-\(score.id.uuidString)" }

    private func saveProgress() {
        let progress = SavedPhraseProgress(shift: shift, attempts: attempts, passed: passed,
                                           lastFeedback: lastFeedback)
        if let data = try? JSONEncoder().encode(progress) {
            UserDefaults.standard.set(data, forKey: progressKey)
        }
    }

    private func loadProgress() {
        guard let data = UserDefaults.standard.data(forKey: progressKey),
              let saved = try? JSONDecoder().decode(SavedPhraseProgress.self, from: data) else { return }
        attempts = saved.attempts
        passed = saved.passed
        lastFeedback = saved.lastFeedback
        shift = saved.shift
    }
}

private struct PitchLane: View {
    let score: VocalScore
    let phrase: VocalPhrase
    let shift: Int
    let readings: [TimedPitchReading]
    let targetNoteIndex: Int?
    let targetCents: Double?
    let holdProgress: Double
    let passedNotes: Set<Int>
    let skippedNotes: Set<Int>
    let feedback: PhraseFeedback?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                melodyCanvas
                if targetNoteIndex != nil { TuningNeedle(cents: targetCents) }
            }
            if targetNoteIndex != nil {
                ProgressView(value: holdProgress) {
                    Text(String(localized: "稳定音准")).font(.caption2)
                }
                .tint(holdProgress == 1 ? .green : .accentColor)
            }
        }
    }

    private var melodyCanvas: some View {
        Canvas { context, size in
            let indices = phrase.noteRange.filter(score.notes.indices.contains)
            let pitches = indices.map { score.notes[$0].midi }
            guard let minimum = pitches.min(), let maximum = pitches.max() else { return }
            let low = Double(minimum + shift - 2)
            let span = Double(maximum - minimum + 4)
            let timeSpan = max(0.1, phrase.end - phrase.start)
            func x(_ time: Double) -> CGFloat { CGFloat((time - phrase.start) / timeSpan) * size.width }
            func y(_ midi: Double) -> CGFloat { size.height * (1 - CGFloat((midi - low) / span)) }
            let trace = RollingPitchTrace(latestTime: readings.last?.time ?? 0)
            for midi in (minimum + shift - 2)...(maximum + shift + 2) {
                let row = y(Double(midi))
                var line = Path()
                line.move(to: CGPoint(x: 0, y: row))
                line.addLine(to: CGPoint(x: size.width, y: row))
                context.stroke(line, with: .color(.gray.opacity(0.2)), lineWidth: 1)
            }
            if let targetNoteIndex, indices.contains(targetNoteIndex) {
                let targetY = y(Double(score.notes[targetNoteIndex].midi + shift))
                let band = CGRect(x: 0, y: targetY - size.height / CGFloat(span) / 2,
                                  width: size.width, height: size.height / CGFloat(span))
                context.fill(Path(band), with: .color(.accentColor.opacity(0.15)))
                var guide = Path()
                guide.move(to: CGPoint(x: 0, y: targetY))
                guide.addLine(to: CGPoint(x: size.width, y: targetY))
                context.stroke(guide, with: .color(.accentColor.opacity(0.45)), lineWidth: 1)
            }
            for index in indices {
                let note = score.notes[index]
                let isTarget = index == targetNoteIndex
                let color = noteColor(at: index)
                let rect = CGRect(x: x(note.onset), y: y(Double(note.midi + shift)) - 5,
                                  width: max(3, x(note.onset + note.duration) - x(note.onset)), height: 10)
                let block = Path(roundedRect: rect, cornerRadius: 5)
                context.fill(block, with: .color(color))
                if isTarget {
                    context.stroke(block, with: .color(.accentColor), lineWidth: 2)
                    if let lyric = note.lyric?.trimmingCharacters(in: .whitespacesAndNewlines), !lyric.isEmpty {
                        let labelX = max(17, min(size.width - 17, rect.midX))
                        context.draw(Text(lyric).font(.caption2.bold()), at: CGPoint(x: labelX, y: rect.minY - 3),
                                     anchor: .bottom)
                    }
                }
            }
            var sung = Path()
            var drawing = false
            for sample in readings {
                guard let fraction = trace.position(at: sample.time), let hz = sample.frequency,
                      let midi = RollingPitchTrace.midi(frequency: hz) else {
                    drawing = false
                    continue
                }
                let point = CGPoint(x: CGFloat(fraction) * size.width, y: y(midi))
                if drawing { sung.addLine(to: point) } else { sung.move(to: point) }
                drawing = true
            }
            context.stroke(sung, with: .color(.orange), style: StrokeStyle(lineWidth: 2, lineCap: .round))
        }
        .accessibilityLabel(String(localized: "旋律与跟唱音高曲线"))
        .overlay(alignment: .topLeading) {
            if !readings.isEmpty { Text(String(localized: "最近 8 秒")).font(.caption2).foregroundStyle(.secondary) }
        }
    }

    private func noteColor(at index: Int) -> Color {
        let status = feedback?.notes.first { $0.noteIndex == index }?.status
        if passedNotes.contains(index) || status == .passed { return .green.opacity(0.65) }
        if index == targetNoteIndex { return .accentColor }
        if status == .low || status == .high { return .red }
        if skippedNotes.contains(index) || status == .missed { return .orange }
        return .mint.opacity(0.55)
    }
}

private struct TuningNeedle: View {
    let cents: Double?

    var body: some View {
        GeometryReader { proxy in
            let height = max(1, proxy.size.height - 24)
            ZStack(alignment: .topTrailing) {
                Rectangle()
                    .fill(.secondary.opacity(0.35))
                    .frame(width: 1, height: height)
                    .offset(x: -2, y: 12)
                tick("+100¢", at: 12)
                tick("0¢", at: 12 + height / 2)
                tick("−100¢", at: 12 + height)
                if let cents {
                    let position = (100 - min(100, max(-100, cents))) / 200
                    Circle()
                        .fill(abs(cents) <= 50 ? Color.green : .orange)
                        .frame(width: 8, height: 8)
                        .offset(x: 1, y: 8 + height * CGFloat(position))
                }
            }
        }
        .frame(width: 49)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(localized: "与目标音的偏差"))
        .accessibilityValue(cents.map { String(format: String(localized: "%+.0f 音分"), $0) } ?? "—")
    }

    private func tick(_ label: String, at y: CGFloat) -> some View {
        HStack(spacing: 3) {
            Text(label).font(.system(size: 9, design: .monospaced)).foregroundStyle(.secondary)
            Rectangle().fill(.secondary).frame(width: 7, height: 1)
        }
        .offset(y: y - 6)
    }
}

private struct VocalPlacementPanel: View {
    let anchor: PlacementAnchorCue
    let live: LivePlacementFeedback?
    let isPlayingReference: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(String(localized: "发声位置导航")).font(.headline)
            HStack(spacing: 8) {
                Text("\(anchor.zoneLabel) · \(anchor.targetNoteName)")
                    .font(.caption.bold())
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.accentColor.opacity(0.16), in: Capsule())
                if let lyric = anchor.targetLyric {
                    Text(lyric).font(.subheadline.bold()).foregroundStyle(.secondary)
                }
            }
            Text(anchor.placementTip).font(.subheadline)
            if let tip = anchor.intervalJumpTip {
                Label(tip, systemImage: "arrow.up.and.down")
                    .font(.caption).foregroundStyle(.orange)
            }
            if isPlayingReference {
                Label(String(localized: "先听导音，结束后轻轻起唱"), systemImage: "speaker.wave.2")
                    .font(.caption).foregroundStyle(.secondary)
            } else if let live {
                VStack(alignment: .leading, spacing: 3) {
                    Text(live.headline).font(.subheadline.bold()).foregroundStyle(color(for: live.severity))
                    if live.detail != anchor.placementTip {
                        Text(live.detail).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 18))
    }

    private func color(for severity: PlacementSeverity) -> Color {
        switch severity {
        case .locked: .green
        case .adjust: .orange
        case .warning: .red
        }
    }
}

@MainActor
private final class RangeCaptureModel: ObservableObject {
    @Published private(set) var status: MicrophonePitchService.Status = .idle
    @Published private(set) var current: Int?
    @Published private(set) var samples: [Double] = []
    private let microphone = MicrophonePitchService()
    private var subscriptions = Set<AnyCancellable>()

    init() {
        microphone.$status.sink { [weak self] in self?.status = $0 }.store(in: &subscriptions)
        microphone.$pitchHz.sink { [weak self] frequency in
            guard let self else { return }
            self.current = frequency.flatMap(NoteMath.nearestMIDINote(frequency:))
            if let frequency { self.samples.append(frequency) }
        }.store(in: &subscriptions)
    }
    func start() { samples = []; microphone.start() }
    func capture() -> Int? {
        let result = VocalRangeSampling.stableMIDI(frequencies: samples)
        microphone.stop()
        return result
    }
    func stop() { microphone.stop() }
}

private struct VocalRangeCaptureView: View {
    @EnvironmentObject private var access: PracticeAccessStore
    let onSave: (VocalRange) -> Void
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model = RangeCaptureModel()
    @State private var low: Int?
    @State private var high: Int?
    @State private var error: String?

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 20) {
                Text(String(localized: "先用舒服的声音唱最低音，持续约两秒后点“记录最低音”；再唱舒服的最高音。不要勉强压低或拉高。"))
                Text("当前：\(model.current.map(NoteMath.name(midi:)) ?? "—")")
                    .font(.title.bold())
                HStack {
                    Button(String(localized: "开始测量")) { model.start() }
                    Button(low == nil ? String(localized: "记录最低音") : String(localized: "记录最高音")) {
                        if let note = model.capture() {
                            if low == nil { low = note } else { high = note }
                        } else { error = String(localized: "声音不够稳定，请持续唱同一个音后再记录。") }
                    }
                }
                .buttonStyle(.bordered)
                Text("最低：\(low.map(NoteMath.name(midi:)) ?? "—") · 最高：\(high.map(NoteMath.name(midi:)) ?? "—")")
                if let low, let high {
                    Text(String(localized: "可手动微调测量结果"))
                    Stepper("最低 \(NoteMath.name(midi: low))", value: Binding(get: { low }, set: { self.low = $0 }), in: 24...96)
                    Stepper("最高 \(NoteMath.name(midi: high))", value: Binding(get: { high }, set: { self.high = $0 }), in: 24...96)
                    Button(String(localized: "保存舒适音域")) {
                        guard low <= high else { error = String(localized: "最低音需要低于最高音"); return }
                        onSave(VocalRange(low: low, high: high))
                        dismiss()
                    }
                    .buttonStyle(.borderedProminent)
                }
                if model.status == .denied { Text(String(localized: "请到系统设置中开启麦克风权限。")) }
                if let error { Text(error).foregroundStyle(.red) }
                Spacer()
            }
            .padding()
            .navigationTitle(String(localized: "测量舒适音域"))
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button(String(localized: "关闭")) { dismiss() } } }
            .onDisappear { model.stop() }
        .onChange(of: access.access.allowsPractice) { _, allowed in
            if !allowed { model.stop(); dismiss() }
        }
        }
    }
}
