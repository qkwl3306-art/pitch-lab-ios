import SwiftUI

struct TechniquesLabView: View {
    private let drills: [AcademyDrill] = [.bridge, .vibrato, .dynamics, .riffs]

    var body: some View {
        List {
            ForEach(drills) { drill in
                NavigationLink {
                    AcademyDrillPreview(drill: drill)
                } label: {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(drill.title).font(.headline)
                        Text(drill.instruction).font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .navigationTitle("大师技巧实验室")
    }
}
