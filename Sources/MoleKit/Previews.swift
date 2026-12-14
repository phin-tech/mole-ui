import Foundation

public struct PurgeItem: Equatable, Identifiable {
    public var id: String { path }
    public let path: String
    public let size: String
    /// mo leaves cloud-synced artifacts alone in unattended runs.
    public let isCloud: Bool
}

public enum PurgePreview {
    public static func parse(_ text: String) -> [PurgeItem] {
        ANSI.strip(text).split(separator: "\n").compactMap { line in
            guard let marker = line.range(of: "[DRY RUN] "),
                  let comma = line.range(of: ", ", options: .backwards),
                  marker.upperBound <= comma.lowerBound else { return nil }
            var path = String(line[marker.upperBound..<comma.lowerBound])
            let isCloud = path.hasPrefix("[cloud] ")
            if isCloud { path.removeFirst("[cloud] ".count) }
            return PurgeItem(path: path, size: String(line[comma.upperBound...]), isCloud: isCloud)
        }
    }
}

/// A line of mo's "Files to be removed" listing: `✓ name , size`.
public struct RemovalEntry: Equatable {
    public let name: String
    public let size: String

    public static func parse(_ text: String) -> [RemovalEntry] {
        var entries: [RemovalEntry] = []
        var listing = false
        for line in ANSI.strip(text).split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed == "Files to be removed:" {
                listing = true
            } else if listing {
                guard trimmed.hasPrefix("✓ "), let comma = trimmed.range(of: " , ", options: .backwards) else {
                    if trimmed.isEmpty { continue }
                    listing = false
                    continue
                }
                let name = trimmed[trimmed.index(trimmed.startIndex, offsetBy: 2)..<comma.lowerBound]
                entries.append(RemovalEntry(name: String(name), size: String(trimmed[comma.upperBound...])))
            }
        }
        return entries
    }
}

public enum UninstallPreview {
    /// mo matches apps by name, and names repeat (two "Pages"). Refuse unless the
    /// preview matched exactly the apps the user picked, by path.
    public static func verify(_ text: String, apps: [InstalledApp], home: String = NSHomeDirectory()) throws {
        let clean = ANSI.strip(text)
        guard clean.contains("Matched \(apps.count) app(s)") else {
            throw MoleError("Mole did not match exactly the apps you selected, so nothing will be removed.")
        }
        let listed = Set(clean.split(separator: "\n").compactMap { line -> String? in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("✓ ") else { return nil }
            var path = String(trimmed.dropFirst(2))
            if let comma = path.range(of: " , ", options: .backwards) { path = String(path[..<comma.lowerBound]) }
            if path.hasPrefix("~") { path = home + path.dropFirst() }
            return path
        })
        for app in apps where !listed.contains(app.path) {
            throw MoleError("Mole matched a different app than \(app.path). This usually means two apps share the name \"\(app.uninstallName)\". Nothing was removed.")
        }
    }
}
