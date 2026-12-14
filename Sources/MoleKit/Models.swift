import Foundation

public func decodeMole<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
    let decoder = JSONDecoder()
    decoder.keyDecodingStrategy = .convertFromSnakeCase
    return try decoder.decode(type, from: data)
}

public struct InstalledApp: Decodable, Identifiable, Hashable {
    public var id: String { path }
    public let name: String
    public let bundleId: String
    public let source: String
    public let uninstallName: String
    public let path: String
    public let size: String

    public init(name: String, bundleId: String, source: String, uninstallName: String, path: String, size: String) {
        self.name = name
        self.bundleId = bundleId
        self.source = source
        self.uninstallName = uninstallName
        self.path = path
        self.size = size
    }
}

public struct DiskEntry: Decodable, Identifiable, Hashable {
    public var id: String { path }
    public let name: String
    public let path: String
    public let size: Int64
    public let isDir: Bool?
    public let cleanable: Bool?
    public let insight: Bool?
}

public struct DiskScan: Decodable {
    public let scanStatus: String?
    public let path: String
    public let overview: Bool?
    public let entries: [DiskEntry]?
    public let largeFiles: [DiskEntry]?
    public let totalSize: Int64?
}

public struct SystemStatus: Decodable {
    public struct Hardware: Decodable {
        public let model, cpuModel, totalRam, diskSize, osVersion: String?
    }
    public struct CPU: Decodable {
        public let usage, load1, load5, load15: Double?
        public let perCore: [Double]?
    }
    public struct Memory: Decodable {
        public let used, total, swapUsed, swapTotal: Double?
        public let usedPercent: Double?
    }
    public struct Disk: Decodable, Identifiable {
        public var id: String { mount }
        public let mount: String
        public let used, total, usedPercent: Double?
    }
    public struct Network: Decodable, Identifiable {
        public var id: String { name }
        public let name: String
        public let rxRateMbs, txRateMbs: Double?
        public let ip: String?
    }
    public struct Proc: Decodable, Identifiable {
        public var id: Int { pid }
        public let pid: Int
        public let name: String
        public let cpu: Double?
        public let memoryBytes: Double?
    }

    public let host, uptime, healthScoreMsg: String?
    public let healthScore: Int?
    public let hardware: Hardware?
    public let cpu: CPU?
    public let memory: Memory?
    public let disks: [Disk]?
    public let network: [Network]?
    public let topProcesses: [Proc]?
}

public struct History: Decodable {
    public struct Actions: Decodable {
        public let removed, trashed, skipped, failed: Int?
    }
    public struct Session: Decodable {
        public let command: String
        public let startedAt, endedAt, size: String?
        public let items: Int?
        public let actions: Actions?

        /// Space really freed: dry runs report a size but remove nothing.
        public var freedBytes: Double {
            command.hasSuffix("dry-run") ? 0 : size.flatMap(SizeText.bytes(in:)) ?? 0
        }
    }
    public let sessions: [Session]
}
