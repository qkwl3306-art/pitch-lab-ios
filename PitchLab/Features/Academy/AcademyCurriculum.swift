import Foundation

struct AcademyLevel: Identifiable {
    let number: Int
    let title: String
    let objective: String
    let drills: [AcademyDrill]
    var id: Int { number }
}

struct AcademyDayPlan {
    struct Entry: Identifiable {
        let drill: AcademyDrill
        let minutes: Int
        let targetMIDI: Int?
        let holdSeconds: Double
        var id: AcademyDrill { drill }
    }

    let entries: [Entry]
    var minutes: Int { entries.reduce(0) { $0 + $1.minutes } }
}

enum AcademyCurriculum {
    static let levels = [
        AcademyLevel(number: 0, title: String(localized: "零基础入门"), objective: String(localized: "认识音高、音分和节拍，完成四步入学测评。"), drills: []),
        AcademyLevel(number: 1, title: String(localized: "呼吸与起音"), objective: String(localized: "先建立均匀的气流，再让声音和气流同时开始。"), drills: [.breath, .sustain, .onset]),
        AcademyLevel(number: 2, title: String(localized: "声带闭合地基"), objective: String(localized: "从轻柔哼鸣过渡到舒适的稳态元音。"), drills: [.closure, .onset]),
        AcademyLevel(number: 3, title: String(localized: "单音与音程稳音"), objective: String(localized: "模唱目标音，把音程跳进和稳音连起来。"), drills: [.steady, .intervals]),
        AcademyLevel(number: 4, title: String(localized: "音阶与视唱练耳"), objective: String(localized: "辨认调式和音型，按谱唱大小调、五声与琶音。"), drills: [.major, .minor, .pentatonic, .arpeggio, .chromatic]),
        AcademyLevel(number: 5, title: String(localized: "换声区桥接与混声"), objective: String(localized: "逐步滑过换声区，听辨跳音和音量突变。"), drills: [.bridge, .arpeggio]),
        AcademyLevel(number: 6, title: String(localized: "颤音与强弱控制"), objective: String(localized: "在固定音高上练强弱包络，再练均匀的颤音。"), drills: [.vibrato, .dynamics]),
        AcademyLevel(number: 7, title: String(localized: "转音敏捷与风格演绎"), objective: String(localized: "把五声音型以稳定节奏连成 R&B 转音。"), drills: [.riffs, .pentatonic, .chromatic]),
        AcademyLevel(number: 8, title: String(localized: "大师综合考核"), objective: String(localized: "综合视唱、换声、颤音、强弱与转音。"), drills: [.bridge, .vibrato, .dynamics, .riffs])
    ]

    static func plan(scores: FiveDimensionScore?, mpt: Double?, range: VocalRange?, level: Int = 8) -> AcademyDayPlan {
        let values = scores?.values ?? [nil, nil, nil, nil, nil]
        let available = Set(levels.filter { $0.number <= max(3, level) }.flatMap(\.drills))
        let preferred: [[AcademyDrill]] = [
            [.steady, .intervals], [.major, .intervals], [.breath], [.closure], [.dynamics, .bridge, .steady]
        ]
        let priority = values.indices.sorted {
            let lhs = values[$0] ?? -1
            let rhs = values[$1] ?? -1
            return lhs == rhs ? $0 < $1 : lhs < rhs
        }
        var drills: [AcademyDrill] = []
        for index in priority {
            if let drill = preferred[index].first(where: { available.contains($0) && !drills.contains($0) }) {
                drills.append(drill)
            }
            if drills.count == 3 { break }
        }
        let hold = min(9, max(2, (mpt ?? 7) * 0.6))
        let minutes = (mpt ?? 7) < 6 ? [7, 5, 4] : [9, 7, 5]
        return AcademyDayPlan(entries: drills.enumerated().map { index, drill in
            AcademyDayPlan.Entry(drill: drill, minutes: minutes[index], targetMIDI: clampedTonic(for: drill, range: range), holdSeconds: hold)
        })
    }

    static func clampedTonic(for drill: AcademyDrill, range: VocalRange?) -> Int {
        let range = range ?? VocalRange(low: 55, high: 76)
        let low = min(range.low, range.high)
        let high = max(range.low, range.high)
        let top = max(low, high - (drill.intervals.max() ?? 0))
        return min(top, max(low, (low + high) / 2 - 2))
    }

