import SwiftUI
import MoleKit

@MainActor @Observable
final class UninstallModel {
    var apps: [InstalledApp] = []
    var selection: Set<InstalledApp.ID> = []
    var search = ""
    var busy: String?
    var busySince = Date.now
    var error: String?
    /// Set once a preview has been verified against these exact apps.
    var pending: (apps: [InstalledApp], preview: String)?
    var log: String?
    private var task: Task<Void, Never>?

    var visible: [InstalledApp] {
        search.isEmpty ? apps : apps.filter { $0.name.localizedCaseInsensitiveContains(search) }
    }
    var selected: [InstalledApp] { apps.filter { selection.contains($0.id) } }

    func load() {
        work("Scanning applications…") {
            let data = try await MoleProcess(["uninstall", "--list"], mergeErrors: false).collect()
            self.apps = try decodeMole([InstalledApp].self, from: data)
                .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            self.selection.formIntersection(self.apps.map(\.id))
        }
    }

    func preview() {
        let chosen = selected
        guard !chosen.isEmpty else { return }
        work("Checking what would be removed…") {
            if let odd = chosen.first(where: { $0.uninstallName.hasPrefix("-") }) {
                throw MoleError("\(odd.name) has a name Mole would read as an option.")
            }
            let process = try MoleProcess(["uninstall", "--dry-run"] + chosen.map(\.uninstallName))
            let output = try await stream(process, input: "y\n\n")
            try UninstallPreview.verify(output, apps: chosen)
            self.pending = (chosen, output)
        }
    }

    /// Only called from the confirmation sheet.
    func uninstall(_ chosen: [InstalledApp]) {
        pending = nil
        Activity.destructiveCount += 1
        work("Uninstalling…") {
            defer { Activity.destructiveCount -= 1 }
            let process = try MoleProcess(["uninstall"] + chosen.map(\.uninstallName))
            // A partial failure still removed things: keep the log and rescan.
            var seen: [String] = []
            do { _ = try await stream(process, input: "y\n\n") { seen.append($0) } }
            catch { self.error = error.localizedDescription }
            self.log = seen.joined(separator: "\n")
            self.selection = []
            let data = try await MoleProcess(["uninstall", "--list"], mergeErrors: false).collect()
            self.apps = try decodeMole([InstalledApp].self, from: data)
        }
    }

    func cancel() { task?.cancel() }

    private func work(_ title: String, _ body: @escaping () async throws -> Void) {
        guard busy == nil else { return }
        busy = title
        busySince = .now
        error = nil
        task = Task {
            do { try await body() }
            catch is CancellationError {}
            catch { self.error = error.localizedDescription }
            busy = nil
        }
    }
}

struct UninstallView: View {
    @Bindable var model: UninstallModel

    var body: some View {
        VStack(spacing: 0) {
            ErrorBanner(message: model.error)
            HStack {
                if let busy = model.busy {
                    Busy(title: busy, cancel: busy == "Uninstalling…" ? nil : { model.cancel() })
                } else {
                    Text("\(model.apps.count) apps, \(model.selection.count) selected").foregroundStyle(.secondary)
                }
                Spacer()
                Button("Rescan", action: model.load).disabled(model.busy != nil)
                Button("Uninstall…", action: model.preview)
                    .buttonStyle(.borderedProminent)
                    .disabled(model.selection.isEmpty || model.busy != nil)
            }
            .padding(10)
            Divider()
            // The first scan has nothing to show yet, so say so in the middle.
            if let busy = model.busy, model.apps.isEmpty {
                ScanningView(title: busy, started: model.busySince) {
                    Text("Mole measures every app. The first time can take a minute.")
                }
            } else {
            Table(model.visible, selection: $model.selection) {
                TableColumn("Application") { (app: InstalledApp) in
                    HStack {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: app.path)).resizable().frame(width: 20, height: 20)
                        Text(app.name)
                    }
                }
                TableColumn("Size") { (row: InstalledApp) in Text(row.size) }.width(130)
                TableColumn("Source") { (row: InstalledApp) in Text(row.source) }.width(90)
                TableColumn("Location") { (row: InstalledApp) in Text(row.path).foregroundStyle(.secondary).help(row.path) }
            }
            }
        }
        .searchable(text: $model.search)
        .task { if model.apps.isEmpty { model.load() } }
        .sheet(isPresented: Binding(get: { model.pending != nil }, set: { if !$0 { model.pending = nil } })) {
            if let pending = model.pending {
                VStack(alignment: .leading) {
                    Text("Uninstall \(pending.apps.map(\.name).joined(separator: ", "))?").font(.headline)
                    Text("Files go to the Trash. Running apps are quit first. Apps that need an administrator password should be removed in Terminal.")
                        .foregroundStyle(.secondary)
                    LogView(text: pending.preview).frame(height: 300).background(.quaternary.opacity(0.4))
                    HStack {
                        Button("Run in Terminal…") {
                            TerminalLauncher.run(["uninstall"] + pending.apps.map(\.uninstallName))
                            model.pending = nil
                        }
                        Spacer()
                        Button("Cancel", role: .cancel) { model.pending = nil }.keyboardShortcut(.cancelAction)
                        Button("Uninstall", role: .destructive) { model.uninstall(pending.apps) }
                    }
                }
                .padding()
                .frame(width: 600)
            }
        }
        .sheet(isPresented: Binding(get: { model.log != nil }, set: { if !$0 { model.log = nil } })) {
            VStack {
                LogView(text: model.log ?? "")
                Button("Done") { model.log = nil }.keyboardShortcut(.defaultAction)
            }
            .padding()
            .frame(width: 600, height: 420)
        }
    }
}
