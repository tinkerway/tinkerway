import Darwin
import Foundation
import XCTest
@testable import TinkerwayMacCore
@testable import TinkerwayVault

@MainActor
final class AgentGatekeeperTests: XCTestCase {
    private var folder: URL!
    private var defaults: UserDefaults!

    override func setUp() async throws {
        // Short path: Unix socket paths are limited to 104 bytes.
        folder = URL(fileURLWithPath: "/tmp/tw-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let suite = "tinkerway.agents.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock { [folder] in
            UserDefaults().removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: folder!)
        }
    }

    private func makeGatekeeper(_ model: VaultModel) -> AgentGatekeeper {
        AgentGatekeeper(
            model: model,
            grantStore: AgentGrantStore(defaults: defaults),
            logFile: AgentAccessLogFile(url: AgentAccessLocation.logURL(forVaultRoot: folder.appendingPathComponent("vault")))
        )
    }

    private func makeModel(_ vault: FakeVault) -> VaultModel {
        VaultModel(vaultRoot: folder.appendingPathComponent("vault"),
                   shortcutStore: ShortcutStore(defaults: defaults),
                   opener: { _ in vault })
    }

    private func call(_ gatekeeper: AgentGatekeeper, _ method: String, _ params: [String: Any] = [:],
                      connection: Int = 1) throws -> [String: Any] {
        let request = try JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": 7, "method": method, "params": params])
        let response = try XCTUnwrap(gatekeeper.handle(request, connection: connection))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: response) as? [String: Any])
        XCTAssertEqual(object["id"] as? Int, 7)
        return try XCTUnwrap(object["result"] as? [String: Any], "\(object)")
    }

    /// Returns the tool's text and whether it reported an error.
    private func tool(_ gatekeeper: AgentGatekeeper, _ name: String, _ arguments: [String: Any] = [:]) throws -> (String, Bool) {
        let result = try call(gatekeeper, "tools/call", ["name": name, "arguments": arguments])
        let content = try XCTUnwrap(result["content"] as? [[String: Any]])
        return (content.compactMap { $0["text"] as? String }.joined(), result["isError"] as? Bool ?? false)
    }

    func testOnlyTheSharedBranchIsReadableAndEveryReadIsLogged() throws {
        let vault = FakeVault()
        let roadmap = try vault.createNode(title: "Acme roadmap", under: nil)
        let step3 = try vault.createNode(title: "Step 3 gatekeeper", under: roadmap)
        let secret = try vault.createNode(title: "Salary negotiation", under: roadmap)
        let model = makeModel(vault)
        let task = try XCTUnwrap(model.addUnder(
            parentID: step3,
            rawText: "Ship the local MCP server with grants and an access log before the two week test"
        ))
        let gatekeeper = makeGatekeeper(model)

        let initialize = try call(gatekeeper, "initialize", [
            "protocolVersion": "2025-06-18",
            "clientInfo": ["name": "amp", "version": "1.2"],
        ])
        XCTAssertEqual(initialize["protocolVersion"] as? String, "2025-06-18")
        XCTAssertNil(gatekeeper.handle(Data(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#.utf8), connection: 1))
        let tools = try XCTUnwrap(call(gatekeeper, "tools/list")["tools"] as? [[String: Any]])
        XCTAssertEqual(tools.compactMap { $0["name"] as? String }, ["read_branch", "read_node"])

        // Deny by default.
        let (unshared, unsharedFailed) = try tool(gatekeeper, "read_branch")
        XCTAssertTrue(unsharedFailed)
        XCTAssertFalse(unshared.contains("Acme roadmap"))

        gatekeeper.grant(step3)
        XCTAssertEqual(makeGatekeeper(model).grantedNodeID, step3, "grant survives relaunch")

        let (branch, branchFailed) = try tool(gatekeeper, "read_branch")
        XCTAssertFalse(branchFailed)
        XCTAssertTrue(branch.contains("Step 3 gatekeeper (id: \(step3.rawValue))"), branch)
        XCTAssertTrue(branch.contains("> Ship the local MCP server with grants and an access log before the two week test"), branch)
        XCTAssertFalse(branch.contains("Acme roadmap"), "parent outside the branch leaked")
        XCTAssertFalse(branch.contains("Salary"), "sibling outside the branch leaked")

        let (node, nodeFailed) = try tool(gatekeeper, "read_node", ["node_id": task.rawValue])
        XCTAssertFalse(nodeFailed)
        XCTAssertTrue(node.contains("Path: Step 3 gatekeeper › "), node)
        XCTAssertFalse(node.contains("Acme roadmap"))

        for outside in [secret.rawValue, roadmap.rawValue, "not-an-id"] {
            let (denied, deniedFailed) = try tool(gatekeeper, "read_node", ["node_id": outside])
            XCTAssertTrue(deniedFailed, outside)
            XCTAssertFalse(denied.contains("Salary") || denied.contains("Acme"), denied)
        }

        gatekeeper.revoke()
        XCTAssertTrue(try tool(gatekeeper, "read_branch").1, "revoke takes effect on the next request")
        XCTAssertNil(makeGatekeeper(model).grantedNodeID)

        let expected: [(String, String?, AgentAccessEntry.Outcome)] = [
            ("read_branch", nil, .denied),
            ("read_branch", step3.rawValue, .allowed),
            ("read_node", task.rawValue, .allowed),
            ("read_node", secret.rawValue, .denied),
            ("read_node", roadmap.rawValue, .denied),
            ("read_node", "not-an-id", .denied),
            ("read_branch", nil, .denied),
        ]
        for log in [gatekeeper.entries, makeGatekeeper(model).entries] {
            XCTAssertEqual(log.count, expected.count)
            for (entry, want) in zip(log, expected) {
                XCTAssertEqual(entry.client, "amp 1.2")
                XCTAssertEqual(entry.tool, want.0)
                XCTAssertEqual(entry.nodeID, want.1)
                XCTAssertEqual(entry.outcome, want.2)
            }
        }
        XCTAssertEqual(gatekeeper.entries[1].branchID, step3.rawValue)
        XCTAssertNil(gatekeeper.entries[6].branchID)

        // Moving a node out of the shared branch hides it; deleting the shared
        // node denies everything, including its children promoted to the parent.
        gatekeeper.grant(step3)
        XCTAssertTrue(model.move(nodeID: task, to: roadmap))
        XCTAssertTrue(try tool(gatekeeper, "read_node", ["node_id": task.rawValue]).1)
        XCTAssertTrue(model.move(nodeID: task, to: step3))
        XCTAssertFalse(try tool(gatekeeper, "read_node", ["node_id": task.rawValue]).1)
        XCTAssertTrue(model.delete(nodeID: step3))
        XCTAssertTrue(try tool(gatekeeper, "read_branch").1)
        XCTAssertTrue(try tool(gatekeeper, "read_node", ["node_id": task.rawValue]).1)
    }

    func testServesMCPOverAPrivateUnixSocket() async throws {
        let vault = FakeVault()
        let project = try vault.createNode(title: "Tinkerway", under: nil)
        let gatekeeper = makeGatekeeper(makeModel(vault))
        gatekeeper.grant(project)
        let socketURL = AgentAccessLocation.socketURL(forVaultRoot: folder.appendingPathComponent("vault"))
        gatekeeper.startServer(at: socketURL)
        defer { gatekeeper.stopServer() }
        XCTAssertNil(gatekeeper.serverError)

        let mode = try FileManager.default.attributesOfItem(atPath: socketURL.path)[.posixPermissions] as? Int
        XCTAssertEqual(mode, 0o600)

        let second = makeGatekeeper(makeModel(vault))
        second.startServer(at: socketURL)
        XCTAssertNotNil(second.serverError, "a second server must not steal a live socket")

        // Requests and a notification in one write, then the client closes its
        // side at once: every reply must still arrive before the server closes.
        let fd = try XCTUnwrap(UnixSocket.connect(path: socketURL.path))
        let requests = """
            {"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","clientInfo":{"name":"claude-code","version":"2.0"}}}
            {"jsonrpc":"2.0","method":"notifications/initialized"}
            {"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"read_branch","arguments":{}}}

            """
        XCTAssertTrue(UnixSocket.writeAll(fd, Data(requests.utf8)))
        shutdown(fd, SHUT_WR)

        let lines = try await Task.detached { () throws -> [String] in
            var received = Data()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while true {
                let count = read(fd, &buffer, buffer.count)
                guard count >= 0 else { throw CocoaError(.fileReadUnknown) }
                if count == 0 { break }
                received.append(contentsOf: buffer[0..<count])
            }
            close(fd)
            return String(decoding: received, as: UTF8.self).split(separator: "\n").map(String.init)
        }.value

        guard lines.count == 2 else { return XCTFail("expected 2 replies, got \(lines)") }
        XCTAssertTrue(lines[0].contains(#""id":1"#) && lines[0].contains(#""name":"tinkerway""#), lines[0])
        XCTAssertTrue(lines[1].contains(#""id":2"#) && lines[1].contains("Tinkerway (id: \(project.rawValue))"), lines[1])
        XCTAssertEqual(gatekeeper.entries.last?.client, "claude-code 2.0")
        XCTAssertEqual(gatekeeper.entries.last?.outcome, .allowed)
    }
}