    static func events(for drill: AcademyDrill, tonic: Int, range: VocalRange?, hold: Double, exam: Bool, slower: Bool) -> [ToneSequenceEvent] {
        let duration = drill == .steady ? hold : drill == .riffs ? (slower ? 0.48 : 0.27) : (exam ? 0.50 : 0.68)
        let countIn = drill == .steady ? 1 : 2 * duration
        var offsets = drill.intervals
        let span = offsets.max() ?? 0
        let fitsAbove = range.map { tonic + span <= $0.high } ?? true
        let root = fitsAbove ? tonic : (range?.high ?? tonic)
        if !fitsAbove { offsets = offsets.map { -$0 } }
        // Use the reachable portion of the same pattern. The caller can require a minimum exam range.
        return offsets.compactMap { offset -> Int? in
            let note = root + offset
            guard range.map({ ($0.low...$0.high).contains(note) }) ?? true else { return nil }
            return note
        }.enumerated().map {
            ToneSequenceEvent(midi: $0.element, onset: countIn + Double($0.offset) * duration, duration: duration)
        }
    }

    static let assessmentQuestions = [
        direction([60, 64], 0), direction([64, 60], 1), direction([62, 62], 2)
    ]

    static let exams: [AcademyExamBlueprint] = [
        blueprint(1, 63, [direction([60, 64], 0), direction([65, 65], 2), direction([64, 60], 1)], [(.breath, 55, 5), (.onset, 50, 4)]),
        blueprint(2, 66, [direction([67, 62], 1), interval([60, 67], 2), direction([64, 64], 2)], [(.closure, 55, 5), (.onset, 55, 4)]),
        blueprint(3, 68, [interval([62, 64], 0), interval([65, 69], 1), interval([60, 67], 2), direction([65, 60], 1)], [(.steady, 65, 4), (.intervals, 55, 4)]),
        blueprint(4, 70, [mode([60, 64, 67], 0), mode([62, 65, 69], 1), interval([64, 68], 1), interval([62, 69], 2)], [(.major, 60, 4), (.minor, 60, 4), (.arpeggio, 55, 4)]),
        blueprint(5, 72, [shape([60, 64, 67, 64], 0), shape([67, 64, 60, 64], 1), mode([65, 68, 72], 1), interval([60, 67], 2)], [(.bridge, 65, 7), (.arpeggio, 65, 4)]),
        blueprint(6, 74, [shape([67, 64, 62, 64], 1), mode([62, 66, 69], 0), interval([64, 66], 0), shape([60, 62, 64, 67], 2)], [(.vibrato, 65, 5), (.dynamics, 65, 6)]),
        blueprint(7, 77, [shape([62, 64, 66, 69, 66], 0), interval([62, 66], 1), mode([60, 63, 67], 1), shape([60, 62, 64, 67], 2), interval([64, 71], 2)], [(.riffs, 65, 4), (.pentatonic, 70, 4), (.chromatic, 65, 4)]),
        blueprint(8, 80, [mode([63, 67, 70], 0), shape([70, 67, 65, 63, 65], 1), interval([65, 72], 2), mode([64, 67, 71], 1), shape([60, 62, 64, 67, 64], 0)], [(.arpeggio, 72, 4), (.bridge, 70, 7), (.vibrato, 70, 5), (.dynamics, 70, 7), (.riffs, 70, 4)])
    ]

    private static func blueprint(_ level: Int, _ pass: Double, _ questions: [AcademyEarQuestion], _ tasks: [(AcademyDrill, Double, Double)]) -> AcademyExamBlueprint {
        AcademyExamBlueprint(level: level, passingScore: pass, earMinimum: level >= 7 ? 80 : 60,
                             singingMinimum: pass - 8, questions: questions,
                             tasks: tasks.map { AcademyExamTask(drill: $0.0, minimum: $0.1, seconds: $0.2) })
    }

    private static func direction(_ notes: [Int], _ correct: Int) -> AcademyEarQuestion {
        AcademyEarQuestion(prompt: String(localized: "第二个音比第一个音怎样？"),
                           options: [String(localized: "更高"), String(localized: "更低"), String(localized: "相同")],
                           correctIndex: correct, notes: notes)
    }

    private static func interval(_ notes: [Int], _ correct: Int) -> AcademyEarQuestion {
        AcademyEarQuestion(prompt: String(localized: "两个音之间的音程是什么？"),
                           options: [String(localized: "大二度"), String(localized: "大三度"), String(localized: "纯五度")],
                           correctIndex: correct, notes: notes)
    }

    private static func mode(_ notes: [Int], _ correct: Int) -> AcademyEarQuestion {
        AcademyEarQuestion(prompt: String(localized: "这组分解和弦属于哪种调式？"),
                           options: [String(localized: "大调"), String(localized: "小调")], correctIndex: correct, notes: notes)
    }

    private static func shape(_ notes: [Int], _ correct: Int) -> AcademyEarQuestion {
        AcademyEarQuestion(prompt: String(localized: "这段旋律的走向是什么？"),
                           options: [String(localized: "先升后降"), String(localized: "先降后升"), String(localized: "持续上行")],
                           correctIndex: correct, notes: notes)
    }
}
