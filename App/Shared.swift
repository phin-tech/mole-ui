import SwiftUI
import MoleKit

/// Runs one mo command, reporting output line by line. Returns the full text.
@MainActor
func stream(_ process: MoleProcess, input: String? = nil, onLine: (String) -> Void = { _ in }) async throws -> String {
    let chunks = try process.start()
    if let input { process.send(input) }
    process.closeInput()
    var buffer = LineBuffer()
    var all: [String] = []
    await withTaskCancellationHandler {
        for await chunk in chunks {
            for line in buffer.append(chunk) {
                let clean = ANSI.strip(line)
                all.append(clean)
                onLine(clean)
            }
        }
    } onCancel: {
        process.terminate()
    }
    try Task.checkCancellation()
    if !buffer.tail.isEmpty {
        all.append(ANSI.strip(buffer.tail))
        onLine(ANSI.strip(buffer.tail))
    }
    let status = process.exitStatus
    if status != 0 {
        throw MoleError("mo exited with status \(status).\n" + all.suffix(8).joined(separator: "\n"))
    }
    return all.joined(separator: "\n")
}

/// For commands that need a real terminal: sudo passwords and mo's own menus.
enum TerminalLauncher {
    @MainActor static func run(_ arguments: [String]) {
        guard let mo = MoleBinary.locate() else { return }
        func quote(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
        let script = FileManager.default.temporaryDirectory.appendingPathComponent("mole-ui-\(UUID().uuidString).command")
        let command = ([mo] + arguments).map(quote).joined(separator: " ")
        do {
            try "#!/bin/sh\nrm -f \"$0\"\nexec \(command)\n".write(to: script, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
            NSWorkspace.shared.open(script)
        } catch {
            NSAlert(error: error).runModal()
        }
    }
}

func bytes(_ count: Double?) -> String {
    guard let count else { return "–" }
    return ByteCountFormatter.string(fromByteCount: Int64(count), countStyle: .file)
}

struct ErrorBanner: View {
    let message: String?
    var body: some View {
        if let message {
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .background(.red.opacity(0.08))
        }
    }
}

struct LogView: View {
    let text: String
    var body: some View {
        ScrollView {
            Text(text)
                .font(.system(.caption, design: .monospaced))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
        }
        .defaultScrollAnchor(.bottom)
    }
}

struct Busy: View {
    let title: String
    var cancel: (() -> Void)?
    var body: some View {
        HStack {
            ProgressView().controlSize(.small)
            Text(title)
            if let cancel { Button("Cancel", action: cancel) }
        }
        .padding(8)
    }
}

/// Fills the main area during a long scan, so it is obvious something is happening.
struct ScanningView<Detail: View>: View {
    let title: String
    let started: Date
    @ViewBuilder var detail: Detail

    var body: some View {
        VStack(spacing: 14) {
            ProgressView().controlSize(.large)
            Text(title).font(.title3.weight(.semibold))
            Text(started, style: .timer).font(.title2).monospacedDigit().foregroundStyle(.secondary)
            detail
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
