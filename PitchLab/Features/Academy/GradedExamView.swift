import SwiftUI

struct GradedExamView: View {
    @EnvironmentObject private var store: AcademyStore

    var body: some View {
        List {
            Section {
                Text("每级包含听辨与实唱。听辨占 35%，实唱占 65%，并须同时达到两部分及各实唱项的最低分。")
                    .font(.subheadline).foregroundStyle(.secondary)
                if store.progress.profile == nil {
                    NavigationLink("先完成入学测评") { VocalAssessmentView() }
                }
            }
            Section("1–8 级考场") {
                ForEach(AcademyCurriculum.exams) { blueprint in
                    NavigationLink {
                        examDetails(blueprint)
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("L\(blueprint.level) · \(AcademyCurriculum.levels[blueprint.level].title)").font(.headline)
                                Text("\(blueprint.questions.count) 道听辨 · \(blueprint.tasks.count) 项实唱")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if store.progress.attempts.contains(where: { $0.level == blueprint.level && $0.passed }) {
                                Label("已通过", systemImage: "checkmark.seal").font(.caption).foregroundStyle(.teal)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("视唱练耳考级")
    }

    private func examDetails(_ blueprint: AcademyExamBlueprint) -> some View {
        List {
            Section("通过标准") {
                AcademyMetric(label: "总分", value: blueprint.passingScore, unit: "/ 100")
                AcademyMetric(label: "听辨最低分", value: blueprint.earMinimum, unit: "/ 100")
                AcademyMetric(label: "实唱最低分", value: blueprint.singingMinimum, unit: "/ 100")
            }
            Section("实唱任务") {
                ForEach(blueprint.tasks) { task in
                    LabeledContent(task.drill.title) {
                        Text(task.minimum, format: .number.precision(.fractionLength(0)))
                    }
                }
            }
            Section {
                if let profile = store.progress.profile, blueprint.level <= store.progress.currentLevel {
                    if blueprint.tasks.contains(where: { !AcademyExercise(drill: $0.drill, profile: profile, task: $0).fitsExamRange }) {
                        Text("当前舒适音域无法涵盖整段视唱。可先练习音阶，或重新测量舒适音域。")
                            .foregroundStyle(.secondary)
                        NavigationLink("重做入学测评") { VocalAssessmentView() }
                    } else if profile.passaggioZone == nil && blueprint.tasks.contains(where: { $0.drill == .bridge }) {
                        NavigationLink("设置换声点") { AcademyPassaggioEditor(profile: profile) }
                    } else {
                        NavigationLink("开始考级") {
                            AcademyExamSession(blueprint: blueprint, profile: profile)
                                .navigationTitle("L\(blueprint.level) 考级")
                                .navigationBarTitleDisplayMode(.inline)
                        }
                    }
                } else {
                    Text("完成入学测评和前一级考核后解锁。").foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("L\(blueprint.level) 考级")
    }
}

private struct AcademyExamSession: View {
    @EnvironmentObject private var store: AcademyStore
    @StateObject private var recording = AcademyRecording()
    @State private var answers: [Int] = []
    @State private var taskScores: [Double] = []
    @State private var attempt: AcademyExamAttempt?
    let blueprint: AcademyExamBlueprint
    let profile: AcademyProfile

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                ProgressView(value: Double(answers.count + taskScores.count),
                             total: Double(blueprint.questions.count + blueprint.tasks.count))
                if let attempt {
                    attemptResults(attempt)
                } else if answers.count < blueprint.questions.count {
                    AcademyEarQuestionView(question: blueprint.questions[answers.count], position: answers.count + 1,
                                           count: blueprint.questions.count, recording: recording) { answers.append($0) }
                        .id(answers.count)
                } else if taskScores.count < blueprint.tasks.count {
                    singingTask(blueprint.tasks[taskScores.count])
                        .id(taskScores.count)
                }
            }
            .padding()
            .frame(maxWidth: 700, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .onDisappear { recording.cancel() }
    }

    private func singingTask(_ task: AcademyExamTask) -> some View {
        let exercise = AcademyExercise(drill: task.drill, profile: profile, task: task)
        return VStack(alignment: .leading, spacing: 14) {
            Text("实唱 \(taskScores.count + 1) / \(blueprint.tasks.count)").font(.caption)
            Text(task.drill.title).font(.title2.bold())
            if recording.result == nil {
                AcademyExercisePanel(recording: recording, exercise: exercise, exam: true)
            } else {
                Button("提交本项") { submit(exercise) }.buttonStyle(.borderedProminent)
            }
        }
    }

    private func submit(_ exercise: AcademyExercise) {
        guard let result = recording.result, taskScores.count < blueprint.tasks.count else { return }
        taskScores.append(exercise.evaluate(result).score)
        recording.reset()
        if let grade = blueprint.grade(answers: answers, taskScores: taskScores) {
            store.save(grade)
            attempt = grade
        }
    }

    private func attemptResults(_ attempt: AcademyExamAttempt) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            let status: LocalizedStringKey = attempt.passed ? "已通过" : "尚未通过"
            Label(status, systemImage: attempt.passed ? "checkmark.seal.fill" : "arrow.counterclockwise")
                .font(.title2.bold())
            AcademyMetric(label: "总分", value: attempt.total, unit: "/ 100")
            AcademyMetric(label: "听辨", value: attempt.ear, unit: "/ 100")
            AcademyMetric(label: "实唱", value: attempt.singing, unit: "/ 100")
            ForEach(Array(blueprint.tasks.enumerated()), id: \.offset) { item in
                let score = attempt.taskScores[item.offset]
                LabeledContent(item.element.drill.title) {
                    Text(score, format: .number.precision(.fractionLength(1)))
                        .foregroundStyle(score >= item.element.minimum ? Color.teal : .orange)
                }
            }
            Button("再考一次") {
                recording.reset()
                answers = []
                taskScores = []
                self.attempt = nil
            }
            .buttonStyle(.bordered)
        }
    }
}
