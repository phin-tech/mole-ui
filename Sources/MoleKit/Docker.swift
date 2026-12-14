import Foundation

public enum DockerKind: String, CaseIterable, Identifiable {
    case containers = "Containers", images = "Images", volumes = "Volumes"
    public var id: String { rawValue }
}

public struct DockerItem: Identifiable, Equatable {
    /// What to hand to docker to remove it.
    public let id: String
    public let name: String
    public let detail: String
    public let size: String
    public let bytes: Double
    /// Running, or referenced by a container. Never offered for removal.
    public let inUse: Bool
    /// A volume someone named, such as a database's. Never bulk-selected.
    public var isNamed = false

    public var bulkSelectable: Bool { !inUse && !isNamed }
}

public struct DockerUsage: Identifiable, Equatable {
    public var id: String { type }
    public let type: String
    public let bytes: Double
    public let reclaimable: Double
}

public struct DockerSnapshot {
    public var usage: [DockerUsage] = []
    public var items: [DockerKind: [DockerItem]] = [:]
}

public enum Docker {
    public static func locate() -> String? {
        ["/opt/homebrew/bin/docker", "/usr/local/bin/docker", NSHomeDirectory() + "/.orbstack/bin/docker"]
            .first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    private static func run(_ arguments: [String]) async throws -> Data {
        guard let docker = locate() else { throw MoleError("The docker command was not found.") }
        return try await MoleProcess(arguments, mo: docker, mergeErrors: false).collect()
    }

    private struct Context: Decodable {
        let Name: String
        let Current: Bool
    }

    public static func contexts() async throws -> (all: [String], current: String) {
        let lines = try await run(["context", "ls", "--format", "{{json .}}"]).split(separator: 0x0A)
        let contexts = try lines.map { try JSONDecoder().decode(Context.self, from: $0) }
        return (contexts.map(\.Name), contexts.first(where: \.Current)?.Name ?? "default")
    }

    public static func snapshot(context: String) async throws -> DockerSnapshot {
        let summary = try await run(["--context", context, "system", "df", "--format", "{{json .}}"])
        let detail = try await run(["--context", context, "system", "df", "-v", "--format", "{{json .}}"])
        var snapshot = try parse(detail: detail)
        snapshot.usage = try parse(summary: summary)
        return snapshot
    }

    static func parse(summary: Data) throws -> [DockerUsage] {
        struct Row: Decodable { let `Type`, Size, Reclaimable: String }
        return try summary.split(separator: 0x0A).map { line in
            let row = try JSONDecoder().decode(Row.self, from: line)
            return DockerUsage(type: row.Type, bytes: SizeText.bytes(in: row.Size) ?? 0,
                               reclaimable: SizeText.bytes(in: row.Reclaimable) ?? 0)
        }
    }

    static func parse(detail: Data) throws -> DockerSnapshot {
        struct Detail: Decodable {
            struct Image: Decodable { let ID, Repository, Tag, Size, Containers: String; let CreatedSince: String? }
            struct Container: Decodable { let ID, Names, Image, State, Status, Size: String }
            struct Volume: Decodable { let Name, Links, Size: String; let Labels: String? }
            let Images: [Image]?
            let Containers: [Container]?
            let Volumes: [Volume]?
        }
        let detail = try JSONDecoder().decode(Detail.self, from: detail)
        func item(_ id: String, _ name: String, _ info: String, _ size: String, _ inUse: Bool) -> DockerItem {
            DockerItem(id: id, name: name, detail: info, size: size, bytes: SizeText.bytes(in: size) ?? 0, inUse: inUse)
        }
        let images = detail.Images ?? []
        var imageNames: [String: String] = [:]
        for image in images { imageNames[image.ID] = "\(image.Repository):\(image.Tag)" }

        var snapshot = DockerSnapshot()
        snapshot.items[.images] = images.map { image in
            // Removing by tag keeps an image's other tags; untagged ones go by ID.
            let tagged = image.Repository != "<none>" && image.Tag != "<none>"
            let name = "\(image.Repository):\(image.Tag)"
            return item(tagged ? name : image.ID, name, image.CreatedSince ?? "", image.Size, image.Containers != "0")
        }
        snapshot.items[.containers] = (detail.Containers ?? []).map { container in
            item(container.ID, container.Names,
                 "\(container.Status) · \(imageNames[container.Image] ?? String(container.Image.prefix(19)))",
                 container.Size, !["exited", "created", "dead"].contains(container.State))
        }
        snapshot.items[.volumes] = (detail.Volumes ?? []).map { volume in
            var entry = item(volume.Name, volume.Name,
                             volume.Links == "0" ? "Unused" : "Used by \(volume.Links) container(s)",
                             volume.Size, volume.Links != "0")
            entry.isNamed = volume.Labels?.contains("com.docker.volume.anonymous") != true
            return entry
        }
        for (kind, items) in snapshot.items { snapshot.items[kind] = items.sorted { $0.bytes > $1.bytes } }
        return snapshot
    }

    /// Never passes --force: docker itself refuses anything running or in use.
    public static func removalArguments(_ kind: DockerKind, ids: [String], context: String) -> [String] {
        let verb: [String] = switch kind {
        case .containers: ["rm"]
        case .images: ["rmi"]
        case .volumes: ["volume", "rm"]
        }
        return ["--context", context] + verb + ["--"] + ids
    }

    public static func remove(_ kind: DockerKind, ids: [String], context: String) async throws {
        guard !ids.isEmpty else { return }
        _ = try await run(removalArguments(kind, ids: ids, context: context))
    }

    public static func pruneBuildCache(context: String) async throws {
        _ = try await run(["--context", context, "builder", "prune", "--force"])
    }
}
