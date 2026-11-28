import SwiftUI

struct AcademyHomeView: View {
    @EnvironmentObject private var store: AcademyStore

    private var plan: AcademyDayPlan {
        let progress = store.progress
        return AcademyCurriculum.plan(scores: progress.radarScores, mpt: progress.latestMPT,
                                      range: progress.profile?.range, level: progress.currentLevel)
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    introduction
                }
                if let profile = store.progress.profile {
                    Section("五维声学技术雷达") {
                        if let scores = store.progress.radarScores {
                            RadarChartView(scores: scores, baseline: profile.baseline)
                        }
                        NavigationLink("成长记录") { AcademyGrowthView() }
                    }
                    Section("今日课表 · \(plan.minutes) 分钟") {
                        ForEach(plan.entries) { entry in
                            NavigationLink {
                                AcademyDrillView(drill: entry.drill, entry: entry)
                                    .navigationTitle(entry.drill.title)
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(entry.drill.title)
                                    if let midi = entry.targetMIDI, !entry.drill.intervals.isEmpty {
                                        Text("\(entry.minutes) 分钟 · 起始音 \(NoteMath.name(midi: midi))")
                                            .font(.caption).foregroundStyle(.secondary)
                                    } else {
                                        Text("\(entry.minutes) 分钟").font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }
                }
                Section("实验室与考场") {
                    NavigationLink { BreathAndPitchGymView() } label: { Label("呼吸与音准训练", systemImage: "scope") }
                    NavigationLink { ClosureLabView() } label: { Label("闭合实验室", systemImage: "waveform.path") }
                    NavigationLink { TechniquesLabView() } label: { Label("大师技巧实验室", systemImage: "slider.horizontal.3") }
                    NavigationLink { GradedExamView() } label: { Label("视唱练耳考级", systemImage: "checkmark.seal") }
                }
                Section("L0–L8 学习路径") {
                    ForEach(AcademyCurriculum.levels) { level in
                        NavigationLink {
                            lesson(level)
                        } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                Text("L\(level.number) · \(level.title)").font(.headline)
                                Text(level.objective).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .navigationTitle("学院")
            .toolbar { ToolbarItem(placement: .topBarTrailing) { SupportSettingsButton() } }
        }
    }

    private var introduction: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("从零基础到声乐大师").font(.title2.bold())
            if let profile = store.progress.profile {
                let level = AcademyCurriculum.levels[store.progress.currentLevel]
                Text(store.progress.completedAcademy ? AppLanguageStore.localized("已完成全部八级考核") : AppLanguageStore.localizedFormat("当前 L%lld · %@", level.number, level.title))
                    .font(.headline).foregroundStyle(.teal)
                LabeledContent("舒适音域", value: "\(NoteMath.name(midi: profile.range.low)) – \(NoteMath.name(midi: profile.range.high))")
                AcademyMetric(label: "最长稳定发声（MPT）", value: store.progress.latestMPT, unit: "s")
                LabeledContent("入学听辨", value: "\(profile.earCorrect) / \(profile.earTotal)")
                NavigationLink("设置换声点") { AcademyPassaggioEditor(profile: profile) }
                NavigationLink("重做入学测评") { VocalAssessmentView() }
            } else {
                Text("测量舒适音域、听辨与模唱、气息耐力和元音闭合，生成第一份练音课表。")
                    .foregroundStyle(.secondary)
                NavigationLink("开始入学测评") { VocalAssessmentView() }
                    .font(.headline)
                    .accessibilityIdentifier("academy-assessment")
            }
        }
        .padding(.vertical, 10)
    }

    private func lesson(_ level: AcademyLevel) -> some View {
        List {
            Text(level.objective)
            if level.number == 0 {
                Text("音高表示声音的高低。一个半音等于 100 音分。模唱时先听示范，跟着开始提示进入，再把音保持到下一拍。")
                NavigationLink("开始入学测评") { VocalAssessmentView() }
            }
            ForEach(level.drills) { drill in
                NavigationLink(drill.title) { AcademyDrillPreview(drill: drill) }
            }
        }
        .navigationTitle("L\(level.number) · \(level.title)")
    }
}

struct AcademyPassaggioEditor: View {
    @EnvironmentObject private var store: AcademyStore
    @Environment(\.dismiss) private var dismiss
    @State private var selection: Int?
    let profile: AcademyProfile

    init(profile: AcademyProfile) {
        self.profile = profile
        _selection = State(initialValue: profile.passaggio)
    }

    var body: some View {
        Form {
            Text("轻声从低音滑到高音。选择你感觉到音色或发声方式改变的位置。")
            Picker("换声点", selection: $selection) {
                Text("未发现明显换声点").tag(nil as Int?)
                ForEach((profile.range.low + 1)..<profile.range.high, id: \.self) { note in
                    Text(NoteMath.name(midi: note)).tag(Optional(note))
                }
            }
            Button("保存换声点") {
                store.updatePassaggio(selection)
                dismiss()
            }
        }
        .navigationTitle("设置换声点")
    }
}

private struct AcademyGrowthView: View {
    @EnvironmentObject private var store: AcademyStore

    var body: some View {
        List {
            Section("考级记录") {
                if store.progress.attempts.isEmpty { Text("还没有考级记录").foregroundStyle(.secondary) }
                ForEach(store.progress.attempts.reversed()) { attempt in
                    VStack(alignment: .leading, spacing: 5) {
                        let status = attempt.passed ? AppLanguageStore.localized("已通过") : AppLanguageStore.localized("尚未通过")
                        Text("L\(attempt.level) · \(status) · \(attempt.total, format: .number.precision(.fractionLength(1)))")
                            .font(.headline)
                        Text(attempt.date, format: .dateTime.month().day().hour().minute())
                        Text("听辨 \(attempt.ear, format: .number.precision(.fractionLength(0))) · 实唱 \(attempt.singing, format: .number.precision(.fractionLength(0)))")
                            .font(.caption)
                    }
                }
            }
            Section("练习记录") {
                if store.progress.practice.isEmpty { Text("还没有练习记录").foregroundStyle(.secondary) }
                ForEach(store.progress.practice.reversed()) { record in
                    VStack(alignment: .leading, spacing: 5) {
                        Text(record.drill.title).font(.headline)
                        Text(record.date, format: .dateTime.month().day().hour().minute())
                        AcademyMetric(label: "本次练习得分", value: record.score, unit: "/ 100")
                    }
                }
            }
        }
        .navigationTitle("成长记录")
    }
}
