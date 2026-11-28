import SwiftUI

struct PracticeAccessPanel: View {
    var body: some View { EmptyView() }
}

struct PracticeGate<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View { content() }
}
