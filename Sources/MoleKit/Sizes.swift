import Foundation

/// Mole prints sizes as text such as "9.09GB", in decimal units.
public enum SizeText {
    /// The last size mentioned in the text, or nil.
    public static func bytes(in text: String) -> Double? {
        let pattern = #"(?<![\w.])([0-9]+(?:\.[0-9]+)?)\s?(B|KB|kB|MB|GB|TB)(?![A-Za-z])"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).last,
              let number = Range(match.range(at: 1), in: text),
              let unit = Range(match.range(at: 2), in: text),
              let value = Double(text[number]) else { return nil }
        let power = ["B": 0, "KB": 1, "MB": 2, "GB": 3, "TB": 4][String(text[unit]).uppercased()] ?? 0
        return value * pow(1000, Double(power))
    }
}

public struct SizedName: Identifiable, Equatable {
    public let id: Int
    public let name: String
    public let bytes: Double
}

extension Report {
    /// What Mole says it would remove, biggest first.
    public var largestActions: [SizedName] {
        sections.flatMap(\.items)
            .filter { $0.kind == .action }
            .compactMap { item -> SizedName? in
                guard let split = item.text.range(of: " · ", options: .backwards),
                      let bytes = SizeText.bytes(in: String(item.text[split.upperBound...])), bytes > 0 else { return nil }
                return SizedName(id: item.id, name: String(item.text[..<split.lowerBound]), bytes: bytes)
            }
            .sorted { $0.bytes > $1.bytes }
    }
}
