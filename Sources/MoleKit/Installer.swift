import Foundation

/// Drives `mo installer`, which only offers an interactive menu.
public enum InstallerDriver {
    /// Keys that toggle the given menu rows, starting from the top, then confirm.
    public static func keys(selecting indices: Set<Int>) -> [String] {
        guard let last = indices.max() else { return ["q"] }
        var keys: [String] = []
        for index in 0...last {
            if indices.contains(index) { keys.append(" ") }
            if index < last { keys.append("\u{1B}[B") }
        }
        keys.append("\n")
        return keys
    }

    /// Every installer mo can see, in menu order. Changes nothing.
    public static func scan(mo: String? = nil) async throws -> [RemovalEntry] {
        let process = try MoleProcess(["installer", "--dry-run"], mo: mo)
        let stream = try process.start()
        process.send("a\n\n")
        process.closeInput()
        return try await withTaskCancellationHandler {
            var data = Data()
            for await chunk in stream { data.append(chunk) }
            try Task.checkCancellation()
            return RemovalEntry.parse(String(decoding: data, as: UTF8.self))
        } onCancel: {
            process.terminate()
        }
    }

    /// Selects rows, then confirms only if mo's own list equals what the user saw.
    /// Removed files go to the Trash.
    public static func remove(
        _ indices: Set<Int>, from scanned: [RemovalEntry], dryRun: Bool = false, mo: String? = nil,
        promptTimeout: Duration = .seconds(300), onCommit: @Sendable () -> Void = {}
    ) async throws -> String {
        guard !indices.isEmpty, indices.allSatisfy(scanned.indices.contains) else {
            throw MoleError("Nothing selected.")
        }
        let expected = indices.sorted().map { scanned[$0] }
        let process = try MoleProcess(
            ["installer"] + (dryRun ? ["--dry-run"] : []), mo: mo,
            extraEnvironment: ["MOLE_DELETE_MODE": "trash"])
        let stream = try process.start()
        var data = Data()
        var sentSelection = false
        var answered = false
        var mismatch = false
        let gate = ConfirmationGate()
        let watchdog = gate.watchdog(process, after: promptTimeout)
        defer { watchdog.cancel() }
        await withTaskCancellationHandler {
            for await chunk in stream {
                data.append(chunk)
                let text = String(decoding: data, as: UTF8.self)
                if !sentSelection, text.contains("Q Quit") {
                    sentSelection = true
                    for key in keys(selecting: indices) { process.send(key) }
                } else if sentSelection, !answered, text.contains("ESC cancel:") {
                    guard gate.commit() else { continue }
                    answered = true
                    mismatch = RemovalEntry.parse(text) != expected
                    if !mismatch { onCommit() }
                    process.send(mismatch ? "q" : "\n")
                    process.closeInput()
                }
            }
        } onCancel: {
            gate.abandon(process)
        }
        if !answered { try Task.checkCancellation() }
        if gate.timedOut { throw MoleError("Mole stopped responding before asking to confirm, so nothing was removed.") }
        if !answered {
            // Kill rather than close stdin: end-of-input would count as a yes.
            process.terminate()
            throw MoleError("Mole never asked for confirmation. Nothing was confirmed.")
        }
        if mismatch {
            throw MoleError("The installer files changed since the scan, so nothing was removed. Scan again.")
        }
        return ANSI.strip(String(decoding: data, as: UTF8.self))
    }
}
