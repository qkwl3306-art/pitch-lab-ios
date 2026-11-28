import SwiftUI

struct RadarChartView: View {
    let scores: FiveDimensionScore
    var baseline: FiveDimensionScore?

    private let names: [LocalizedStringKey] = ["音准精度", "节奏稳定", "气息耐力", "闭合纯净度", "技巧控制"]

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Canvas { context, size in
                let center = CGPoint(x: size.width / 2, y: size.height / 2)
                let radius = min(size.width, size.height) * 0.43
                func point(_ axis: Int, _ score: Double) -> CGPoint {
                    let angle = Double(axis) * 2 * .pi / Double(names.count) - .pi / 2
                    let scale = CGFloat(score / 100) * radius
                    return CGPoint(x: center.x + CGFloat(cos(angle)) * scale, y: center.y + CGFloat(sin(angle)) * scale)
                }
                func polygon(_ values: [Double?]) -> Path {
                    var path = Path()
                    for index in values.indices {
                        let next = (index + 1) % values.count
                        guard let from = values[index], let to = values[next] else { continue }
                        path.move(to: point(index, from))
                        path.addLine(to: point(next, to))
                    }
                    return path
                }
                for ring in [25.0, 50, 75, 100] {
                    context.stroke(polygon(Array(repeating: ring, count: 5)), with: .color(.secondary.opacity(0.22)))
                }
                for axis in names.indices {
                    var spoke = Path()
                    spoke.move(to: center)
                    spoke.addLine(to: point(axis, 100))
                    context.stroke(spoke, with: .color(.secondary.opacity(0.22)))
                }
                if let baseline, baseline != scores {
                    context.stroke(polygon(baseline.values), with: .color(.secondary), style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                }
                let values = scores.values
                if values.allSatisfy({ $0 != nil }) {
                    var fill = Path()
                    fill.addLines(values.enumerated().map { point($0.offset, $0.element ?? 0) })
                    fill.closeSubpath()
                    context.fill(fill, with: .color(.teal.opacity(0.18)))
                }
                context.stroke(polygon(values), with: .color(.teal), lineWidth: 2.5)
                for (axis, score) in values.enumerated() {
                    guard let score else { continue }
                    let end = point(axis, score)
                    let dot = Path(ellipseIn: CGRect(x: end.x - 3, y: end.y - 3, width: 6, height: 6))
                    context.fill(dot, with: .color(.teal))
                }
            }
            .frame(height: 168)
            .accessibilityHidden(true)
            .overlay(alignment: .topTrailing) {
                if let baseline, baseline != scores {
                    Text("虚线为入学基线").font(.caption).foregroundStyle(.secondary).accessibilityHidden(true)
                }
            }

            ForEach(names.indices, id: \.self) { index in
                let value = scores.values[index]
                AcademyMetric(label: names[index], value: value, unit: "/ 100")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("五维声学技术雷达")
    }
}
