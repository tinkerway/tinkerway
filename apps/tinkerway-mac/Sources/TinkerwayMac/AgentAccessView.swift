import AppKit
import SwiftUI
import TinkerwayMacCore
import TinkerwayVault

/// How an agent launches Tinkerway's MCP server: this binary with `--mcp`.
enum AgentConnection {
    static let bridgeFlag = "--mcp"
    static let serverName = "tinkerway"

    static var executablePath: String {
        Bundle.main.executableURL?.resolvingSymlinksInPath().path ?? CommandLine.arguments[0]
    }

    /// Set when the app runs against a custom vault, so the bridge finds the same socket.
    static var vaultRootOverride: String? {
        ProcessInfo.processInfo.environment["TINKERWAY_VAULT_ROOT"].flatMap {
            $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0
        }
    }

    static func cliCommand(_ tool: String) -> String {
        var command = "\(tool) mcp add \(serverName) -- "
        if let root = vaultRootOverride {
            command += "env TINKERWAY_VAULT_ROOT=\(shellQuoted(root)) "
        }
        return command + "\(shellQuoted(executablePath)) \(bridgeFlag)"
    }

    static var jsonEntry: String {
        var server: [String: Any] = ["command": executablePath, "args": [bridgeFlag]]
        if let root = vaultRootOverride {
            server["env"] = ["TINKERWAY_VAULT_ROOT": root]
        }
        let data = try? JSONSerialization.data(
            withJSONObject: ["mcpServers": [serverName: server]],
            options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        )
        return data.map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    private static func shellQuoted(_ text: String) -> String {
        text.allSatisfy({ $0.isLetter || $0.isNumber || "/._-+".contains($0) })
            ? text
            : "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}

// MARK: - Agent Access window

struct AgentAccessView: View {
    @Bindable var gatekeeper: AgentGatekeeper
    @Bindable var model: VaultModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Agent access")
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(Theme.ink)
                    Text("Amp, Claude, and Cursor can read one branch of your tree, read-only. Everything else is denied, and every read is logged below.")
                        .font(.callout)
                        .foregroundStyle(Theme.slate)
                        .fixedSize(horizontal: false, vertical: true)
                }

                sharedBranchSection
                logSection
                connectSection
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Theme.canvasBackground)
        .frame(minWidth: 560, minHeight: 480)
    }

    // MARK: Shared branch

