import Combine
import Foundation

enum AcademyDrill: String, Codable, CaseIterable, Identifiable {
    case breath, sustain, onset, closure, steady, intervals, major, minor, pentatonic, arpeggio, chromatic, bridge, vibrato, dynamics, riffs

    var id: String { rawValue }

    var title: String {
        switch self {
        case .breath: AppLanguageStore.localized("呼吸与 sss 气流")
        case .sustain: AppLanguageStore.localized("气息耐力测量")
        case .onset: AppLanguageStore.localized("平衡起音")
        case .closure: AppLanguageStore.localized("元音闭合")
        case .steady: AppLanguageStore.localized("单音稳音")
        case .intervals: AppLanguageStore.localized("音程跳进")
        case .major: AppLanguageStore.localized("大调音阶")
        case .minor: AppLanguageStore.localized("自然小调音阶")
        case .pentatonic: AppLanguageStore.localized("五声音阶")
        case .arpeggio: AppLanguageStore.localized("三和弦琶音")
        case .chromatic: AppLanguageStore.localized("半音阶")
        case .bridge: AppLanguageStore.localized("换声区 Siren")
        case .vibrato: AppLanguageStore.localized("颤音控制")
        case .dynamics: AppLanguageStore.localized("Messa di Voce 强弱控制")
        case .riffs: AppLanguageStore.localized("R&B 五声转音")
        }
    }

    var instruction: String {
        switch self {
        case .breath: AppLanguageStore.localized("吸气时感受腰腹轻轻扩张。跟随计时圈缓慢发 sss，保持气流和麦克风距离稳定。")
        case .sustain: AppLanguageStore.localized("自然吸气，轻松唱一个元音。尽量维持音高，感觉需要换气时就结束。计时上限 30 秒。")
        case .onset: AppLanguageStore.localized("先安静一拍，再轻松唱「啊」。让气流和声音一起开始，保持两秒。")
        case .closure: AppLanguageStore.localized("用舒适音高和说话般的音量持续唱「啊」三秒。保持元音和麦克风距离一致。")
        case .steady: AppLanguageStore.localized("先听参考音，等目标音出现时开始模唱。盯住靶心，保持音高和气流稳定。")
        case .intervals: AppLanguageStore.localized("依次唱出目标音，越过中间音。每次跳进后在新音高上站稳。")
        case .major, .minor, .pentatonic, .arpeggio, .chromatic: AppLanguageStore.localized("先听示范，再按目标顺序唱。每个音保持到下一个音出现。")
        case .bridge: AppLanguageStore.localized("用唇颤或「呜」从舒适的低音慢慢滑到高音，穿过换声区，保持音量平稳。")
        case .vibrato: AppLanguageStore.localized("先唱稳音，再放松地持续颤音至少两秒。目标是每秒 4.5–7 次、上下约 30–80 音分。")
        case .dynamics: AppLanguageStore.localized("用同一个音从弱到强再回到弱。跟着菱形包络，保持音高和距离不变。")
        case .riffs: AppLanguageStore.localized("先慢速分组唱五声音型，再跟拍连起来。每个经过音都要清晰。")
        }
    }

    var intervals: [Int] {
        switch self {
        case .steady: [0]
        case .intervals: [0, 4, 0, 7, 0]
        case .major: [0, 2, 4, 5, 7, 5, 4, 2, 0]
        case .minor: [0, 2, 3, 5, 7, 5, 3, 2, 0]
        case .pentatonic: [0, 2, 4, 7, 9, 7, 4, 2, 0]
        case .arpeggio: [0, 4, 7, 12, 7, 4, 0]
        case .chromatic: [0, 1, 2, 3, 4, 5, 4, 3, 2, 1, 0]
        case .riffs: [0, 2, 4, 7, 4, 2, 0, 2, 4, 2, 0]
        default: []
        }
    }
}

struct AcademyProfile: Codable, Equatable {
    var baselineDate = Date()
    let range: VocalRange
    var passaggio: Int?
    let mpt: Double
    let earCorrect: Int
    let earTotal: Int
    let baseline: FiveDimensionScore

    var passaggioZone: ClosedRange<Int>? {
        guard let passaggio, range.low < range.high, (range.low...range.high).contains(passaggio) else { return nil }
        return max(range.low, passaggio - 1)...min(range.high, passaggio + 1)
    }
}

struct AcademyPracticeRecord: Codable, Identifiable, Equatable {
    var id = UUID()
    var date = Date()
    let drill: AcademyDrill
    let score: Double
    let measurements: FiveDimensionScore?
    var mpt: Double?
}

