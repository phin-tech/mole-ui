import SwiftUI
import Charts
import MoleKit

extension Color {
    /// Validated two-series pair, stepped separately for light and dark.
    static let series1 = Color(light: 0x257DE0, dark: 0x338CED)
    static let series2 = Color(light: 0xF47230, dark: 0xE76624)

    private init(light: Int, dark: Int) {
        self.init(nsColor: NSColor(name: nil) { appearance in
            let hex = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
                           blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        })
    }
}

struct Bar: Identifiable, Equatable {
    let id: String
    let label: String
    let value: Double
    var highlighted = false
}

/// Ranked horizontal bars of sizes. Every bar carries its value; hover shows the full name.
struct SizeBarChart: View {
    let bars: [Bar]
    /// Legend names when `highlighted` splits the bars into two groups.
    var groups: (normal: String, highlighted: String)?
    var onSelect: ((Bar) -> Void)?
    @State private var hovered: String?

    private func group(_ bar: Bar) -> String {
        guard let groups else { return "Size" }
        return bar.highlighted ? groups.highlighted : groups.normal
    }

    var body: some View {
        Chart(bars) { bar in
            BarMark(x: .value("Size", bar.value), y: .value("Item", bar.id), height: .fixed(14))
                .foregroundStyle(by: .value("Kind", group(bar)))
                .cornerRadius(4)
                .opacity(hovered == nil || hovered == bar.id ? 1 : 0.5)
                .annotation(position: .trailing, spacing: 6) {
                    Text(bytes(bar.value)).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                }
                .accessibilityLabel(bar.label)
                .accessibilityValue(bytes(bar.value))
        }
        .chartForegroundStyleScale(domain: groups.map { [$0.normal, $0.highlighted] } ?? ["Size"],
                                   range: groups == nil ? [Color.series1] : [Color.series1, Color.series2])
        .chartLegend(groups == nil ? .hidden : .visible)
        .chartXAxis(.hidden)
        // Room for the value label beyond the longest bar.
        .chartXScale(domain: 0...((bars.map(\.value).max() ?? 1) * 1.18))
        .chartYScale(domain: bars.map(\.id))
        .chartYAxis {
            AxisMarks(preset: .extended, position: .leading) { value in
                AxisValueLabel {
                    if let id = value.as(String.self), let bar = bars.first(where: { $0.id == id }) {
                        Text(bar.label).lineLimit(1).truncationMode(.middle).frame(width: 180, alignment: .trailing)
                    }
                }
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geometry in
                Rectangle().fill(.clear).contentShape(Rectangle())
                    .onContinuousHover { phase in
                        if case .active(let point) = phase { hovered = id(at: point, proxy, geometry) }
                        else { hovered = nil }
                    }
                    .onTapGesture { point in
                        if let id = id(at: point, proxy, geometry), let bar = bars.first(where: { $0.id == id }) {
                            onSelect?(bar)
                        }
                    }
                    .help(bars.first { $0.id == hovered }.map { "\($0.label)\n\(bytes($0.value))" } ?? "")
            }
        }
        .frame(height: CGFloat(bars.count) * 24 + (groups == nil ? 8 : 32))
    }

    private func id(at point: CGPoint, _ proxy: ChartProxy, _ geometry: GeometryProxy) -> String? {
        guard let frame = proxy.plotFrame else { return nil }
        return proxy.value(atY: point.y - geometry[frame].origin.y, as: String.self)
    }
}

struct Sample: Identifiable {
    var id: Date { time }
    let time: Date
    let cpu: Double
    let memory: Double
    let down: Double
    let up: Double
}

/// One or two series over the last five minutes, with a crosshair on hover.
struct TrendChart: View {
    struct Series {
        let name: String
        let color: Color
        let value: (Sample) -> Double
    }

    let samples: [Sample]
    let series: [Series]
    /// Fixed upper bound; nil fits the data.
    var maximum: Double?
    let format: (Double) -> String
    @State private var hover: Date?

