import SwiftUI
import Charts
import MoleKit

@MainActor @Observable
final class HistoryModel {
    var sessions: [History.Session] = []
    var error: String?

    func load() async {
        do {
            let data = try await MoleProcess(["history", "--json", "--limit", "200"], mergeErrors: false).collect()
            sessions = try decodeMole(History.self, from: data).sessions
            error = nil
        } catch is CancellationError {
        } catch {
            self.error = error.localizedDescription
        }
    }
}

struct HistoryView: View {
    var model: HistoryModel
    @State private var hovered: Date?

    private struct Row: Identifiable {
        let id: Int
        let session: History.Session
    }

    var body: some View {
        VStack(spacing: 0) {
            ErrorBanner(message: model.error)
            freedChart
            Table(model.sessions.enumerated().map { Row(id: $0.offset, session: $0.element) }) {
                TableColumn("When") { Text($0.session.startedAt ?? "–") }.width(min: 140)
                TableColumn("Command") { Text($0.session.command) }
                TableColumn("Items") { Text("\($0.session.items ?? 0)").monospacedDigit() }.width(60)
                TableColumn("Size") { Text($0.session.size ?? "–").monospacedDigit() }.width(80)
                TableColumn("Removed") { Text("\($0.session.actions?.removed ?? 0)") }.width(70)
                TableColumn("Trashed") { Text("\($0.session.actions?.trashed ?? 0)") }.width(70)
                TableColumn("Failed") { Text("\($0.session.actions?.failed ?? 0)") }.width(60)
            }
        }
        .task { await model.load() }
    }

    private struct Day: Identifiable {
        var id: Date { date }
        let date: Date
        let bytes: Double
    }

    private var days: [Day] {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd"
        var totals: [Date: Double] = [:]
        for session in model.sessions {
            guard let day = session.startedAt.flatMap({ format.date(from: String($0.prefix(10))) }),
                  session.freedBytes > 0 else { continue }
            totals[day, default: 0] += session.freedBytes
        }
        return totals.map { Day(date: $0.key, bytes: $0.value) }.sorted { $0.date < $1.date }
    }

    @ViewBuilder private var freedChart: some View {
        let days = days
        if !days.isEmpty {
            VStack(alignment: .leading) {
                HStack {
                    Text("Space freed per day").font(.headline)
                    Spacer()
                    if let day = days.first(where: { Calendar.current.isDate($0.date, inSameDayAs: hovered ?? .distantPast) }) {
                        Text("\(day.date.formatted(date: .abbreviated, time: .omitted)): \(bytes(day.bytes))")
                    } else {
                        Text("\(bytes(days.reduce(0) { $0 + $1.bytes })) in total").foregroundStyle(.secondary)
                    }
                }
                Chart(days) { day in
                    BarMark(x: .value("Day", day.date, unit: .day), y: .value("Freed", day.bytes))
                        .foregroundStyle(Color.series1)
                        .cornerRadius(4)
                }
                .chartXScale(domain: domain(days))
                .chartYAxis {
                    AxisMarks(values: .automatic(desiredCount: 4)) { value in
                        AxisGridLine()
                        AxisValueLabel { Text(bytes(value.as(Double.self))) }
                    }
                }
                .chartOverlay { proxy in
                    GeometryReader { geometry in
                        Rectangle().fill(.clear).contentShape(Rectangle())
                            .onContinuousHover { phase in
                                if case .active(let point) = phase, let frame = proxy.plotFrame {
                                    hovered = proxy.value(atX: point.x - geometry[frame].origin.x, as: Date.self)
                                } else {
                                    hovered = nil
                                }
                            }
                    }
                }
                .frame(height: 140)
            }
            .padding()
        }
    }

    /// At least a month wide, so a single session is not one giant bar.
    private func domain(_ days: [Day]) -> ClosedRange<Date> {
        let end = Calendar.current.date(byAdding: .day, value: 1, to: days.last?.date ?? .now) ?? .now
        let month = Calendar.current.date(byAdding: .day, value: -30, to: end) ?? end
        return min(days.first?.date ?? month, month)...end
    }
}