struct AcademyProgress: Codable, Equatable {
    var profile: AcademyProfile?
    var attempts: [AcademyExamAttempt] = []
    var practice: [AcademyPracticeRecord] = []

    var currentLevel: Int {
        guard profile != nil else { return 0 }
        let passed = Set(attempts.filter(\.passed).map(\.level))
        return (1...8).first { !passed.contains($0) } ?? 8
    }

    var completedAcademy: Bool { profile != nil && (1...8).allSatisfy { level in attempts.contains { $0.level == level && $0.passed } } }

    var latestMPT: Double? {
        guard let profile else { return nil }
        return practice.last(where: { $0.date >= profile.baselineDate && $0.mpt != nil })?.mpt ?? profile.mpt
    }

    var radarScores: FiveDimensionScore? {
        guard let profile else { return nil }
        var axes = profile.baseline.values
        for record in practice where record.date >= profile.baselineDate {
            if let measurements = record.measurements {
                for (index, value) in measurements.values.enumerated() {
                    if let value { axes[index] = value }
                }
            }
        }
        return FiveDimensionScore(intonation: axes[0], rhythm: axes[1], breath: axes[2], closure: axes[3], technique: axes[4])
    }
}

@MainActor
final class AcademyStore: ObservableObject {
    @Published private(set) var progress: AcademyProgress
    private let defaults: UserDefaults
    private let key = "vocal-academy-progress-v1"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        progress = defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(AcademyProgress.self, from: $0) } ?? AcademyProgress()
    }

    func save(_ profile: AcademyProfile) {
        var updated = progress
        updated.profile = profile
        persist(updated)
    }

    func updatePassaggio(_ note: Int?) {
        var updated = progress
        updated.profile?.passaggio = note
        persist(updated)
    }

    func save(_ attempt: AcademyExamAttempt) {
        var updated = progress
        updated.attempts.append(attempt)
        persist(updated)
    }

    func save(_ record: AcademyPracticeRecord) {
        var updated = progress
        updated.practice.append(record)
        persist(updated)
    }

    private func persist(_ progress: AcademyProgress) {
        guard let data = try? JSONEncoder().encode(progress) else { return }
        defaults.set(data, forKey: key)
        self.progress = progress
    }
}

struct AcademyEarQuestion: Equatable {
    let promptKey: String
    let optionKeys: [String]
    let correctIndex: Int
    let notes: [Int]

    var prompt: String { AppLanguageStore.localized(promptKey) }
    var options: [String] { optionKeys.map(AppLanguageStore.localized) }

    func events() -> [ToneSequenceEvent] {
        notes.enumerated().map { ToneSequenceEvent(midi: $0.element, onset: Double($0.offset) * 0.48, duration: 0.36) }
    }
}

struct AcademyExamTask: Identifiable {
    let drill: AcademyDrill
    let minimum: Double
    let seconds: Double
    var id: AcademyDrill { drill }
}

struct AcademyExamBlueprint: Identifiable {
    let level: Int
    let passingScore: Double
    let earMinimum: Double
    let singingMinimum: Double
    let questions: [AcademyEarQuestion]
    let tasks: [AcademyExamTask]
    var id: Int { level }

    func grade(answers: [Int], taskScores: [Double]) -> AcademyExamAttempt? {
        guard !questions.isEmpty, !tasks.isEmpty, answers.count == questions.count,
              zip(questions, answers).allSatisfy({ question, answer in question.options.indices.contains(answer) }),
              tasks.count == taskScores.count,
              taskScores.allSatisfy({ $0.isFinite && (0...100).contains($0) }) else { return nil }
        let correct = zip(questions, answers).filter { question, answer in question.correctIndex == answer }.count
        let ear = Double(correct) * 100 / Double(questions.count)
        let singing = taskScores.reduce(0, +) / Double(tasks.count)
        let total = 0.35 * ear + 0.65 * singing
        let passed = ear >= earMinimum && singing >= singingMinimum && total >= passingScore
            && zip(tasks, taskScores).allSatisfy { task, score in score >= task.minimum }
        return AcademyExamAttempt(level: level, ear: ear, singing: singing, total: total, passed: passed, taskScores: taskScores)
    }
}

struct AcademyExamAttempt: Codable, Equatable, Identifiable {
    var id = UUID()
    var date = Date()
    let level: Int
    let ear: Double
    let singing: Double
    let total: Double
    let passed: Bool
    let taskScores: [Double]
}
