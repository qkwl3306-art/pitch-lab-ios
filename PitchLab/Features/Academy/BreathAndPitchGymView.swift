import SwiftUI

struct BreathAndPitchGymView: View {
    private let breathing: [AcademyDrill] = [.breath, .sustain, .onset, .steady, .intervals]
    private let scales: [AcademyDrill] = [.major, .minor, .pentatonic, .arpeggio, .chromatic]

    var body: some View {
        List {
            Section("呼吸、起音与稳音") { links(breathing) }
            Section("音阶阶梯") { links(scales) }
        }
        .navigationTitle("呼吸与音准训练")
    }

    private func links(_ drills: [AcademyDrill]) -> some View {
        ForEach(drills) { drill in
            NavigationLink(drill.title) {
                AcademyDrillView(drill: drill).navigationTitle(drill.title)
            }
        }
    }
}

struct AcademyDrillPreview: View {
    let drill: AcademyDrill

    var body: some View {
        List {
            Text(drill.instruction)
            NavigationLink("打开实时练习") {
                AcademyDrillView(drill: drill).navigationTitle(drill.title)
            }
        }
        .navigationTitle(drill.title)
    }
}

struct AcademyDrillView: View {
    @EnvironmentObject private var store: AcademyStore
    @StateObject private var recording = AcademyRecording()
    @State private var slower = true
    @State private var latestScore: Double?
    let drill: AcademyDrill
    var entry: AcademyDayPlan.Entry?

    private var exercise: AcademyExercise {
        AcademyExercise(drill: drill, profile: store.progress.profile, entry: entry, slower: slower)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if drill == .riffs {
                    Toggle("慢速分段", isOn: $slower)
                        .disabled(recording.isRecording || recording.isPlaying)
                        .onChange(of: slower) { _, _ in
                            recording.reset()
                            latestScore = nil
                        }
                }
                AcademyExercisePanel(recording: recording, exercise: exercise)
                if let latestScore, recording.result != nil {
                    AcademyMetric(label: "本次练习得分", value: latestScore, unit: "/ 100")
                }
            }
            .padding()
            .frame(maxWidth: 700, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle(drill.title)
        .onChange(of: recording.result?.id) { _, _ in
            guard let result = recording.result else { return }
            let outcome = exercise.evaluate(result)
            latestScore = outcome.score
            if outcome.score > 0 || outcome.measurements != nil {
                store.save(AcademyPracticeRecord(drill: drill, score: outcome.score, measurements: outcome.measurements,
                                                 mpt: drill == .sustain ? result.stableHold : nil))
            }
        }
    }
}
