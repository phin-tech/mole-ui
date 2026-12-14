import SwiftUI
import Charts
import MoleKit

@MainActor @Observable
final class DockerModel {
    var contexts: [String] = []
    var context = ""
    var snapshot: DockerSnapshot?
    var kind = DockerKind.containers
    var selection: Set<String> = []
    var busy: String?
    var error: String?

    var items: [DockerItem] { snapshot?.items[kind] ?? [] }
    var selected: [DockerItem] { items.filter { selection.contains($0.id) && !$0.inUse } }

    func load() {
        work("Asking Docker…") { try await self.refresh() }
    }

    private func refresh() async throws {
        if context.isEmpty {
            let found = try await Docker.contexts()
            contexts = found.all
            context = found.current
        }
        selection = []
        snapshot = nil
        snapshot = try await Docker.snapshot(context: context)
    }

    /// Only called from a confirmation dialog.
    func remove(_ kind: DockerKind, ids: [String], context: String) {
        destroy { try await Docker.remove(kind, ids: ids, context: context) }
    }

    func pruneBuildCache() {
        let context = context
        destroy { try await Docker.pruneBuildCache(context: context) }
    }

    private func destroy(_ action: @escaping () async throws -> Void) {
        Activity.destructiveCount += 1
        work("Removing…") {
            defer { Activity.destructiveCount -= 1 }
            // Docker removes what it can and reports the rest, so always refresh.
            var failure: Error?
            do { try await action() } catch { failure = error }
            try await self.refresh()
            if let failure { throw failure }
        }
    }

    private func work(_ title: String, _ body: @escaping () async throws -> Void) {
        guard busy == nil else { return }
        busy = title
        error = nil
        Task {
            do { try await body() }
            catch { self.error = error.localizedDescription }
            busy = nil
        }
    }
}

struct DockerView: View {
    @Bindable var model: DockerModel
    @State private var confirming = false
    @State private var confirmingPrune = false

    var body: some View {
        VStack(spacing: 0) {
            ErrorBanner(message: model.error)
            HStack {
                Picker("Context", selection: Binding(get: { model.context }, set: { model.context = $0; model.load() })) {
                    ForEach(model.contexts, id: \.self) { Text($0).tag($0) }
                }
                .frame(width: 220)
                Picker("Show", selection: Binding(get: { model.kind }, set: { model.kind = $0; model.selection = [] })) {
                    ForEach(DockerKind.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                Spacer()
                Button("Clear Build Cache…") { confirmingPrune = true }.disabled(model.snapshot == nil)
                Button("Refresh") { model.load() }
            }
            .disabled(model.busy != nil)
            .padding(10)
            HStack {
                if let busy = model.busy {
                    Busy(title: busy)
                } else {
                    Text("\(model.selected.count) removable selected. Items in use can't be removed.")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button(model.kind == .volumes ? "Select Unused Anonymous" : "Select Unused") { model.selection = Set(model.items.filter(\.bulkSelectable).map(\.id)) }
                Button("Remove…") { confirming = true }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.selected.isEmpty || model.busy != nil)
            }
            .padding(10)
            Divider()
            if let usage = model.snapshot?.usage { usageChart(usage) }
            Table(model.items, selection: $model.selection) {
                TableColumn("Name") { (item: DockerItem) in
                    Text(item.name).lineLimit(1).truncationMode(.middle).help(item.name)
                        .foregroundStyle(item.inUse ? .secondary : .primary)
                }
                TableColumn("Status") { (item: DockerItem) in
                    Text(item.detail).foregroundStyle(.secondary).help(item.detail)
                }
                TableColumn("Size") { (item: DockerItem) in Text(item.size).monospacedDigit() }.width(90)
                TableColumn("In use") { (item: DockerItem) in Text(item.inUse ? "Yes" : "No") }.width(50)
            }
        }
        .task { if model.snapshot == nil { model.load() } }
        .confirmationDialog(
            "Permanently remove \(model.selected.count) \(model.kind.rawValue.lowercased()) from \(model.context)?",
            isPresented: $confirming
        ) {
            Button("Remove", role: .destructive) {
                model.remove(model.kind, ids: model.selected.map(\.id), context: model.context)
            }
        } message: {
            // Every named volume is listed; the rest may be summarised.
            let named = model.selected.filter(\.isNamed)
            let shown = named + model.selected.filter { !$0.isNamed }.prefix(max(0, 8 - named.count))
            let names = shown.map(\.name).joined(separator: "\n")
            let more = model.selected.count > shown.count ? "\n…and \(model.selected.count - shown.count) more" : ""
            Text((model.kind == .volumes ? "Volumes hold data such as databases. It cannot be recovered.\n\n" : "")
                 + names + more)
        }
        .confirmationDialog("Clear the build cache on \(model.context)?", isPresented: $confirmingPrune) {
            Button("Clear", role: .destructive) { model.pruneBuildCache() }
        } message: {
            Text("Unused build layers are deleted. The next builds will be slower.")
        }
    }

    private func usageChart(_ usage: [DockerUsage]) -> some View {
        Chart(usage) { entry in
            BarMark(x: .value("Size", max(entry.bytes - entry.reclaimable, 0)), y: .value("Type", entry.type), height: .fixed(14))
                .foregroundStyle(by: .value("State", "In use"))
            BarMark(x: .value("Size", entry.reclaimable), y: .value("Type", entry.type), height: .fixed(14))
                .foregroundStyle(by: .value("State", "Reclaimable"))
                .annotation(position: .trailing) {
                    Text("\(bytes(entry.reclaimable)) of \(bytes(entry.bytes))")
                        .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                }
        }
        .chartForegroundStyleScale(domain: ["In use", "Reclaimable"], range: [Color.series1, Color.series2])
        .chartXScale(domain: 0...((usage.map(\.bytes).max() ?? 1) * 1.3))
        .chartXAxis(.hidden)
        .frame(height: CGFloat(usage.count) * 24 + 32)
        .padding(.horizontal, 10)
        .padding(.bottom, 8)
    }
}
