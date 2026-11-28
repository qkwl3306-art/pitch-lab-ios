import Combine

@MainActor
final class PracticeAccessStore: ObservableObject {
    @Published private(set) var access: PracticeAccess = .unlocked

    func run() async {
        updateAccess()
    }

    func updateAccess() {
        access = .unlocked
    }
}
