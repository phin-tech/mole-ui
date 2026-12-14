import SwiftUI
import MoleKit

/// Clean and Optimize: preview with --dry-run, confirm, then run.
@MainActor @Observable
final class ReportModel {
    enum Phase { case idle, previewing, previewed, running, done }

    let command: String
    var phase = Phase.idle
    var report = Report()
    var error: String?
    private var task: Task<Void, Never>?

    init(command: String) { self.command = command }

    func preview() { start(dryRun: true) }
    func run() { start(dryRun: false) }
    func cancel() { task?.cancel() }

    private func start(dryRun: Bool) {
        guard phase != .previewing, phase != .running else { return }
        phase = dryRun ? .previewing : .running
        report = Report()
        error = nil
        if !dryRun { Activity.destructiveCount += 1 }
        task = Task {
            defer { if !dryRun { Activity.destructiveCount -= 1 } }
            do {
                let process = try MoleProcess([command] + (dryRun ? ["--dry-run"] : []))
                _ = try await stream(process) { report.add($0) }
                phase = dryRun ? .previewed : .done
            } catch is CancellationError {
                phase = .idle
            } catch {
                self.error = error.localizedDescription
                phase = .idle
            }
        }
    }
}

struct ReportView: View {
    @Bindable var model: ReportModel
    @State private var confirming = false

    private var isClean: Bool { model.command == "clean" }

    var body: some View {
        VStack(spacing: 0) {
            ErrorBanner(message: model.error)
            if model.phase == .idle && model.report.sections.isEmpty {
                ContentUnavailableView {
                    Label(isClean ? "Free up disk space" : "Refresh caches and services",
                          systemImage: isClean ? "sparkles" : "wrench.and.screwdriver")
                } description: {
                    Text("Preview shows what Mole would do. Nothing changes until you confirm.")
                } actions: {
                    Button("Preview", action: model.preview).buttonStyle(.borderedProminent)
                }
            } else {
                footer
                Divider()
                List {
                    if !model.report.summary.isEmpty {
                        Section("Summary") {
                            ForEach(model.report.summary, id: \.self) { Text($0).font(.headline) }
                        }
                    }
                    ForEach(model.report.notes, id: \.self) { note in
                        Label(note, systemImage: "info.circle").foregroundStyle(.orange)
                    }
                    let largest = model.report.largestActions.prefix(10)
                    if isClean && !largest.isEmpty {
                        Section("Biggest items") {
                            SizeBarChart(bars: largest.map { Bar(id: "\($0.id)", label: $0.name, value: $0.bytes) })
                        }
                    }
                    ForEach(model.report.sections) { section in
                        Section(section.title) {
                            ForEach(section.items) { row($0) }
                        }
                    }
                }
            }
        }
        .confirmationDialog(
            isClean ? "Permanently delete these files?" : "Apply these optimizations?",
            isPresented: $confirming
        ) {
            Button(isClean ? "Delete" : "Apply", role: isClean ? .destructive : nil, action: model.run)
        } message: {
            Text(isClean
                 ? "Mole deletes cache and log files without moving them to the Trash. Steps that need an administrator password are skipped here; use Run in Terminal to include them."
                 : "Mole may ask for your administrator password. If admin steps are skipped, use Run in Terminal to include them.")
        }
    }

    @ViewBuilder private var footer: some View {
        HStack {
            switch model.phase {
            case .previewing: Busy(title: "Previewing…", cancel: model.cancel)
            case .running: Busy(title: "Running…")
            case .done: Label("Finished", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            case .previewed: Text("Preview only. Nothing has changed.").foregroundStyle(.secondary)
            case .idle: EmptyView()
            }
            Spacer()
            if model.phase != .previewing && model.phase != .running {
                Button("Preview Again", action: model.preview)
                Button("Run in Terminal…") { TerminalLauncher.run([model.command]) }
                if model.phase == .previewed {
                    Button(isClean ? "Clean…" : "Optimize…") { confirming = true }
                        .buttonStyle(.borderedProminent)
                }
            }
        }
        .padding(10)
    }

    private func row(_ item: Report.Item) -> some View {
        let (icon, color): (String, Color) = switch item.kind {
        case .action: ("arrow.right.circle", .accentColor)
        case .ok: ("checkmark.circle", .green)
        case .warning: ("exclamationmark.circle", .orange)
        case .info: ("info.circle", .secondary)
        }
        return Group {
            if item.details.isEmpty {
                Label { Text(item.text) } icon: { Image(systemName: icon).foregroundStyle(color) }
            } else {
                DisclosureGroup {
                    ForEach(Array(item.details.enumerated()), id: \.offset) { _, line in
                        Text(line).font(.caption).foregroundStyle(.secondary)
                    }
                } label: {
                    Label { Text(item.text) } icon: { Image(systemName: icon).foregroundStyle(color) }
                }
            }
        }
        .textSelection(.enabled)
    }
}
