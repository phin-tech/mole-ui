import Foundation

/// The sectioned text mo prints for clean and optimize.
public struct Report: Equatable {
    public enum Kind: Equatable { case action, ok, warning, info }

    public struct Item: Equatable, Identifiable {
        public let id: Int
        public let kind: Kind
        public let text: String
        public var details: [String] = []
    }

    public struct Section: Equatable, Identifiable {
        public let id: Int
        public let title: String
        public var items: [Item] = []
    }

    public private(set) var sections: [Section] = []
    public private(set) var summary: [String] = []
    public private(set) var notes: [String] = []
    private var inSummary = false
    private var counter = 0

    public init() {}

    public init(text: String) {
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) { add(String(line)) }
    }

    public mutating func add(_ rawLine: String) {
        let line = ANSI.strip(rawLine)
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { return }
        if trimmed.hasPrefix("=====") {
            inSummary.toggle()
            return
        }
        if inSummary {
            summary.append(trimmed)
            return
        }
        counter += 1
        if trimmed.hasPrefix("➤ ") {
            sections.append(Section(id: counter, title: String(trimmed.dropFirst(2))))
            return
        }
        let kinds: [Character: Kind] = ["→": .action, "✓": .ok, "◎": .warning, "⊙": .info, "☞": .info]
        let marker = trimmed.first.flatMap { kinds[$0] }
        if sections.isEmpty {
            // Preamble: only warnings matter (missing admin or Full Disk Access).
            if marker == .warning { notes.append(String(trimmed.dropFirst(2))) }
            return
        }
        let last = sections.count - 1
        if let marker {
            var text = trimmed.dropFirst().trimmingCharacters(in: .whitespaces)
            if text.hasSuffix(" dry") { text = String(text.dropLast(4)) }
            sections[last].items.append(Item(id: counter, kind: marker, text: text))
        } else if !sections[last].items.isEmpty {
            sections[last].items[sections[last].items.count - 1].details.append(trimmed)
        }
    }
}
