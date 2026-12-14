import SwiftUI
import MoleKit

@MainActor @Observable
final class DiskModel {
    var scan: DiskScan?
    /// Paths drilled into; empty means the machine-wide overview.
    var trail: [String] = []
    var scanning = false
    var error: String?
    private var cache: [String: DiskScan] = [:]
    private var task: Task<Void, Never>?

    func open(_ trail: [String], refresh: Bool = false) {
        task?.cancel()
        self.trail = trail
        let key = trail.last ?? ""
        error = nil
        if !refresh, let cached = cache[key] {
            scan = cached
            scanning = false
            return
        }
        scan = nil
        scanning = true
        task = Task {
            do {
                let arguments = ["analyze", "--json"] + (trail.last.map { [$0] } ?? [])
                let data = try await MoleProcess(arguments, mergeErrors: false).collect()
                let result = try decodeMole(DiskScan.self, from: data)
                try Task.checkCancellation()
                cache[key] = result
                scan = result
                scanning = false
            } catch is CancellationError {
                // A newer scan owns the state now.
            } catch {
                if !Task.isCancelled {
                    self.error = error.localizedDescription
                    scanning = false
                }
            }
        }
    }
}

struct DiskView: View {
    var model: DiskModel

    var body: some View {
        VStack(spacing: 0) {
            ErrorBanner(message: model.error)
            HStack {
                Button { model.open(Array(model.trail.dropLast())) } label: { Image(systemName: "chevron.left") }
                    .disabled(model.trail.isEmpty)
                Text(model.trail.last ?? "Overview").lineLimit(1).truncationMode(.head)
                Spacer()
                Button("Choose Folder…", action: chooseFolder)
                Button("Rescan") { model.open(model.trail, refresh: true) }
            }
            .padding(10)
            Divider()
            if model.scanning {
                ProgressView("Measuring… large folders take a while.").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let scan = model.scan {
                let entries = (scan.entries ?? []).sorted { $0.size > $1.size }
                List {
                    if scan.scanStatus == "partial" {
                        Label("Some folders could not be fully read, so sizes are a lower bound.", systemImage: "info.circle")
                            .foregroundStyle(.orange)
                    }
                    if !entries.isEmpty {
                        Section("Largest here") {
                            SizeBarChart(
                                bars: entries.prefix(12).map {
                                    Bar(id: $0.path, label: $0.name, value: Double($0.size), highlighted: $0.cleanable == true)
                                },
                                groups: ("Other", "Cleanable")
                            ) { bar in
                                if entries.first(where: { $0.path == bar.id })?.isDir == true {
                                    model.open(model.trail + [bar.id])
                                }
                            }
                        }
                    }
                    Section("Everything") { ForEach(entries) { row($0) } }
                    if let files = scan.largeFiles, !files.isEmpty {
                        Section("Large files") { ForEach(files) { row($0) } }
                    }
                }
            } else {
                Spacer()
            }
        }
        .task { if model.scan == nil && !model.scanning { model.open(model.trail) } }
    }

    private func row(_ entry: DiskEntry) -> some View {
        HStack {
            Image(systemName: entry.isDir == true ? "folder.fill" : "doc")
                .foregroundStyle(entry.cleanable == true ? Color.series2 : .series1)
            Text(entry.name)
            Spacer()
            Text(bytes(Double(entry.size))).monospacedDigit().frame(width: 90, alignment: .trailing)
            Button { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: entry.path)]) } label: {
                Image(systemName: "magnifyingglass")
            }
            .buttonStyle(.borderless)
            .help("Reveal in Finder")
            Button { model.open(model.trail + [entry.path]) } label: { Image(systemName: "chevron.right") }
                .buttonStyle(.borderless)
                .opacity(entry.isDir == true ? 1 : 0)
                .disabled(entry.isDir != true)
        }
        .help(entry.path)
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        if panel.runModal() == .OK, let url = panel.url { model.open([url.path]) }
    }
}
