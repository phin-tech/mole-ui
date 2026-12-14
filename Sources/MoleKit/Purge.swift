import Foundation

public struct PurgeCandidate: Equatable, Identifiable {
    public var id: String { path }
    public let path: String
    public let size: String
    public let isCloud: Bool
    /// Used recently: Mole leaves these unticked.
    public let isRecent: Bool
}

/// How far a scan has got. Mole reports little until each pass ends.
public struct PurgeProgress: Equatable, Sendable {
    /// 1 finds what Mole would tick by default; 2 lists everything.
    public var pass = 1
    /// Folders Mole has said it could not read.
    public var unreadable = 0
    /// Known once the first pass ends.
    public var suggested: Int?
    public var suggestedBytes: Double = 0

    public init() {}

    static func unreadableCount(in text: String) -> Int {
        text.components(separatedBy: "Could not inspect ").count - 1
    }
}

/// Drives `mo purge`'s menu, the only way Mole lets you choose folders.
public enum PurgeDriver {
    private static let down = "\u{1B}[B"

    /// Unticks everything, ticks the given rows, confirms.
    public static func keys(selecting indices: Set<Int>) -> [String] {
        guard let last = indices.max() else { return ["q"] }
        var keys = ["a", "i"]
        for index in 0...last {
            if indices.contains(index) { keys.append(" ") }
            if index < last { keys.append(down) }
        }
        keys.append("\r")
        return keys
    }

    /// The paths Mole lists just before asking to delete them.
    public static func selectedPaths(_ text: String) -> [String] {
        var paths: [String] = []
        var listing = false
        for line in ANSI.strip(text).split(separator: "\n", omittingEmptySubsequences: false) {
            if line.trimmingCharacters(in: .whitespaces) == "Selected paths:" {
                listing = true
            } else if listing {
                guard line.hasPrefix("  ") else { break }
                paths.append(String(line.dropFirst(2)))
            }
        }
        return paths.map { $0.hasPrefix("[cloud] ") ? String($0.dropFirst(8)) : $0 }
    }

    /// Every artifact in menu order, including recently used ones. Changes nothing.
    public static func scan(
        mo: String? = nil, onProgress: @escaping @Sendable (PurgeProgress) -> Void = { _ in }
    ) async throws -> [PurgeCandidate] {
        var progress = PurgeProgress()
        onProgress(progress)
        let report: (String) -> Void = { text in
            let count = PurgeProgress.unreadableCount(in: text)
            guard count > progress.unreadable else { return }
            progress.unreadable = count
            onProgress(progress)
        }
        // Unattended, Mole lists only what it ticks by default. With the menu and
        // "select all" it lists everything. The difference is the recent ones.
        // One after the other: concurrent purges share Mole's scratch files.
        let unattended = try await output(
            of: MoleProcess(["purge", "--dry-run"], mo: mo), answering: false, onText: report)
        let found = PurgePreview.parse(unattended)
        progress.pass = 2
        progress.suggested = found.count
        progress.suggestedBytes = found.reduce(0) { $0 + (SizeText.bytes(in: $1.size) ?? 0) }
        onProgress(progress)
        let full = try await output(
            of: MoleProcess(["purge", "--dry-run"], mo: mo, usesTerminal: true), answering: true, onText: report)
        let ticked = Set(found.map(\.path))
        let all = PurgePreview.parse(full)
        guard !all.isEmpty || unattended.contains("No artifacts") else {
            throw MoleError("Could not read Mole's purge list.\n" + String(ANSI.strip(full).suffix(600)))
        }
        return all.map {
            PurgeCandidate(path: $0.path, size: $0.size, isCloud: $0.isCloud, isRecent: !ticked.contains($0.path))
        }
    }

    /// Mole exits non-zero when it skipped something, so the status is not checked.
    private static func output(
        of process: MoleProcess, answering: Bool, onText: (String) -> Void
    ) async throws -> String {
        let stream = try process.start()
        if !answering { process.closeInput() }
        return try await withTaskCancellationHandler {
            var data = Data()
            var stage = 0
            for await chunk in stream {
                data.append(chunk)
                if stage == 0 { onText(String(decoding: data, as: UTF8.self)) }
                guard answering, stage < 2 else { continue }
                let text = String(decoding: data, as: UTF8.self)
                if stage == 0, text.contains("Q Quit") {
                    stage = 1
                    process.send("a")
                    process.send("\r")
                } else if stage == 1, text.contains("ESC cancel:") {
                    stage = 2
                    try await Task.sleep(for: .milliseconds(500))  // Mole discards early keys.
                    process.send("\r")
                }
            }
            try Task.checkCancellation()
            return String(decoding: data, as: UTF8.self)
        } onCancel: {
            process.terminate()
        }
    }

    /// Ticks rows, then confirms only if Mole's list of paths is exactly those.
    /// Deletion is permanent.
    public static func remove(
        _ indices: Set<Int>, from scanned: [PurgeCandidate], dryRun: Bool = false, mo: String? = nil,
        promptTimeout: Duration = .seconds(300), onCommit: @Sendable () -> Void = {}
    ) async throws -> String {
        guard !indices.isEmpty, indices.allSatisfy(scanned.indices.contains) else {
            throw MoleError("Nothing selected.")
        }
        let expected = indices.map { scanned[$0].path }.sorted()
        let process = try MoleProcess(["purge"] + (dryRun ? ["--dry-run"] : []), mo: mo, usesTerminal: true)
        let stream = try process.start()
        var data = Data()
        var sentSelection = false
        var answered = false
        var mismatch = false
        let gate = ConfirmationGate()
        let watchdog = gate.watchdog(process, after: promptTimeout)
        defer { watchdog.cancel() }
        try await withTaskCancellationHandler {
            for await chunk in stream {
                data.append(chunk)
                if answered { continue }
                let text = String(decoding: data, as: UTF8.self)
                if !sentSelection, text.contains("Q Quit") {
                    sentSelection = true
                    for key in keys(selecting: indices) { process.send(key) }
                } else if sentSelection, text.contains("ESC cancel:") {
                    mismatch = selectedPaths(text).sorted() != expected
                    try await Task.sleep(for: .milliseconds(500))  // Mole discards early keys.
                    guard gate.commit() else { continue }
                    answered = true
                    if !mismatch { onCommit() }
                    process.send(mismatch ? "q" : "\r")
                }
            }
        } onCancel: {
            gate.abandon(process)
        }
        if !answered { try Task.checkCancellation() }
        if gate.timedOut { throw MoleError("Mole stopped responding before asking to confirm, so nothing was removed.") }
        if !answered {
            process.terminate()
            throw MoleError("Mole never asked for confirmation, so nothing was confirmed.\n"
                            + String(ANSI.strip(String(decoding: data, as: UTF8.self)).suffix(600)))
        }
        if mismatch {
            throw MoleError("The project folders changed since the scan, so nothing was removed. Scan again.")
        }
        return ANSI.strip(String(decoding: data, as: UTF8.self))
    }
}
