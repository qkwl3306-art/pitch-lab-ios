import SwiftUI

struct ClosureLabView: View {
    @State private var lesson = 0

    private let lessons: [(LocalizedStringKey, LocalizedStringKey)] = [
        ("气泡音找闭合边缘", "轻轻试一两下短促气泡音，感觉微小的声音颗粒就停。回到舒适说话音高，再用「啊」测量。"),
        ("ng / m 哼鸣", "用轻柔的 ng 或 m 维持两秒，感受鼻唇附近的振动，然后平顺打开到「啊」。"),
        ("b / p / g 带元音", "轻声交替 ba、pa、ga。用辅音引出元音，保持下巴放松。最后单独延长「啊」。"),
        ("弱声真声保持", "把「啊」唱轻一些，保持音色和音高。每次练两到三秒，留一拍休息。")
    ]

    var body: some View {
        List {
            Section("四步闭合实操") {
                ForEach(lessons.indices, id: \.self) { index in
                    Button {
                        lesson = index
                    } label: {
                        HStack {
                            Text(lessons[index].0)
                            Spacer()
                            if lesson == index { Image(systemName: "checkmark").foregroundStyle(.teal) }
                        }
                    }
                    .accessibilityAddTraits(lesson == index ? .isSelected : [])
                }
                Text(lessons[lesson].1).foregroundStyle(.secondary)
            }
            Section {
                Text(ClosureMetrics.disclaimer).font(.footnote).foregroundStyle(.secondary)
                NavigationLink("打开实时仪表盘") {
                    PracticeGate { AcademyDrillView(drill: .closure) }
                        .navigationTitle("实时闭合仪表盘")
                }
            }
        }
        .navigationTitle("闭合实验室")
    }
}

struct ClosureDashboard: View {
    @ObservedObject var recording: AcademyRecording

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            let metrics = recording.closure
            let state = metrics?.state ?? .insufficientSignal
            Label(state.label, systemImage: state == .balanced ? "waveform.circle.fill" : "waveform.circle")
                .font(.headline)
                .foregroundStyle(state == .balanced ? Color.teal : .primary)
            AcademyMetric(label: "H1–H2", value: metrics?.h1MinusH2dB, unit: "dB")
            AcademyMetric(label: "HNR", value: metrics?.hnrDB, unit: "dB")
            AcademyMetric(label: "低频 / 2–5 kHz", value: metrics?.spectralTiltDB, unit: "dB")
            AcademyMetric(label: "基频", value: metrics?.f0, unit: "Hz")
            AcademyMetric(label: "音量", value: recording.isRecording ? recording.level : metrics?.rmsDBFS, unit: "dBFS")
            AcademyMetric(label: "置信度", value: metrics.map { $0.confidence * 100 }, unit: "%")
            if let metrics, metrics.state != .insufficientSignal {
                DisclosureGroup("谐波 H1–H8") {
                    ForEach(metrics.harmonicsDBFS.indices, id: \.self) { index in
                        AcademyMetric(label: "H\(index + 1)", value: metrics.harmonicsDBFS[index], unit: "dBFS")
                    }
                }
            }
            AcademyMetric(label: "起音斜率", value: recording.onset?.slopeDBPerSec, unit: "dB/s")
            if let onset = recording.onset {
                Label(onset.state.label, systemImage: "circle.fill")
                    .font(.footnote).foregroundStyle(onset.state == .balanced ? Color.teal : .orange)
            }
            Text(ClosureMetrics.disclaimer).font(.caption).foregroundStyle(.secondary)
        }
        .padding(14)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 16))
    }
}
