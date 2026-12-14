import SwiftUI
import MoleKit

@MainActor @Observable
final class InstallerModel {
    var files: [RemovalEntry]?
    var selection: Set<Int> = []
    var busy: String?
    var error: String?
    var log: String?
    var committed = false
    var scanning = false
    var scanStarted = Date.now
    private var task: Task<Void, Never>?

    func cancel() { task?.cancel() }

    func scan() {
        work("Scanning…") {
            self.scanStarted = .now
            self.scanning = true
            defer { self.scanning = false }
            self.files = try await InstallerDriver.scan()
            self.selection = []
            self.log = nil
        }
    }

    /// Only called from the confirmation dialog.
    func remove() {
        guard let files else { return }
        let chosen = selection
        committed = false
        Activity.destructiveCount += 1
        work("Moving to Trash…") {
            defer { Activity.destructiveCount -= 1 }
            self.log = try await InstallerDriver.remove(chosen, from: files) {
                Task { @MainActor in self.committed = true }
            }
            self.files = nil
            self.selection = []
        }
    }

    private func work(_ title: String, _ body: @escaping () async throws -> Void) {
        guard busy == nil else { return }
        busy = title
        error = nil
        task = Task {
            do { try await body() }
            catch is CancellationError {}
            catch {
                self.error = error.localizedDescription
                self.files = nil
                self.selection = []
            }
            busy = nil
        }
    }
}

struct InstallerView: View {
    @Bindable var model: InstallerModel
    @State private var confirming = false

    var body: some View {
        VStack(spacing: 0) {
            ErrorBanner(message: model.error)
            HStack {
                if let busy = model.busy {
                    Busy(title: busy, cancel: model.committed ? nil : { model.cancel() })
                } else if let files = model.files {
                    Text("\(model.selection.count) of \(files.count) selected").foregroundStyle(.secondary)
                }
                Spacer()
                Group {
                    Button("Scan", action: model.scan)
                    Button("Select All") { model.selection = Set((model.files ?? []).indices) }
                        .disabled(model.files?.isEmpty != false)
                    Button("Move to Trash…") { confirming = true }
                        .buttonStyle(.borderedProminent)
                        .disabled(model.selection.isEmpty)
                }
                .disabled(model.busy != nil)
            }
            .padding(10)
            Divider()
            if model.scanning {
                ScanningView(title: "Looking for installers", started: model.scanStarted) {
                    Text("Checking Desktop, Downloads, Homebrew, iCloud and the other usual places.")
                }
            } else if let log = model.log {
                LogView(text: log)
            } else if let files = model.files, !files.isEmpty {
                List(Array(files.enumerated()), id: \.offset) { index, file in
                    Toggle(isOn: Binding(
                        get: { model.selection.contains(index) },
                        set: { if $0 { model.selection.insert(index) } else { model.selection.remove(index) } })
                    ) {
                        HStack {
                            Text(file.name).lineLimit(1).truncationMode(.middle).help(file.name)
                            Spacer()
                            Text(file.size).foregroundStyle(.secondary).monospacedDigit()
                        }
                    }
                }
            } else {
                ContentUnavailableView(
                    model.files == nil ? "Find leftover installers" : "No installers found",
                    systemImage: "shippingbox",
                    description: Text(".dmg, .pkg, .iso, .xip and .zip files in the usual places."))
                    .frame(maxHeight: .infinity)
            }
        }
        .confirmationDialog("Move \(model.selection.count) installers to the Trash?", isPresented: $confirming) {
            Button("Move to Trash", role: .destructive, action: model.remove)
        }
    }
}
