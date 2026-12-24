import AppKit
import SwiftUI
import TinkerwayMacCore
import TinkerwayVault

/// An outline edit that needs a confirmation or sheet first.
enum NodeRequest {
    case move(NodeID)
    case delete(NodeID)
}

private struct MoveRequest: Identifiable {
    let id: NodeID
}

struct MainView: View {
    @Bindable var model: VaultModel
    @State private var pendingDeleteID: NodeID?
    @State private var moveRequest: MoveRequest?

    var body: some View {
        Group {
            switch model.loadState {
            case .unlocked:
                unlockedWorkspace
            case .failed(let message):
                unlockFailedView(message: message)
            }
        }
        .background(Theme.canvasBackground)
        .frame(minWidth: 520, minHeight: 420)
    }

    // MARK: - Unlocked workspace

    private var unlockedWorkspace: some View {
        VStack(spacing: 0) {
            topHeaderBar
            Divider().overlay(Theme.horizon)

            if let err = model.lastActionError {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text(err)
                        .font(.caption)
                        .foregroundStyle(Theme.ink)
                    Spacer()
                    Button("Dismiss") {
                        model.lastActionError = nil
                    }
                    .buttonStyle(.borderless)
                    .font(.caption)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(Color.orange.opacity(0.12))
            }

            OutlineView(model: model, onRequest: handle)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            keyHints
        }
        .background(Theme.canvasBackground)
        .confirmationDialog(deleteHeading, isPresented: isDeletePresented, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                if let id = pendingDeleteID { _ = model.delete(nodeID: id) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(deleteMessage)
        }
        .sheet(item: $moveRequest) { request in
            MoveNodeSheet(model: model, nodeID: request.id) { moveRequest = nil }
        }
    }

    private var isDeletePresented: Binding<Bool> {
        Binding(get: { pendingDeleteID != nil }, set: { if !$0 { pendingDeleteID = nil } })
    }

    private func handle(_ request: NodeRequest) {
        switch request {
        case .move(let nodeID):
            moveRequest = MoveRequest(id: nodeID)
        case .delete(let nodeID):
            pendingDeleteID = nodeID
        }
    }

    private var deleteHeading: String {
        guard let id = pendingDeleteID else { return "" }
        return "Delete “\(oneLine(model.treeNode(id)?.title ?? ""))”?"
    }

    private var deleteMessage: String {
        guard let id = pendingDeleteID, let node = model.treeNode(id) else { return "" }
        var parts: [String] = []
        if !node.children.isEmpty {
            parts.append(node.children.count == 1
                ? "Its child moves up into its place."
                : "Its \(node.children.count) children move up into its place.")
        }
        return parts.joined(separator: " ")
    }

    private var topHeaderBar: some View {
        HStack(spacing: 14) {
            HStack(spacing: 8) {
                Image(systemName: "point.3.connected.trianglepath.dotted")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Theme.accent)
                Text("Tinkerway")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.ink)
            }

            Spacer()

            AgentStatusButton()

        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
    }

    private var keyHints: some View {
        HStack(spacing: 14) {
            keyHint("↩", "new row")
            keyHint("⇥", "indent")
            keyHint("⇧⇥", "outdent")
            keyHint("↑↓", "move")
            keyHint("⌥⌘↑↓", "reorder")
            keyHint("⌘↑↓", "fold")
            Spacer()
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 7)
        .background(Theme.cardSurface.opacity(0.6))
        .overlay(alignment: .top) { Divider().overlay(Theme.horizon.opacity(0.6)) }
    }

    private func keyHint(_ key: String, _ label: String) -> some View {
        HStack(spacing: 4) {
            Text(key)
                .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                .foregroundStyle(Theme.slate)
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(Theme.muted)
        }
        .fixedSize()
    }

    // MARK: - Unlock error view

