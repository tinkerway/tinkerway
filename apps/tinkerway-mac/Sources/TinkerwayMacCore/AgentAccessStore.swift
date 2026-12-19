import Foundation
import TinkerwayVault

/// One agent read, kept in the local access log. Holds IDs and client names
/// only, never titles or captured text, so the log file needs no encryption.
public struct AgentAccessEntry: Codable, Identifiable, Equatable, Sendable {
    public enum Outcome: String, Codable, Sendable {
        case allowed
        case denied
    }

    public let id: UUID
    public let date: Date
    /// `clientInfo.name` and version the agent sent in `initialize`. Self-reported.
    public let client: String
    /// MCP tool the agent called, such as `read_branch`.
    public let tool: String
    /// Node the agent asked for, when the tool takes one.
    public let nodeID: String?
    /// Root of the branch that was shared at the time, if any.
    public let branchID: String?
    public let outcome: Outcome

    public init(id: UUID = UUID(), date: Date, client: String, tool: String,
                nodeID: String?, branchID: String?, outcome: Outcome) {
        self.id = id
        self.date = date
        self.client = client
        self.tool = tool
        self.nodeID = nodeID
        self.branchID = branchID
        self.outcome = outcome
    }
}

/// Where the agent gatekeeper keeps its socket and access log: next to the
/// vault folder, never inside it, so vault sync never carries them.
public enum AgentAccessLocation {
    public static let socketFileName = "agent.sock"
    public static let logFileName = "agent-access.jsonl"

    public static func folder(forVaultRoot vaultRoot: URL) -> URL {
        vaultRoot.standardizedFileURL.deletingLastPathComponent()
    }

    public static func socketURL(forVaultRoot vaultRoot: URL) -> URL {
        folder(forVaultRoot: vaultRoot).appendingPathComponent(socketFileName)
    }

    public static func logURL(forVaultRoot vaultRoot: URL) -> URL {
        folder(forVaultRoot: vaultRoot).appendingPathComponent(logFileName)
    }
}

/// Append-only JSON Lines access log, readable only by the current user.
public struct AgentAccessLogFile: Sendable {
    /// Older entries are dropped on load once the file grows past this.
    public static let keptEntries = 1000

    public let url: URL

    public init(url: URL) {
        self.url = url
    }

    /// Entries oldest first. Lines that do not decode are skipped.
    public func load() -> [AgentAccessEntry] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        let decoder = Self.decoder
        var entries = data.split(separator: UInt8(ascii: "\n")).compactMap {
            try? decoder.decode(AgentAccessEntry.self, from: Data($0))
        }
        if entries.count > Self.keptEntries {
            entries.removeFirst(entries.count - Self.keptEntries)
            rewrite(entries)
        }
        return entries
    }

    public func append(_ entry: AgentAccessEntry) {
        guard var line = try? Self.encoder.encode(entry) else { return }
        line.append(UInt8(ascii: "\n"))
        let fm = FileManager.default
        if !fm.fileExists(atPath: url.path) {
            try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            fm.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600])
        }
        guard let handle = try? FileHandle(forWritingTo: url) else { return }
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: line)
    }

    private func rewrite(_ entries: [AgentAccessEntry]) {
        var data = Data()
        for entry in entries {
            guard let line = try? Self.encoder.encode(entry) else { continue }
            data.append(line)
            data.append(UInt8(ascii: "\n"))
        }
        try? data.write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }

    private static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return decoder
    }
}

/// Persists the one branch shared with agents. Nothing is stored until the
/// user shares a branch, so agents are denied by default.
public final class AgentGrantStore {
    public static let defaultKey = "tinkerway.agentGrantNodeID"

    private let defaults: UserDefaults
    private let storageKey: String

    public init(defaults: UserDefaults = .standard, storageKey: String = AgentGrantStore.defaultKey) {
        self.defaults = defaults
        self.storageKey = storageKey
    }

    public func load() -> NodeID? {
        defaults.string(forKey: storageKey).flatMap(NodeID.init)
    }

    public func save(_ nodeID: NodeID?) {
        if let nodeID {
            defaults.set(nodeID.rawValue, forKey: storageKey)
        } else {
            defaults.removeObject(forKey: storageKey)
        }
    }
}