    private var sharedBranchSection: some View {
        AgentCard(title: "SHARED BRANCH") {
            if let branch = gatekeeper.grantedBranch {
                HStack(alignment: .center, spacing: 12) {
                    Image(systemName: "antenna.radiowaves.left.and.right")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(Theme.accent)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(branch.title.replacingOccurrences(of: "\n", with: " "))
                            .font(.headline)
                            .foregroundStyle(Theme.ink)
                            .lineLimit(2)
                        Text(branchSummary(branch))
                            .font(.caption)
                            .foregroundStyle(Theme.muted)
                    }
                    Spacer()
                    Button("Show in Tree") {
                        NSApplication.shared.activate(ignoringOtherApps: true)
                        model.showInTree(nodeID: branch.id)
                    }
                    .controlSize(.small)
                    StopSharingButton(gatekeeper: gatekeeper)
                }
            } else if gatekeeper.grantedNodeID != nil {
                HStack {
                    Text("The shared node no longer exists, so agents are denied.")
                        .font(.callout)
                        .foregroundStyle(Theme.slate)
                    Spacer()
                    StopSharingButton(gatekeeper: gatekeeper)
                }
            } else {
                HStack(spacing: 12) {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Theme.muted)
                    Text("Nothing is shared, so agents are denied. Select a node in Tree and choose **Share with Agents**.")
                        .font(.callout)
                        .foregroundStyle(Theme.slate)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func branchSummary(_ branch: TreeNode) -> String {
        func count(_ node: TreeNode) -> Int { 1 + node.children.map(count).reduce(0, +) }
        let total = count(branch)
        return "\(total) \(total == 1 ? "node" : "nodes") · read-only · stop sharing anytime"
    }

    // MARK: Connect

    private var connectSection: some View {
        AgentCard(title: "CONNECT AN AGENT") {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Circle()
                        .fill(gatekeeper.serverError == nil ? Color.green : Color.orange)
                        .frame(width: 8, height: 8)
                    if let error = gatekeeper.serverError {
                        Text(error)
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .textSelection(.enabled)
                    } else {
                        Text(connectedSummary)
                            .font(.caption)
                            .foregroundStyle(Theme.slate)
                    }
                }

                Text("Add Tinkerway as a local MCP server once. Tinkerway has to be running (it stays in the menu bar).")
                    .font(.caption)
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)

                CopyableSnippet(label: "Amp", text: AgentConnection.cliCommand("amp"))
                CopyableSnippet(label: "Claude Code", text: AgentConnection.cliCommand("claude"))
                CopyableSnippet(
                    label: "Claude Desktop, Cursor, or Amp settings (\"amp.mcpServers\")",
                    text: AgentConnection.jsonEntry
                )
            }
        }
    }

    private var connectedSummary: String {
        let names = Array(Set(gatekeeper.connectedClients.values)).sorted()
        return names.isEmpty
            ? "Listening for agents on this Mac only"
            : "Connected: \(names.joined(separator: ", "))"
    }

    // MARK: Log

    private var logSection: some View {
        AgentCard(title: "ACCESS LOG") {
            if gatekeeper.entries.isEmpty {
                Text("No agent has read anything yet.")
                    .font(.callout)
                    .foregroundStyle(Theme.muted)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(gatekeeper.entries.reversed().prefix(200))) { entry in
                        AccessLogRow(entry: entry, gatekeeper: gatekeeper)
                        Divider().overlay(Theme.horizon.opacity(0.5))
                    }
                }
            }
        }
    }
}

private struct AccessLogRow: View {
    let entry: AgentAccessEntry
    let gatekeeper: AgentGatekeeper

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(entry.outcome == .allowed ? "Read" : "Denied")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(entry.outcome == .allowed ? Theme.accent : Theme.queuedBadgeFg)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(entry.outcome == .allowed ? Theme.organizedBadgeBg : Theme.queuedBadgeBg, in: Capsule())
                .frame(width: 62, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(targetDescription)
                    .font(.callout)
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
                Text("\(entry.client) · \(entry.tool)")
                    .font(.caption)
                    .foregroundStyle(Theme.muted)
                    .lineLimit(1)
            }
            Spacer()
            Text(entry.date.formatted(date: .abbreviated, time: .standard))
                .font(.caption)
                .foregroundStyle(Theme.muted)
        }
        .padding(.vertical, 8)
    }

    private var targetDescription: String {
        guard let nodeID = entry.nodeID, !nodeID.isEmpty else {
            return entry.outcome == .denied ? "Nothing was shared" : "Shared branch"
        }
        if let title = gatekeeper.title(of: nodeID) {
            return title.replacingOccurrences(of: "\n", with: " ")
        }
        return "Unknown node \(nodeID.prefix(8))…"
    }
}

private struct AgentCard<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.system(size: 10.5, weight: .semibold))
                .tracking(0.6)
                .foregroundStyle(Theme.muted)
            content
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.cardSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(Theme.horizon.opacity(0.7), lineWidth: 1)
                )
        }
    }
}

private struct CopyableSnippet: View {
    let label: String
    let text: String
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(label)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Theme.slate)
                Spacer()
                Button(copied ? "Copied" : "Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                    copied = true
                }
                .buttonStyle(.borderless)
                .font(.caption)
            }
            Text(text)
                .font(.system(size: 11.5, design: .monospaced))
                .foregroundStyle(Theme.ink)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.canvasBackground, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
    }
}

struct StopSharingButton: View {
    let gatekeeper: AgentGatekeeper

    var body: some View {
        Button("Stop Sharing") {
            gatekeeper.revoke()
        }
        .controlSize(.small)
        .help("Agents are denied from their next request")
    }
}

