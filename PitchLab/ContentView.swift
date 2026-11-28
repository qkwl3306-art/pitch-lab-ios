import SwiftUI

struct ContentView: View {
    @StateObject private var languageStore = AppLanguageStore.shared
    @StateObject private var academy = AcademyStore()
    @State private var selectedTab: Tab = .academy

    private enum Tab: Hashable {
        case academy, pitch, piano, quiz, singing
    }

    var body: some View {
        TabView(selection: $selectedTab) {
            AcademyHomeView()
                .tabItem { Label("学院", systemImage: "graduationcap") }
                .tag(Tab.academy)
            PitchView()
                .tabItem { Label("测音高", systemImage: "waveform") }
                .tag(Tab.pitch)
            PianoView()
                .tabItem { Label("钢琴", systemImage: "pianokeys") }
                .tag(Tab.piano)
            QuizView()
                .tabItem { Label("听音测试", systemImage: "ear.badge.waveform") }
                .tag(Tab.quiz)
            PracticeView()
                .tabItem { Label("练唱", systemImage: "music.note.list") }
                .tag(Tab.singing)
        }
        .tint(.mint)
        .environmentObject(academy)
        .environmentObject(languageStore)
        .environment(\.locale, languageStore.locale)
        .id(languageStore.effectiveLanguageCode)
    }
}
