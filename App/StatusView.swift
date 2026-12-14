import SwiftUI
import MoleKit

@MainActor @Observable
final class StatusModel {
    var status: SystemStatus?
    var error: String?
    var samples: [Sample] = []

    /// Streams snapshots until the surrounding task is cancelled.
    func watch() async {
        error = nil
        samples = []  // A gap while hidden would otherwise draw as a straight line.
        do {
            let process = try MoleProcess(["status", "--watch", "--interval", "2s"], mergeErrors: false)
            let chunks = try process.start()
            process.closeInput()
            var buffer = LineBuffer()
            await withTaskCancellationHandler {
                for await chunk in chunks {
                    for line in buffer.append(chunk) {
                        do { record(try decodeMole(SystemStatus.self, from: Data(line.utf8))) }
                        catch { self.error = "Could not read Mole's status output: \(error)" }
                    }
                }
            } onCancel: {
                process.terminate()
            }
            process.terminate()
            if !Task.isCancelled { error = "mo status stopped unexpectedly." }
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func record(_ snapshot: SystemStatus) {
        status = snapshot
        let active = (snapshot.network ?? []).filter { !($0.ip ?? "").isEmpty }
        samples.append(Sample(
            time: .now,
            cpu: snapshot.cpu?.usage ?? 0,
            memory: snapshot.memory?.usedPercent ?? 0,
            down: active.reduce(0) { $0 + ($1.rxRateMbs ?? 0) },
            up: active.reduce(0) { $0 + ($1.txRateMbs ?? 0) }))
        samples.removeFirst(max(0, samples.count - 150))
    }
}

struct StatusView: View {
    var model: StatusModel

    var body: some View {
        VStack(spacing: 0) {
            ErrorBanner(message: model.error)
            if let status = model.status {
                content(status)
            } else {
                ProgressView("Collecting metrics…").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task { await model.watch() }
    }

    private func content(_ s: SystemStatus) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text("\(s.healthScore ?? 0)")
                        .font(.system(size: 48, weight: .bold, design: .rounded))
                        .foregroundStyle((s.healthScore ?? 0) >= 80 ? .green : (s.healthScore ?? 0) >= 60 ? .orange : .red)
                    VStack(alignment: .leading) {
                        Text(s.healthScoreMsg ?? "").font(.headline)
                        Text([s.hardware?.model, s.hardware?.cpuModel, s.hardware?.totalRam, s.hardware?.osVersion,
                              s.uptime.map { "up \($0)" }].compactMap { $0 }.joined(separator: " · "))
                            .foregroundStyle(.secondary)
                    }
                }
                HStack(alignment: .top, spacing: 16) {
                    card("CPU") {
                        TrendChart(samples: model.samples,
                                   series: [.init(name: "CPU", color: .series1, value: \.cpu)],
                                   maximum: 100, format: percentText)
                        Text("Load \(number(s.cpu?.load1))  \(number(s.cpu?.load5))  \(number(s.cpu?.load15))")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    card("Memory") {
                        TrendChart(samples: model.samples,
                                   series: [.init(name: "Memory", color: .series1, value: \.memory)],
                                   maximum: 100, format: percentText)
                        Text("\(bytes(s.memory?.used)) of \(bytes(s.memory?.total)) · swap \(bytes(s.memory?.swapUsed)) of \(bytes(s.memory?.swapTotal))")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                HStack(alignment: .top, spacing: 16) {
                    card("Network") {
                        TrendChart(samples: model.samples,
                                   series: [.init(name: "Down", color: .series1, value: \.down),
                                            .init(name: "Up", color: .series2, value: \.up)],
                                   format: { "\(number($0)) MB/s" })
                    }
                    card("Cores") { CoreChart(usage: s.cpu?.perCore ?? []) }
                }
                card("Disks") {
                    ForEach(s.disks ?? []) { disk in
                        meter("\(disk.mount), \(bytes(disk.total.map { $0 - (disk.used ?? 0) })) free", percent: disk.usedPercent)
                    }
                }
                card("Top processes") {
                    Grid(alignment: .leading, horizontalSpacing: 24) {
                        ForEach(s.topProcesses ?? []) { p in
                            GridRow {
                                Text(p.name)
                                Text("\(percentText(p.cpu ?? 0)) CPU").monospacedDigit().gridColumnAlignment(.trailing)
                                Text(bytes(p.memoryBytes)).monospacedDigit().gridColumnAlignment(.trailing)
                            }
                        }
                    }
                }
            }
            .padding()
        }
    }

    private func number(_ value: Double?) -> String { value.map { String(format: "%.2f", $0) } ?? "–" }

    private func percentText(_ value: Double) -> String { "\(Int(value.rounded()))%" }

    private func card(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        GroupBox(title) {
            VStack(alignment: .leading, spacing: 8, content: content)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(6)
        }
    }

    private func meter(_ label: String, percent: Double?) -> some View {
        let value = min(max(percent ?? 0, 0), 100)
        return VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(label)
                Spacer()
                Text(percent.map { "\(Int($0.rounded()))%" } ?? "–").monospacedDigit()
            }
            ProgressView(value: value, total: 100).tint(value > 90 ? .red : value > 75 ? .orange : .accentColor)
        }
    }
}
