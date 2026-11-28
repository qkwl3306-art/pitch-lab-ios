import Foundation

enum PracticeAccess: Equatable {
    case unlocked

    static func evaluate(trialStarted: Date?, purchased: Bool, now: Date) -> Self {
        .unlocked
    }

    var allowsPractice: Bool { true }
}