// MARK: - Pieces placed in the main window

/// Detail pane section: share this node's branch with agents, or stop.
struct AgentShareSection: View {
    let nodeID: NodeID
    @Environment(AgentGatekeeper.self) private var gatekeeper
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("AI AGENTS")
                .font(.system(size: 10.5, weight: .semibold))
                .tracking(0.6)
                .foregroundStyle(Theme.muted)

            HStack(alignment: .top, spacing: 10) {
                Image(systemName: isShared ? "antenna.radiowaves.left.and.right" : "lock.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(isShared ? Theme.accent : Theme.muted)
                    .frame(width: 16)
                Text(message)
                    .font(.callout)
                    .foregroundStyle(Theme.slate)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 8) {
                if isShared {
                    StopSharingButton(gatekeeper: gatekeeper)
                } else {
                    Button(gatekeeper.grantedBranch == nil ? "Share with Agents" : "Share This Instead") {
                        gatekeeper.grant(nodeID)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.accent)
                    .controlSize(.small)
                }
                Button("Agent Access…") {
                    openWindow(id: AgentAccessView.windowID)
                }
                .buttonStyle(.borderless)
                .font(.caption)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.cardSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(isShared ? Theme.accent.opacity(0.6) : Theme.horizon.opacity(0.65), lineWidth: 1)
        )
    }

    private var isShared: Bool { gatekeeper.isShared(nodeID) }

    private var message: String {
        let sharedTitle = gatekeeper.grantedBranch.map { "“\($0.title.replacingOccurrences(of: "\n", with: " "))”" }
        if gatekeeper.grantedNodeID == nodeID {
            return "Shared with agents, read-only: this node and everything under it."
        }
        if isShared, let sharedTitle {
            return "Agents can read this as part of the shared branch \(sharedTitle)."
        }
        if let sharedTitle {
            return "Agents can't see this. You're sharing \(sharedTitle); only one branch is shared at a time."
        }
        return "Agents can't see this. Share it to let Amp, Claude, or Cursor read this node and everything under it, read-only."
    }
}

/// Node context menu item: share this branch with agents, or stop.
struct AgentShareMenuItem: View {
    let nodeID: NodeID
    @Environment(AgentGatekeeper.self) private var gatekeeper

    var body: some View {
        if gatekeeper.grantedNodeID == nodeID {
            Button("Stop Sharing with Agents") { gatekeeper.revoke() }
        } else {
            Button("Share with Agents") { gatekeeper.grant(nodeID) }
        }
    }
}

/// Small marker on the shared node's row in the outline.
struct AgentSharedBadge: View {
    let nodeID: NodeID
    @Environment(AgentGatekeeper.self) private var gatekeeper

    var body: some View {
        if gatekeeper.grantedNodeID == nodeID {
            Image(systemName: "antenna.radiowaves.left.and.right")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(Theme.accent)
                .help("Shared with agents (read-only)")
        }
    }
}

/// Header pill showing what agents can see; opens Agent Access.
struct AgentStatusButton: View {
    @Environment(AgentGatekeeper.self) private var gatekeeper
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let branch = gatekeeper.grantedBranch
        Button {
            openWindow(id: AgentAccessView.windowID)
        } label: {
            HStack(spacing: 5) {
                Image(systemName: branch == nil ? "lock.fill" : "antenna.radiowaves.left.and.right")
                    .font(.system(size: 10))
                Text(branch == nil ? "Agents off" : "Agents on")
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(1)
                    .fixedSize()
            }
            .foregroundStyle(branch == nil ? Theme.slate : Theme.accent)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(Theme.cardSurface, in: Capsule())
            .overlay(Capsule().stroke(branch == nil ? Theme.horizon.opacity(0.7) : Theme.accent.opacity(0.6), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .help(branch.map { "Agents can read “\($0.title.replacingOccurrences(of: "\n", with: " "))”, read-only. Click for the access log." }
              ?? "No branch is shared with agents")
    }
}

extension AgentAccessView {
    static let windowID = "agents"
}