    private var picked: Sample? {
        guard let hover else { return nil }
        return samples.min { abs($0.time.timeIntervalSince(hover)) < abs($1.time.timeIntervalSince(hover)) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            // Current values, or the hovered moment's. Doubles as the legend.
            HStack(spacing: 14) {
                if let shown = picked ?? samples.last {
                    ForEach(series, id: \.name) { s in
                        HStack(spacing: 5) {
                            if series.count > 1 {
                                Capsule().fill(s.color).frame(width: 12, height: 3)
                                Text(s.name).foregroundStyle(.secondary)
                            }
                            Text(format(s.value(shown))).fontWeight(.semibold).monospacedDigit()
                        }
                    }
                    if picked != nil {
                        Text(shown.time, format: .dateTime.hour().minute().second()).foregroundStyle(.secondary)
                    }
                }
            }
            .font(.callout)
            chart
        }
    }

    private var chart: some View {
        let end = samples.last?.time ?? .now
        let top = maximum ?? max((samples.flatMap { sample in series.map { $0.value(sample) } }.max() ?? 0) * 1.15, 0.1)
        return Chart {
            ForEach(series, id: \.name) { s in
                ForEach(samples) { sample in
                    if series.count == 1 {
                        AreaMark(x: .value("Time", sample.time), y: .value(s.name, s.value(sample)))
                            .foregroundStyle(s.color.opacity(0.12))
                    }
                    LineMark(x: .value("Time", sample.time), y: .value(s.name, s.value(sample)),
                             series: .value("Series", s.name))
                        .foregroundStyle(s.color)
                        .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                }
            }
            if let picked {
                RuleMark(x: .value("Time", picked.time)).foregroundStyle(.secondary.opacity(0.5))
                ForEach(series, id: \.name) { s in
                    PointMark(x: .value("Time", picked.time), y: .value(s.name, s.value(picked)))
                        .foregroundStyle(s.color)
                        .symbolSize(64)
                }
            }
        }
        .chartXScale(domain: end.addingTimeInterval(-300)...end)
        .chartYScale(domain: 0...top)
        .chartXAxis(.hidden)
        .chartYAxis { AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) }
        .chartOverlay { proxy in
            GeometryReader { geometry in
                Rectangle().fill(.clear).contentShape(Rectangle())
                    .onContinuousHover { phase in
                        if case .active(let point) = phase, let frame = proxy.plotFrame {
                            hover = proxy.value(atX: point.x - geometry[frame].origin.x, as: Date.self)
                        } else {
                            hover = nil
                        }
                    }
            }
        }
        .frame(height: 90)
    }
}

struct CoreChart: View {
    let usage: [Double]
    @State private var hovered: String?

    var body: some View {
        Chart(Array(usage.enumerated()), id: \.offset) { index, value in
            BarMark(x: .value("Core", "\(index + 1)"), y: .value("Usage", value), width: .ratio(0.6))
                .foregroundStyle(Color.series1)
                .cornerRadius(4)
                .opacity(hovered == nil || hovered == "\(index + 1)" ? 1 : 0.5)
                .annotation(position: .top) {
                    if hovered == "\(index + 1)" { Text("\(Int(value))%").font(.caption).monospacedDigit() }
                }
        }
        .chartYScale(domain: 0...100)
        .chartYAxis { AxisMarks(position: .trailing, values: [0, 50, 100]) }
        .chartOverlay { proxy in
            GeometryReader { geometry in
                Rectangle().fill(.clear).contentShape(Rectangle())
                    .onContinuousHover { phase in
                        if case .active(let point) = phase, let frame = proxy.plotFrame {
                            hovered = proxy.value(atX: point.x - geometry[frame].origin.x, as: String.self)
                        } else {
                            hovered = nil
                        }
                    }
            }
        }
        .frame(height: 90)
    }
}
