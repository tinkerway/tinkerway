import Foundation
import Observation
import TinkerwayVault

/// Local MCP gatekeeper: answers MCP requests from agents with the one branch
/// the user shared, read-only, and logs every read.
///
/// Deny by default: with no branch shared, every read is refused. Agents only
/// ever see titles and captured text from `VaultModel`; the master key stays
/// inside `TinkerwayVault`.
@Observable
@MainActor
public final class AgentGatekeeper {
    public static let serverName = "tinkerway"
    public static let supportedProtocolVersions = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]

    /// Root of the shared branch, or nil when nothing is shared.
    public private(set) var grantedNodeID: NodeID?
    /// Access log, oldest first.
    public private(set) var entries: [AgentAccessEntry]
    /// Agents connected right now, by connection.
    public private(set) var connectedClients: [Int: String] = [:]
    /// Nil while the local server listens; otherwise why it is not.
    public var serverError: String?

    private let model: VaultModel
    private let grantStore: AgentGrantStore
    private let logFile: AgentAccessLogFile
    private let now: () -> Date
    private var server: AgentSocketServer?

    public init(
        model: VaultModel,
        grantStore: AgentGrantStore = AgentGrantStore(),
        logFile: AgentAccessLogFile,
        now: @escaping () -> Date = Date.init
    ) {
        self.model = model
        self.grantStore = grantStore
        self.logFile = logFile
        self.now = now
        self.grantedNodeID = grantStore.load()
        self.entries = logFile.load()
    }

    // MARK: - Grant

    /// The shared branch as it is now, or nil when nothing is shared or the
    /// shared node no longer exists.
    public var grantedBranch: TreeNode? {
        grantedNodeID.flatMap { Self.find($0, in: model.forest) }
    }

    /// Share `nodeID` and everything under it, replacing any earlier share.
    public func grant(_ nodeID: NodeID) {
        grantedNodeID = nodeID
        grantStore.save(nodeID)
    }

    /// Stop sharing. Takes effect on the agents' next request.
    public func revoke() {
        grantedNodeID = nil
        grantStore.save(nil)
    }

    /// True when `nodeID` is the shared root or under it.
    public func isShared(_ nodeID: NodeID) -> Bool {
        guard let branch = grantedBranch else { return false }
        return Self.find(nodeID, in: [branch]) != nil
    }

    /// Current title of `nodeID` anywhere in the tree, for the log view.
    public func title(of nodeID: String) -> String? {
        NodeID(nodeID).flatMap { Self.find($0, in: model.forest)?.title }
    }

    // MARK: - Connections

    /// Serve agents on the Unix socket at `socketURL`. A failure is kept in
    /// `serverError` for the UI.
    public func startServer(at socketURL: URL) {
        stopServer()
        let server = AgentSocketServer(
            socketURL: socketURL,
            onLine: { [weak self] connection, line, reply in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        reply(self?.handle(line, connection: connection))
                    }
                }
            },
            onClose: { [weak self] connection in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated { self?.connectionClosed(connection) }
                }
            }
        )
        do {
            try server.start()
            self.server = server
            serverError = nil
        } catch {
            serverError = String(describing: error)
        }
    }

    public func stopServer() {
        server?.stop()
        server = nil
        connectedClients = [:]
    }

    public func connectionClosed(_ connection: Int) {
        connectedClients[connection] = nil
    }

    /// Answer one newline-delimited JSON-RPC message from `connection`.
    /// Returns the response line to send, or nil for notifications.
    public func handle(_ line: Data, connection: Int) -> Data? {
        guard let object = try? JSONSerialization.jsonObject(with: line),
              let message = object as? [String: Any] else {
            return Self.encode(["jsonrpc": "2.0", "id": NSNull(),
                                "error": ["code": -32700, "message": "Parse error"]])
        }
        guard let id = message["id"], !(id is NSNull) else {
            // Notifications such as notifications/initialized need no reply.
            return nil
        }
        let method = message["method"] as? String ?? ""
        let params = message["params"] as? [String: Any] ?? [:]

        let result: [String: Any]
        switch method {
        case "initialize":
            result = initialize(params, connection: connection)
        case "ping":
            result = [:]
        case "tools/list":
            result = ["tools": Self.tools]
        case "tools/call":
            result = callTool(params, connection: connection)
        default:
            return Self.encode(["jsonrpc": "2.0", "id": id,
                                "error": ["code": -32601, "message": "Method not found: \(method)"]])
        }
        return Self.encode(["jsonrpc": "2.0", "id": id, "result": result])
    }

    private func initialize(_ params: [String: Any], connection: Int) -> [String: Any] {
        let info = params["clientInfo"] as? [String: Any]
        let name = (info?["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "Unknown agent"
        let version = info?["version"] as? String
        connectedClients[connection] = [name, version].compactMap { $0 }.joined(separator: " ")

        let requested = params["protocolVersion"] as? String ?? ""
        let negotiated = Self.supportedProtocolVersions.contains(requested)
            ? requested : Self.supportedProtocolVersions[0]
        return [
            "protocolVersion": negotiated,
            "capabilities": ["tools": ["listChanged": false]],
            "serverInfo": ["name": Self.serverName, "title": "Tinkerway", "version": "0.1.0"],
            "instructions": """
                Tinkerway shares one branch of the user's private outline, read-only. \
                Call read_branch to see it. Everything outside that branch is denied, \
                and every read is logged for the user.
                """,
        ]
    }

    // MARK: - Tools

    private static let tools: [[String: Any]] = [
        [
            "name": "read_branch",
            "title": "Read shared branch",
            "description": """
                Read the branch of the user's Tinkerway outline that they shared with agents: \
                each node's title and id, its original captured text, and its children. \
                Read-only. Fails when the user has not shared a branch.
                """,
            "inputSchema": ["type": "object", "properties": [String: Any]()],
            "annotations": ["readOnlyHint": true, "openWorldHint": false],
        ],
        [
            "name": "read_node",
            "title": "Read one node",
            "description": """
                Read one node inside the shared branch by its id (from read_branch): its title, \
                its path from the shared root, its original captured text, and its direct children. \
                Nodes outside the shared branch are denied.
                """,
            "inputSchema": [
                "type": "object",
                "properties": ["node_id": ["type": "string", "description": "32 hex character node id."]],
                "required": ["node_id"],
            ],
            "annotations": ["readOnlyHint": true, "openWorldHint": false],
        ],
    ]

    private func callTool(_ params: [String: Any], connection: Int) -> [String: Any] {
        let name = params["name"] as? String ?? ""
        let arguments = params["arguments"] as? [String: Any] ?? [:]
        let client = connectedClients[connection] ?? "Unknown agent"
        let branch = grantedBranch

        switch name {
        case "read_branch":
            guard let branch else {
                log(client: client, tool: name, nodeID: nil, outcome: .denied)
                return Self.toolError(Self.nothingSharedMessage)
            }
            log(client: client, tool: name, nodeID: branch.id.rawValue, outcome: .allowed)
            return Self.toolText(renderBranch(branch))

        case "read_node":
            let requested = arguments["node_id"] as? String ?? ""
            guard let branch else {
                log(client: client, tool: name, nodeID: requested, outcome: .denied)
                return Self.toolError(Self.nothingSharedMessage)
            }
            // Same answer for unknown and unshared ids, so agents cannot probe the tree.
            guard let nodeID = NodeID(requested),
                  let path = Self.path(to: nodeID, in: [branch]),
                  let node = path.last else {
                log(client: client, tool: name, nodeID: requested, outcome: .denied)
                return Self.toolError("Access denied: that node is not in the branch the user shared.")
            }
            log(client: client, tool: name, nodeID: nodeID.rawValue, outcome: .allowed)
            return Self.toolText(renderNode(node, path: path))

        default:
            return Self.toolError("Unknown tool: \(name)")
        }
    }

    private static let nothingSharedMessage =
        "Access denied: the user has not shared a branch. Ask them to select a node in Tinkerway and choose Share with Agents."

    private func log(client: String, tool: String, nodeID: String?, outcome: AgentAccessEntry.Outcome) {
        let entry = AgentAccessEntry(date: now(), client: client, tool: tool, nodeID: nodeID,
                                     branchID: grantedNodeID?.rawValue, outcome: outcome)
        entries.append(entry)
        if entries.count > AgentAccessLogFile.keptEntries {
            entries.removeFirst(entries.count - AgentAccessLogFile.keptEntries)
        }
        logFile.append(entry)
    }

    // MARK: - Rendering

    private var capturesByID: [NoteID: StreamItem] {
        Dictionary(model.streamItems.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    private func renderBranch(_ branch: TreeNode) -> String {
        let captures = capturesByID
        var lines = [
            "Shared from Tinkerway (read-only): \(Self.oneLine(branch.title))",
            "",
        ]
        func walk(_ node: TreeNode, depth: Int) {
            let indent = String(repeating: "  ", count: depth)
            lines.append("\(indent)- \(Self.oneLine(node.title)) (id: \(node.id.rawValue))")
            if let text = Self.captureText(of: node, in: captures) {
                for line in text.components(separatedBy: "\n") {
                    lines.append("\(indent)  > \(line)")
                }
            }
            for child in node.children { walk(child, depth: depth + 1) }
        }
        walk(branch, depth: 0)
        return lines.joined(separator: "\n")
    }

    private func renderNode(_ node: TreeNode, path: [TreeNode]) -> String {
        var lines = [
            "Title: \(node.title)",
            "Id: \(node.id.rawValue)",
            "Path: \(path.map { Self.oneLine($0.title) }.joined(separator: " › "))",
        ]
        if let text = Self.captureText(of: node, in: capturesByID) {
            lines += ["", "Original capture:", text]
        }
        lines += ["", node.children.isEmpty ? "No children." : "Children:"]
        for child in node.children {
            lines.append("- \(Self.oneLine(child.title)) (id: \(child.id.rawValue))")
        }
        return lines.joined(separator: "\n")
    }

    /// The node's captured text, unless it only repeats the title.
    private static func captureText(of node: TreeNode, in captures: [NoteID: StreamItem]) -> String? {
        guard let sourceID = node.sourceNoteID,
              let item = captures[sourceID], item.isReadable else { return nil }
        let text = item.rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, squash(text) != squash(node.title) else { return nil }
        return text
    }

    private static func squash(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private static func oneLine(_ text: String) -> String {
        text.replacingOccurrences(of: "\n", with: " ")
    }

    private static func toolText(_ text: String) -> [String: Any] {
        ["content": [["type": "text", "text": text]]]
    }

    private static func toolError(_ text: String) -> [String: Any] {
        ["content": [["type": "text", "text": text]], "isError": true]
    }

    private static func encode(_ object: [String: Any]) -> Data? {
        try? JSONSerialization.data(withJSONObject: object, options: [.withoutEscapingSlashes])
    }

    // MARK: - Tree lookups

    static func find(_ id: NodeID, in nodes: [TreeNode]) -> TreeNode? {
        path(to: id, in: nodes)?.last
    }

    /// Nodes from the first of `nodes` down to `id`, or nil if absent.
    static func path(to id: NodeID, in nodes: [TreeNode]) -> [TreeNode]? {
        for node in nodes {
            if node.id == id { return [node] }
            if let rest = path(to: id, in: node.children) { return [node] + rest }
        }
        return nil
    }
}
