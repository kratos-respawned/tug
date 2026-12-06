import Charts
import SwiftUI

struct StatsTab: View {
    let container: Container
    let engine: any Engine
    @State private var samples: [Usage] = []

    var body: some View {
        let latest = samples.last ?? .idle
        Grid(horizontalSpacing: 1, verticalSpacing: 1) {
            GridRow {
                StatChart(title: "CPU", samples: samples, series: [.init("now", \.cpu, Theme.accent, Format.percent)],
                          latest: latest)
                StatChart(title: "Memory" + memoryLimit, samples: samples,
                          series: [.init("now", \.memoryMiB, Theme.text, { Format.bytes(Int64($0 * 1_048_576)) })], latest: latest)
            }
            GridRow {
                StatChart(title: "Network", samples: samples,
                          series: [.init("in", \.networkIn, Theme.text, Format.rate), .init("out", \.networkOut, Theme.accent, Format.rate)],
                          latest: latest)
                StatChart(title: "Disk", samples: samples,
                          series: [.init("read", \.diskRead, Theme.text, Format.rate), .init("write", \.diskWrite, Theme.accent, Format.rate)],
                          latest: latest)
            }
        }
        .background(Theme.border)
        .task(id: container.id) {
            samples = []
            for await sample in engine.stats(of: container.id) {
                samples.append(sample)
                if samples.count > 90 { samples.removeFirst(samples.count - 90) }
            }
        }
    }

    private var memoryLimit: String {
        container.memoryLimit > 0 ? ", limit \(Format.bytes(container.memoryLimit))" : ""
    }
}

private extension Usage {
    var memoryMiB: Double { Double(memory) / 1_048_576 }
}

private struct Series {
    let name: String
    let value: KeyPath<Usage, Double>
    let color: Color
    let format: (Double) -> String

    init(_ name: String, _ value: KeyPath<Usage, Double>, _ color: Color, _ format: @escaping (Double) -> String) {
        self.name = name
        self.value = value
        self.color = color
        self.format = format
    }
}

private struct StatChart: View {
    let title: String
    let samples: [Usage]
    let series: [Series]
    let latest: Usage

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                Caption(title)
                Spacer()
                ForEach(series, id: \.name) { line in
                    HStack(spacing: 5) {
                        RoundedRectangle(cornerRadius: 1).fill(line.color).frame(width: 8, height: 2)
                        Text(series.count > 1 ? "\(line.name) \(line.format(latest[keyPath: line.value]))" : line.format(latest[keyPath: line.value]))
                            .font(Theme.mono(11))
                            .foregroundStyle(Theme.text)
                            .monospacedDigit()
                    }
                }
            }
            Chart {
                ForEach(series, id: \.name) { line in
                    ForEach(Array(samples.enumerated()), id: \.offset) { index, sample in
                        LineMark(x: .value("Second", index + 90 - samples.count), y: .value(line.name, sample[keyPath: line.value]))
                            .foregroundStyle(by: .value("Series", line.name))
                            .interpolationMethod(.monotone)
                            .lineStyle(StrokeStyle(lineWidth: 1.5))
                    }
                }
            }
            .chartForegroundStyleScale(domain: series.map(\.name), range: series.map(\.color))
            .chartLegend(.hidden)
            .chartXScale(domain: 0...89)
            .chartXAxis(.hidden)
            .chartYAxis {
                AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { mark in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 1)).foregroundStyle(Theme.border)
                    AxisValueLabel {
                        if let number = mark.as(Double.self) {
                            Text(number == 0 ? "0" : series[0].format(number)).font(Theme.mono(9)).foregroundStyle(Theme.faint)
                        }
                    }
                }
            }
            .accessibilityLabel("\(title) over the last 90 seconds")
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.background)
    }
}