    private func unlockFailedView(message: String) -> some View {
        VStack(spacing: 16) {
            Image(systemName: "lock.trianglebadge.exclamationmark")
                .font(.system(size: 42))
                .foregroundStyle(.orange)

            Text("Could not open your Tinkerway vault")
                .font(.title3.weight(.semibold))
                .foregroundStyle(Theme.ink)

            Text(message)
                .font(.callout)
                .foregroundStyle(Theme.slate)
                .multilineTextAlignment(.center)
                .textSelection(.enabled)
                .frame(maxWidth: 460)

            Text("Existing vault files were left untouched. Tinkerway never creates a new key over an existing vault.")
                .font(.caption)
                .foregroundStyle(Theme.muted)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 440)

            Text(model.vaultRoot.path)
                .font(.caption.monospaced())
                .foregroundStyle(Theme.muted)
                .textSelection(.enabled)

            Button("Retry Unlock") {
                model.unlock()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Outline

private struct OutlineView: View {
    @Bindable var model: VaultModel
    var onRequest: (NodeRequest) -> Void

    var body: some View {
        let rows = model.visibleTreeRows
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    VStack(alignment: .leading, spacing: 1) {
                        ForEach(rows) { row in
                            OutlineRowView(row: row, model: model, onRequest: onRequest)
                                .id(row.id)
                        }
                    }

                    if rows.isEmpty {
                        Text("Your outline is empty. Start with a project, then press Return to add the next line.")
                            .font(.callout)
                            .foregroundStyle(Theme.muted)
                            .padding(.horizontal, 8)
                            .padding(.bottom, 6)
                    }

                    Button(action: model.startProject) {
                        HStack(spacing: 8) {
                            Image(systemName: "plus")
                                .font(.system(size: 10, weight: .semibold))
                                .frame(width: 18, height: 18)
                            Text("New project")
                                .font(.system(size: 13))
                        }
                        .foregroundStyle(Theme.muted)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 6)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Add a top-level row and start typing")
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 16)
                .frame(maxWidth: 820, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .onChange(of: model.focusRequest) { _, _ in
                if let id = model.selectedID {
                    proxy.scrollTo(id)
                }
            }
            .onAppear {
                // An empty outline starts with the cursor in its first row.
                if model.forest.isEmpty, model.draft == nil { model.startProject() }
            }
        }
    }
}

private struct OutlineRowView: View {
    let row: VisibleTreeRow
    @Bindable var model: VaultModel
    var onRequest: (NodeRequest) -> Void
    @Environment(AgentGatekeeper.self) private var gatekeeper
    @State private var text: String
    @State private var isHovered = false

    init(row: VisibleTreeRow, model: VaultModel, onRequest: @escaping (NodeRequest) -> Void) {
        self.row = row
        self.model = model
        self.onRequest = onRequest
        _text = State(initialValue: row.title)
    }

    private var isSelected: Bool { model.selectedID == row.id }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .top, spacing: 6) {
                disclosure

                OutlineTitleField(
                    text: $text,
                    placeholder: row.isDraft ? (row.depth == 0 ? "Project name" : "Type here") : "",
                    isProminent: row.depth == 0,
                    wantsFocus: isSelected,
                    focusRequest: model.focusRequest,
                    onFocus: { model.beginEditing(row.id) },
                    onCommand: perform,
                    onEndEditing: { model.endEditing(row.id, text: text, deselect: false) },
                    menuItems: { row.isDraft ? [] : menuItems }
                )
                .frame(maxWidth: .infinity, alignment: .leading)

                if !row.isDraft {
                    badges
                    Menu {
                        nodeMenuItems
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Theme.slate)
                            .frame(width: 20, height: 18)
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .opacity(isHovered || isSelected ? 1 : 0)
                    .help("Move, share with agents, or delete")
                }
            }

            if isSelected, !row.isDraft, let captured = model.capturedText(for: row.id) {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "quote.opening")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(Theme.muted)
                        .padding(.top, 2)
                    Text(captured)
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.slate)
                        .lineLimit(6)
                        .textSelection(.enabled)
                }
                .padding(.leading, 24)
                .padding(.bottom, 2)
                .help("Original capture. Captures never change; only the title above does.")
            }
        }
        .padding(.leading, CGFloat(row.depth) * 22 + 4)
        .padding(.trailing, 6)
        .padding(.vertical, 4)
        .background(
            isSelected
                ? Theme.organizedBadgeBg.opacity(0.6)
                : (isHovered ? Theme.cardSurface : Color.clear),
            in: RoundedRectangle(cornerRadius: 7, style: .continuous)
        )
        .onHover { isHovered = $0 }
        .contextMenu {
            if !row.isDraft { nodeMenuItems }
        }
        .onChange(of: row.title) { _, title in text = title }
    }

    @ViewBuilder
    private var disclosure: some View {
        if row.hasChildren {
            Button {
                model.toggleCollapse(nodeID: row.id)
            } label: {
                Image(systemName: row.isCollapsed ? "chevron.right" : "chevron.down")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(Theme.slate)
                    .frame(width: 18, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(row.isCollapsed ? "Expand (⌘↓)" : "Collapse (⌘↑)")
        } else {
            Circle()
                .fill(row.isDraft ? Theme.accent.opacity(0.6) : Theme.muted.opacity(0.55))
                .frame(width: 5, height: 5)
                .frame(width: 18, height: 18)
        }
    }

    @ViewBuilder
    private var badges: some View {
        HStack(spacing: 6) {
            AgentSharedBadge(nodeID: row.id)
            if row.isCollapsed && row.childCount > 0 {
                Text("\(row.childCount)")
                    .font(.system(size: 10, weight: .medium, design: .rounded))
                    .foregroundStyle(Theme.muted)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1.5)
                    .background(Theme.horizon.opacity(0.45), in: Capsule())
            }
        }
        .frame(height: 18)
    }

    private func perform(_ command: OutlineTitleField.Command) {
        switch command {
        case .newRow: model.insertRow(after: row.id, text: text)
        case .indent: model.indentRow(row.id, text: text)
        case .outdent: model.outdentRow(row.id, text: text)
        case .up: model.moveCursor(from: row.id, text: text, by: -1)
        case .down: model.moveCursor(from: row.id, text: text, by: 1)
        case .removeEmpty: model.removeEmptyRow(row.id)
        case .moveRowUp, .moveRowDown:
            if let nodeID = model.commitTitle(row.id, text) {
                _ = command == .moveRowUp ? model.moveUp(nodeID: nodeID) : model.moveDown(nodeID: nodeID)
            }
        case .collapse, .expand:
            if let nodeID = model.commitTitle(row.id, text) {
                model.setCollapsed(nodeID, command == .collapse)
            }
        case .escape:
            model.endEditing(row.id, text: text, deselect: true)
            NSApp.keyWindow?.makeFirstResponder(nil)
        }
    }

    @ViewBuilder
    private var nodeMenuItems: some View {
        ForEach(Array(menuItems.enumerated()), id: \.offset) { _, item in
            if item.startsGroup { Divider() }
            Button(item.title, role: item.isDestructive ? .destructive : nil, action: item.action)
                .disabled(!item.isEnabled)
        }
    }

    private var menuItems: [RowMenuItem] {
        let id = row.id
        return [
            RowMenuItem(title: "Move Up", isEnabled: row.canMoveUp) { _ = model.moveUp(nodeID: id) },
            RowMenuItem(title: "Move Down", isEnabled: row.canMoveDown) { _ = model.moveDown(nodeID: id) },
            RowMenuItem(title: "Move To…") { onRequest(.move(id)) },
            gatekeeper.grantedNodeID == id
                ? RowMenuItem(title: "Stop Sharing with Agents", startsGroup: true) { gatekeeper.revoke() }
                : RowMenuItem(title: "Share with Agents", startsGroup: true) { gatekeeper.grant(id) },
            RowMenuItem(title: "Delete…", isDestructive: true, startsGroup: true) { onRequest(.delete(id)) },
        ]
    }
}

