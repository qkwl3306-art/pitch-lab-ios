import SwiftUI

struct ContentView: View {
    @StateObject private var access = PracticeAccessStore()
    @StateObject private var academy = AcademyStore()
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        TabView {
            AcademyHomeView()
                .tabItem { Label("学院", systemImage: "graduationcap") }
            PracticeGate { PitchView() }
                .tabItem { Label("测音高", systemImage: "waveform") }
            PracticeGate { PianoView() }
                .tabItem { Label("钢琴", systemImage: "pianokeys") }
            QuizView()
                .tabItem { Label("听音测试", systemImage: "ear.badge.waveform") }
            PracticeView()
                .tabItem { Label("练唱", systemImage: "music.note.list") }
        }
        .tint(.mint)
        .environmentObject(access)
        .environmentObject(academy)
        .task { await access.run() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { access.updateAccess() }
        }
    }
}
