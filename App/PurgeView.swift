import SwiftUI
import MoleKit

@MainActor @Observable
final class PurgeModel {
    var items: [PurgeCandidate]?
    var selection: Set<Int> = []
    var busy: String?
    var error: String?
    var log: String?
    /// Set while scanning.
    var progress: PurgeProgress?
    var scanStarted = Date.now
    /// True once Mole has been told to delete; cancelling is no longer possible.
    var committed = false
    private var task: Task<Void, Never>?

    var selectedBytes: Double {
        guard let items else { return 0 }
        return selection.reduce(0) { total, index in total + (SizeText.bytes(in: items[index].size) ?? 0) }
    }
    var selectedCloud: Int { selection.filter { items?[$0].isCloud == true }.count }

    /// What Mole itself would tick: not recently used, not cloud-synced.
    var suggested: Set<Int> {
        Set((items ?? []).indices.filter { items![$0].isRecent == false && items![$0].isCloud == false })
    }

    func scan() {
        work("Scanning…") {
            self.scanStarted = .now
            defer { self.progress = nil }
            self.log = nil
            self.items = nil
            self.items = try await PurgeDriver.scan { progress in
                Task { @MainActor in if self.busy != nil { self.progress = progress } }
            }
            self.selection = self.suggested
        }
    }

    /// Only called from the confirmation dialog.
    func purge() {
        guard let items else { return }
        let chosen = selection
        committed = false
        Activity.destructiveCount += 1
        work("Deleting…") {
            defer {
                Activity.destructiveCount -= 1
                if self.committed {  // The list is stale whether or not everything succeeded.
                    self.items = nil
                    self.selection = []
                }
            }
            self.log = try await PurgeDriver.remove(chosen, from: items) {
                Task { @MainActor in self.committed = true }
            }
            self.committed = true
        }
    }

    func cancel() { task?.cancel() }

    private func work(_ title: String, _ body: @escaping () async throws -> Void) {
        guard busy == nil else { return }
        busy = title
        error = nil
        task = Task {
            do { try await body() }
            catch is CancellationError {}
            catch { self.error = error.localizedDescription }
            busy = nil
        }
    }
}

struct PurgeView: View {
    @Bindable var model: PurgeModel
    @State private var confirming = false

    var body: some View {
        VStack(spacing: 0) {
            ErrorBanner(message: model.error)
            footer
            Divider()
            if let progress = model.progress {
                scanning(progress)
            } else if let log = model.log {
                LogView(text: log)
            } else if let items = model.items, !items.isEmpty {
                List {
                    Section("Largest selected") {
                        if model.selection.isEmpty {
                            Text("Nothing selected").foregroundStyle(.secondary)
                        } else {
                            SizeBarChart(bars: chartBars(items))
                        }
                    }
                    Section("Build artifacts") {
                        ForEach(Array(items.enumerated()), id: \.element.id) { row($0.offset, $0.element) }
                    }
                }
            } else {
                ContentUnavailableView(
                    model.items == nil ? "Remove old build artifacts" : "Nothing to purge",
                    systemImage: "hammer",
                    description: Text("node_modules, target, build and the like. You choose which folders go."))
                    .frame(maxHeight: .infinity)
            }
        }
        .confirmationDialog("Permanently delete \(model.selection.count) folders (\(bytes(model.selectedBytes)))?",
                            isPresented: $confirming) {
            Button("Delete", role: .destructive, action: model.purge)
        } message: {
            Text("This does not use the Trash."
                 + (model.selectedCloud > 0 ? " \(model.selectedCloud) are cloud-synced and may disappear from your other devices." : ""))
        }
    }

    private func scanning(_ progress: PurgeProgress) -> some View {
        ScanningView(
            title: progress.pass == 1 ? "Pass 1 of 2: finding old build folders" : "Pass 2 of 2: listing everything, including recent ones",
            started: model.scanStarted
        ) {
            VStack(spacing: 6) {
                Text("Mole goes through your project folders twice. This usually takes a couple of minutes.")
                if let suggested = progress.suggested {
                    Text("First pass found \(suggested) folders to suggest, \(bytes(progress.suggestedBytes)).")
                        .foregroundStyle(.primary)
                }
                if progress.unreadable > 0 {
                    Text("\(progress.unreadable) folders could not be read and will be kept.")
                }
            }
        }
    }

    private var footer: some View {
        HStack {
            if let busy = model.busy {
                Busy(title: busy, cancel: busy == "Deleting…" && model.committed ? nil : { model.cancel() })
            } else if let items = model.items {
                Text("\(model.selection.count) of \(items.count) selected · \(bytes(model.selectedBytes))")
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Group {
                Button("Scan") { model.scan() }
                Button("Suggested") { model.selection = model.suggested }.disabled(model.items?.isEmpty != false)
                Button("None") { model.selection = [] }.disabled(model.selection.isEmpty)
                Button("Delete…") { confirming = true }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.selection.isEmpty)
            }
            .disabled(model.busy != nil)
        }
        .padding(10)
    }

    private func row(_ index: Int, _ item: PurgeCandidate) -> some View {
        Toggle(isOn: Binding(
            get: { model.selection.contains(index) },
            set: { if $0 { model.selection.insert(index) } else { model.selection.remove(index) } })
        ) {
            HStack {
                Text(item.path).lineLimit(1).truncationMode(.middle).help(item.path)
                if item.isRecent { tag("recent") }
                if item.isCloud { tag("cloud") }
                Spacer()
                Text(item.size).monospacedDigit().foregroundStyle(.secondary)
            }
        }
        .disabled(model.busy != nil)
    }

    private func tag(_ text: String) -> some View {
        Text(text).font(.caption2).padding(.horizontal, 5).padding(.vertical, 1)
            .background(.quaternary, in: Capsule())
    }

    private func chartBars(_ items: [PurgeCandidate]) -> [Bar] {
        let bars = model.selection.compactMap { index -> Bar? in
            let item = items[index]
            // "project/build" reads better on an axis than the whole path.
            let name = item.path.split(separator: "/").suffix(2).joined(separator: "/")
            return SizeText.bytes(in: item.size).map { Bar(id: item.path, label: name, value: $0) }
        }
        return Array(bars.sorted { $0.value > $1.value }.prefix(8))
    }
}