// MARK: - Move sheet

/// Pick a new parent for a node: the top level or any node outside its own
/// branch. The node lands at the end of the chosen parent's children.
private struct MoveNodeSheet: View {
    @Bindable var model: VaultModel
    let nodeID: NodeID
    var onClose: () -> Void

    /// `.some(nil)` is the top level; `nil` is nothing picked yet.
    @State private var destination: NodeID??

    private enum Choice: Hashable {
        case topLevel
        case node(NodeID)
    }

    var body: some View {
        let destinations = model.moveDestinations(for: nodeID)
        VStack(alignment: .leading, spacing: 12) {
            Text("Move “\(oneLine(model.treeNode(nodeID)?.title ?? ""))” to…")
                .font(.headline)
                .foregroundStyle(Theme.ink)
                .lineLimit(1)

            List(selection: selectionBinding) {
                Label("Top level (project)", systemImage: "square.stack.3d.up")
                    .tag(Choice.topLevel)
                ForEach(destinations) { choice in
                    Text(oneLine(choice.title))
                        .lineLimit(1)
                        .padding(.leading, CGFloat(choice.depth) * 16)
                        .tag(Choice.node(choice.id))
                }
            }
            .listStyle(.bordered)
            .frame(minHeight: 240)

            HStack {
                Text("It moves with its whole branch, to the end of the chosen node.")
                    .font(.caption)
                    .foregroundStyle(Theme.muted)
                Spacer()
                Button("Cancel", role: .cancel, action: onClose)
                    .keyboardShortcut(.cancelAction)
                Button("Move") {
                    if case .some(let parent) = destination {
                        _ = model.move(nodeID: nodeID, to: parent)
                    }
                    onClose()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(destination == nil)
            }
        }
        .padding(18)
        .frame(width: 440)
    }

    private var selectionBinding: Binding<Choice?> {
        Binding(
            get: {
                switch destination {
                case .none: return nil
                case .some(.none): return .topLevel
                case .some(.some(let id)): return .node(id)
                }
            },
            set: { choice in
                switch choice {
                case .none: destination = nil
                case .topLevel: destination = .some(nil)
                case .node(let id): destination = .some(id)
                }
            }
        )
    }
}

// MARK: - Helpers

/// Titles may hold new lines; menus, headings and prompts show one line.
func oneLine(_ title: String) -> String {
    title.replacingOccurrences(of: "\n", with: " ")
}
