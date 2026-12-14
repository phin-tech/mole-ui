import Foundation

/// Locates the `mo` binary. Finder-launched apps have no Homebrew on PATH.
public enum MoleBinary {
    public static func locate(environment: [String: String] = ProcessInfo.processInfo.environment) -> String? {
        if let override = environment["MOLE_UI_MO"] { return override }
        return ["/opt/homebrew/bin/mo", "/usr/local/bin/mo", NSHomeDirectory() + "/.local/bin/mo"]
            .first { FileManager.default.isExecutableFile(atPath: $0) }
    }
}

public struct MoleError: LocalizedError {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

/// One `mo` invocation with a piped stdin and no terminal.
///
/// Careful: mo treats end-of-input at its confirmation prompts as "yes", so never
/// start a destructive command before the user has confirmed it.
public final class MoleProcess: @unchecked Sendable {
    private let process = Process()
    private let input = Pipe()
    private let output = Pipe()
    private let errors: Pipe?
    /// Both ends of a pseudo-terminal, for menus that refuse to run on a pipe.
    private let terminal: (controller: FileHandle, device: FileHandle)?

    public init(_ arguments: [String], mo: String? = nil, extraEnvironment: [String: String] = [:], mergeErrors: Bool = true, usesTerminal: Bool = false) throws {
        guard let path = mo ?? MoleBinary.locate() else {
            throw MoleError("Mole was not found. Install it with: brew install mole")
        }
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = "/opt/homebrew/bin:/opt/homebrew/sbin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        environment["TERM"] = "dumb"
        environment.merge(extraEnvironment) { _, new in new }
        process.environment = environment
        if usesTerminal {
            var controller: Int32 = 0, device: Int32 = 0
            var settings = termios()
            cfmakeraw(&settings)  // No echo, so nothing piles up unread.
            guard openpty(&controller, &device, nil, &settings, nil) == 0 else {
                throw MoleError("Could not open a terminal for Mole.")
            }
            terminal = (FileHandle(fileDescriptor: controller, closeOnDealloc: true),
                        FileHandle(fileDescriptor: device, closeOnDealloc: true))
            process.standardInput = terminal?.device
        } else {
            terminal = nil
            process.standardInput = input
        }
        process.standardOutput = output
        errors = mergeErrors ? nil : Pipe()
        process.standardError = errors ?? output
    }

    /// Writes keystrokes to the process. A dead process is ignored.
    public func send(_ text: String) {
        try? (terminal?.controller ?? input.fileHandleForWriting).write(contentsOf: Data(text.utf8))
    }

    public func closeInput() { try? (terminal?.controller ?? input.fileHandleForWriting).close() }

    public func terminate() {
        guard process.isRunning else { return }
        process.terminate()
        let process = process
        DispatchQueue.global().asyncAfter(deadline: .now() + 3) {
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        }
    }

    /// Starts the process and returns its output in chunks as it arrives.
    public func start() throws -> AsyncStream<Data> {
        signal(SIGPIPE, SIG_IGN)
        let handle = output.fileHandleForReading
        let (stream, continuation) = AsyncStream<Data>.makeStream()
        handle.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
                continuation.finish()
            } else {
                continuation.yield(data)
            }
        }
        // A lingering grandchild can hold the pipe open after mo exits.
        process.terminationHandler = { _ in
            DispatchQueue.global().asyncAfter(deadline: .now() + 2) {
                handle.readabilityHandler = nil
                continuation.finish()
            }
        }
        try process.run()
        return stream
    }

    public var exitStatus: Int32 {
        process.waitUntilExit()
        return process.terminationStatus
    }

    /// Runs to completion, returning stdout. Cancelling the task kills mo.
    public func collect() async throws -> Data {
        let stream = try start()
        let errorHandle = errors?.fileHandleForReading
        let errorText = Task.detached { errorHandle.map { $0.readDataToEndOfFile() } ?? Data() }
        closeInput()
        return try await withTaskCancellationHandler {
            var data = Data()
            for await chunk in stream { data.append(chunk) }
            try Task.checkCancellation()
            if exitStatus != 0 {
                let detail = String(decoding: await errorText.value, as: UTF8.self)
                throw MoleError("\(process.executableURL?.lastPathComponent ?? "mo") exited with status \(exitStatus). \(ANSI.strip(detail))")
            }
            return data
        } onCancel: {
            terminate()
        }
    }
}

/// Decides, once, whether a removal is confirmed or abandoned. Cancelling and
/// timing out only work before the confirming key goes out.
final class ConfirmationGate: @unchecked Sendable {
    private enum State { case waiting, committed, abandoned, timedOut }
    private let lock = NSLock()
    private var state = State.waiting

    private func move(to next: State) -> Bool {
        lock.withLock {
            guard state == .waiting else { return false }
            state = next
            return true
        }
    }

    func commit() -> Bool { move(to: .committed) }
    func abandon(_ process: MoleProcess) { if move(to: .abandoned) { process.terminate() } }
    var timedOut: Bool { lock.withLock { state == .timedOut } }

    /// Kills mo if it has not asked for confirmation in time.
    func watchdog(_ process: MoleProcess, after limit: Duration) -> Task<Void, Never> {
        Task {
            guard (try? await Task.sleep(for: limit)) != nil else { return }
            if move(to: .timedOut) { process.terminate() }
        }
    }
}

/// Splits a byte stream into lines, keeping any unterminated tail.
public struct LineBuffer {
    private var pending = Data()
    public init() {}

    public mutating func append(_ data: Data) -> [String] {
        pending.append(data)
        var lines: [String] = []
        while let newline = pending.firstIndex(of: 0x0A) {
            lines.append(String(decoding: pending[pending.startIndex..<newline], as: UTF8.self))
            pending = Data(pending[pending.index(after: newline)...])
        }
        return lines
    }

    public var tail: String { String(decoding: pending, as: UTF8.self) }
}

public enum ANSI {
    public static func strip(_ text: String) -> String {
        text.replacingOccurrences(of: "\u{1B}\\[[0-9;?]*[A-Za-z]", with: "", options: .regularExpression)
            .replacingOccurrences(of: "\r", with: "")
    }
}
