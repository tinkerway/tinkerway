import SwiftUI
import TinkerwayMacCore
import TinkerwayVault

/// An outline edit that needs a prompt, confirmation or sheet first.
enum NodeRequest {
    case create(under: NodeID?)
    case rename(NodeID)
    case move(NodeID)
    case delete(NodeID)
}

private enum TitlePrompt: Identifiable, Equatable {
    case create(under: NodeID?)
    case rename(NodeID)

    var id: String {
        switch self {
        case .create(let parentID): return "create-\(parentID?.rawValue ?? "-")"
        case .rename(let nodeID): return "rename-\(nodeID.rawValue)"
        }
    }
}

private struct MoveRequest: Identifiable {
    let id: NodeID
}

struct MainView: View {
    @Bindable var model: VaultModel
    var onOpenQuickCapture: () -> Void
    @State private var composeHeight: CGFloat = 28
    @State private var composeFocusToken: Int = 1
    @State private var titlePrompt: TitlePrompt?
    @State private var titleDraft = ""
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
        .frame(minWidth: 760, minHeight: 520)
    }

    // MARK: - Unlocked workspace

    private var unlockedWorkspace: some View {
        HSplitView {
            leftWorkspacePane
                .frame(minWidth: 420, idealWidth: 500)

            DetailPaneView(model: model, onRequest: handle)
                .frame(minWidth: 300, idealWidth: 360)
        }
        .background(reorderShortcuts)
        .sheet(item: $titlePrompt) { _ in
            TitlePromptSheet(
                heading: titlePromptHeading,
                message: titlePromptMessage,
                confirmLabel: titlePromptConfirmLabel,
                title: $titleDraft,
                onCommit: {
                    commitTitlePrompt()
                    titlePrompt = nil
                },
                onCancel: { titlePrompt = nil }
            )
        }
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
        case .create(let parentID):
            titleDraft = ""
            titlePrompt = .create(under: parentID)
        case .rename(let nodeID):
            titleDraft = nodeTitle(nodeID) ?? ""
            titlePrompt = .rename(nodeID)
        case .move(let nodeID):
            moveRequest = MoveRequest(id: nodeID)
        case .delete(let nodeID):
            pendingDeleteID = nodeID
        }
    }

    private func commitTitlePrompt() {
        switch titlePrompt {
        case .create(let parentID):
            _ = model.createNode(title: titleDraft, under: parentID)
        case .rename(let nodeID):
            _ = model.rename(nodeID: nodeID, to: titleDraft)
        case nil:
            break
        }
    }

    private func nodeTitle(_ id: NodeID) -> String? {
        model.treeNode(id)?.title
    }

    private var titlePromptHeading: String {
        switch titlePrompt {
        case .create(nil): return "New project"
        case .create(.some): return "New node"
        case .rename: return "Rename"
        case nil: return ""
        }
    }

    private var titlePromptConfirmLabel: String {
        if case .rename = titlePrompt { return "Rename" }
        return "Create"
    }

    private var titlePromptMessage: String {
        switch titlePrompt {
        case .create(nil):
            return "A project sits at the top of your outline. Capture thoughts into it later."
        case .create(.some(let parentID)):
            return "Inside “\(oneLine(nodeTitle(parentID) ?? ""))”."
        case .rename(let nodeID):
            return model.treeNode(nodeID)?.sourceNoteID != nil
                ? "Only the node title changes. The original capture keeps its words."
                : ""
        case nil:
            return ""
        }
    }

    private var deleteHeading: String {
        guard let id = pendingDeleteID else { return "" }
        return "Delete “\(oneLine(nodeTitle(id) ?? ""))”?"
    }

    private var deleteMessage: String {
        guard let id = pendingDeleteID, let node = model.treeNode(id) else { return "" }
        var parts: [String] = []
        if !node.children.isEmpty {
            parts.append(node.children.count == 1
                ? "Its child moves up into its place."
                : "Its \(node.children.count) children move up into its place.")
        }
        if node.sourceNoteID != nil {
            parts.append("The original capture stays in Stream as Queued.")
        }
        return parts.joined(separator: " ")
    }

    /// ⌥⌘↑ / ⌥⌘↓ reorder the selected node among its siblings.
    private var reorderShortcuts: some View {
        Group {
            Button("Move up") {
                if case .node(let id) = model.selection { _ = model.moveUp(nodeID: id) }
            }
            .keyboardShortcut(.upArrow, modifiers: [.command, .option])
            Button("Move down") {
                if case .node(let id) = model.selection { _ = model.moveDown(nodeID: id) }
            }
            .keyboardShortcut(.downArrow, modifiers: [.command, .option])
        }
        .frame(width: 0, height: 0)
        .opacity(0)
        .accessibilityHidden(true)
    }

    private var leftWorkspacePane: some View {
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

            Group {
                switch model.selectedLayer {
                case .stream:
                    StreamListView(model: model)
                case .tree:
                    TreeOutlineView(
                        model: model,
                        onAimCompose: { parentID in
                            model.aimCompose(at: parentID)
                            composeFocusToken += 1
                        },
                        onRequest: handle
                    )
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            composeDock
        }
        .background(Theme.canvasBackground)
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

            HStack(spacing: 4) {
                layerTabButton(.tree, badgeCount: 0)
                layerTabButton(.stream, badgeCount: model.queuedCount)
            }
            .padding(3)
            .background(Theme.cardSurface, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .stroke(Theme.horizon.opacity(0.7), lineWidth: 1)
            )

            AgentStatusButton()

            Button(action: onOpenQuickCapture) {
                HStack(spacing: 5) {
                    Image(systemName: "bolt.fill")
                        .font(.system(size: 10))
                    Text(model.quickCaptureShortcut.displayString)
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                }
                .foregroundStyle(Theme.slate)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(Theme.cardSurface, in: Capsule())
                .overlay(Capsule().stroke(Theme.horizon.opacity(0.7), lineWidth: 1))
            }
            .buttonStyle(.plain)
            .help("Open Quick Capture (\(model.quickCaptureShortcut.displayString))")
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
    }

    private func layerTabButton(_ layer: WorkspaceLayer, badgeCount: Int) -> some View {
        let isSelected = model.selectedLayer == layer
        return Button {
            model.selectedLayer = layer
        } label: {
            HStack(spacing: 6) {
                Text(layer.title)
                    .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                if badgeCount > 0 {
                    Text("\(badgeCount)")
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(
                            isSelected ? Theme.accent.opacity(0.18) : Theme.queuedBadgeBg,
                            in: Capsule()
                        )
                        .foregroundStyle(isSelected ? Theme.accent : Theme.queuedBadgeFg)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(
                isSelected ? Theme.canvasBackground : Color.clear,
                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
            )
            .foregroundStyle(isSelected ? Theme.ink : Theme.slate)
        }
        .buttonStyle(.plain)
    }

    private var composeDock: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let aimedTitle = model.aimedParentTitle {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.turn.down.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.accent)
                    Text("Add under")
                        .font(.caption)
                        .foregroundStyle(Theme.muted)
                    Text(aimedTitle.replacingOccurrences(of: "\n", with: " "))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(Theme.ink)
                        .lineLimit(1)
                    Spacer()
                    Button {
                        model.cancelAim()
                    } label: {
                        HStack(spacing: 3) {
                            Text("Esc")
                                .font(.caption2)
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 12))
                        }
                        .foregroundStyle(Theme.muted)
                    }
                    .buttonStyle(.plain)
                    .help("Cancel adding under this node (Esc)")
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Theme.organizedBadgeBg.opacity(0.65), in: RoundedRectangle(cornerRadius: 8))
            }

            HStack(alignment: .bottom, spacing: 10) {
                ComposeTextView(
                    text: $model.composeText,
                    measuredHeight: $composeHeight,
                    placeholder: model.aimedParentTitle.map { "Add to \(oneLine($0))…" }
                        ?? "Capture a thought to Stream…",
                    focusToken: composeFocusToken,
                    onSubmit: {
                        _ = model.submitCompose()
                    },
                    onEscape: {
                        if model.aimedParentID != nil {
                            model.cancelAim()
                        }
                    }
                )
                .frame(height: composeHeight)

                Button {
                    _ = model.submitCompose()
                } label: {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 28, height: 28)
                        .background(
                            canSubmitCompose ? Theme.accent : Theme.muted.opacity(0.4),
                            in: Circle()
                        )
                }
                .buttonStyle(.plain)
                .disabled(!canSubmitCompose)
                .help("Send (Enter)")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(Theme.cardSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(Theme.horizon, lineWidth: 1)
            )

            HStack {
                Text("Enter to send · Shift+Enter for new line")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.muted)
                Spacer()
                if model.aimedParentID != nil {
                    Text("Esc cancels Add under")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.muted)
                }
            }
            .padding(.horizontal, 4)
        }
        .padding(.horizontal, 18)
        .padding(.top, 10)
        .padding(.bottom, 14)
        .background(Theme.canvasBackground)
    }

    private var canSubmitCompose: Bool {
        !model.composeText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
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

// MARK: - Stream list

private struct StreamListView: View {
    @Bindable var model: VaultModel

    var body: some View {
        if model.streamItems.isEmpty {
            VStack(spacing: 10) {
                Image(systemName: "text.bubble")
                    .font(.system(size: 28))
                    .foregroundStyle(Theme.muted)
                Text("Capture a thought.")
                    .font(.headline)
                    .foregroundStyle(Theme.ink)
                Text("Every capture stays sealed in this stream, even after you organize it into the tree.")
                    .font(.subheadline)
                    .foregroundStyle(Theme.muted)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 320)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(24)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(model.streamItems, id: \.id) { item in
                            StreamRowView(item: item, model: model)
                                .id(item.id)
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 14)
                }
                .onChange(of: model.streamItems.count) { _, _ in
                    if let last = model.streamItems.last {
                        withAnimation(.easeOut(duration: 0.2)) {
                            proxy.scrollTo(last.id, anchor: .bottom)
                        }
                    }
                }
            }
        }
    }
}

private struct StreamRowView: View {
    let item: StreamItem
    @Bindable var model: VaultModel
    @State private var isHovered = false

    private var isSelected: Bool {
        if case .note(let id) = model.selection {
            return id == item.id
        }
        return false
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                statusBadge
                Spacer()
                Text(TimestampFormatter.string(from: item.capturedAt))
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.muted)
            }

            if item.isReadable {
                Text(item.rawText.trimmingCharacters(in: .whitespacesAndNewlines))
                    .font(.system(size: 13.5))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(3)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Text("Unreadable note (\(item.id.rawValue.prefix(8))…)")
                    .font(.system(size: 13, design: .monospaced))
                    .foregroundStyle(.orange)
            }

            HStack(spacing: 8) {
                switch item.status {
                case .queued:
                    Button("Convert") {
                        _ = model.convert(noteID: item.id)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.accent)
                    .controlSize(.small)

                    Button("Original") {
                        model.openOriginal(noteID: item.id)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                case .organized(let nodeID, let title):
                    Text(title.replacingOccurrences(of: "\n", with: " "))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(Theme.slate)
                        .lineLimit(1)

                    Spacer()

                    Button("Original") {
                        model.openOriginal(noteID: item.id)
                    }
                    .buttonStyle(.borderless)
                    .font(.caption)
                    .foregroundStyle(Theme.slate)

                    Button("Show in outline") {
                        model.showInTree(nodeID: nodeID)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
        }
        .padding(13)
        .background(
            Theme.cardSurface,
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(
                    isSelected ? Theme.accent : (isHovered ? Theme.slate.opacity(0.45) : Theme.horizon.opacity(0.7)),
                    lineWidth: isSelected ? 1.5 : 1
                )
        )
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .onTapGesture {
            switch item.status {
            case .queued:
                model.openOriginal(noteID: item.id)
            case .organized(let nodeID, _):
                model.showInTree(nodeID: nodeID)
            }
        }
    }

    @ViewBuilder
    private var statusBadge: some View {
        switch item.status {
        case .queued:
            Text("Queued")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(Theme.queuedBadgeFg)
                .padding(.horizontal, 8)
                .padding(.vertical, 2.5)
                .background(Theme.queuedBadgeBg, in: Capsule())
        case .organized:
            Text("Organized")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(Theme.accent)
                .padding(.horizontal, 8)
                .padding(.vertical, 2.5)
                .background(Theme.organizedBadgeBg, in: Capsule())
        }
    }
}

// MARK: - Tree outline

private struct TreeOutlineView: View {
    @Bindable var model: VaultModel
    var onAimCompose: (NodeID) -> Void
    var onRequest: (NodeRequest) -> Void

    var body: some View {
        let rows = model.visibleTreeRows
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                if model.queuedCount > 0 {
                    Text("\(model.queuedCount) queued \(model.queuedCount == 1 ? "capture" : "captures") in Stream")
                        .font(.caption)
                        .foregroundStyle(Theme.slate)
                    Button("Open Stream") {
                        model.selectedLayer = .stream
                    }
                    .buttonStyle(.link)
                    .font(.caption.weight(.medium))
                }
                Spacer()
                Button {
                    onRequest(.create(under: nil))
                } label: {
                    Label("New project", systemImage: "plus")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Create a project at the top of the outline")
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 8)
            .background(Theme.cardSurface.opacity(0.65))
            Divider().overlay(Theme.horizon.opacity(0.6))

            if rows.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "folder.badge.plus")
                        .font(.system(size: 28))
                        .foregroundStyle(Theme.muted)
                    Text("Start with a project.")
                        .font(.headline)
                        .foregroundStyle(Theme.ink)
                    Text("Projects and areas sit at the top of your outline. Capture thoughts straight into them, or convert captures from Stream.")
                        .font(.subheadline)
                        .foregroundStyle(Theme.muted)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 340)
                    Button("New project") {
                        onRequest(.create(under: nil))
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.accent)
                    .padding(.top, 4)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(24)
            } else {
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(rows) { row in
                            TreeRowView(
                                row: row,
                                model: model,
                                onAimCompose: { onAimCompose(row.id) },
                                onRequest: onRequest
                            )
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                }
            }
        }
    }
}

private struct TreeRowView: View {
    let row: VisibleTreeRow
    @Bindable var model: VaultModel
    var onAimCompose: () -> Void
    var onRequest: (NodeRequest) -> Void
    @State private var isHovered = false

    private var isQuickCaptureTarget: Bool {
        model.quickCaptureTargetID == row.id
    }

    private var isSelected: Bool {
        if case .node(let id) = model.selection {
            return id == row.id
        }
        return false
    }

    private var isAimed: Bool {
        model.aimedParentID == row.id
    }

    var body: some View {
        HStack(spacing: 6) {
            // Disclosure triangle
            if row.hasChildren {
                Button {
                    model.toggleCollapse(nodeID: row.id)
                } label: {
                    Image(systemName: row.isCollapsed ? "chevron.right" : "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Theme.slate)
                        .frame(width: 18, height: 18)
                }
                .buttonStyle(.plain)
                .help(row.isCollapsed ? "Expand children" : "Collapse children")
            } else {
                Circle()
                    .fill(Theme.muted.opacity(0.45))
                    .frame(width: 4.5, height: 4.5)
                    .frame(width: 18, height: 18)
            }

            Text(row.title)
                .font(.system(size: 13.5, weight: isSelected || row.depth == 0 ? .semibold : .regular))
                .foregroundStyle(Theme.ink)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)

            AgentSharedBadge(nodeID: row.id)

            if isQuickCaptureTarget {
                Image(systemName: "bolt.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.accent)
                    .help("Quick Capture files new thoughts here")
            }

            if row.isCollapsed && row.childCount > 0 {
                Text("\(row.childCount)")
                    .font(.system(size: 10, weight: .medium, design: .rounded))
                    .foregroundStyle(Theme.muted)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1.5)
                    .background(Theme.horizon.opacity(0.45), in: Capsule())
            }

            // Action controls: Add under, Indent, Outdent
            HStack(spacing: 3) {
                rowIconButton(
                    systemName: "plus",
                    help: "Add under this node",
                    enabled: true,
                    highlighted: isAimed,
                    action: onAimCompose
                )
                rowIconButton(
                    systemName: "arrow.right",
                    help: "Indent under previous sibling",
                    enabled: row.canIndent,
                    action: { _ = model.indent(nodeID: row.id) }
                )
                rowIconButton(
                    systemName: "arrow.left",
                    help: "Outdent to parent level",
                    enabled: row.canOutdent,
                    action: { _ = model.outdent(nodeID: row.id) }
                )
                Menu {
                    nodeMenuItems
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Theme.slate)
                        .frame(width: 22, height: 22)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("More actions")
            }
            .opacity(isHovered || isSelected || isAimed ? 1 : 0.35)
        }
        .padding(.leading, CGFloat(row.depth) * 20 + 8)
        .padding(.trailing, 8)
        .padding(.vertical, 7)
        .background(
            isSelected
                ? Theme.organizedBadgeBg.opacity(0.75)
                : (isHovered ? Theme.cardSurface : Color.clear),
            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(isAimed ? Theme.accent : Color.clear, lineWidth: 1.2)
        )
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .onTapGesture {
            model.openNodeDetail(nodeID: row.id)
        }
        .contextMenu { nodeMenuItems }
    }

    @ViewBuilder
    private var nodeMenuItems: some View {
        Button("Rename…") { onRequest(.rename(row.id)) }
        Button("New Node Inside…") { onRequest(.create(under: row.id)) }
        Button("Capture Here") { onAimCompose() }
        Divider()
        Button("Move Up") { _ = model.moveUp(nodeID: row.id) }
            .disabled(!row.canMoveUp)
        Button("Move Down") { _ = model.moveDown(nodeID: row.id) }
            .disabled(!row.canMoveDown)
        Button("Move To…") { onRequest(.move(row.id)) }
        Divider()
        if isQuickCaptureTarget {
            Button("Quick Capture to Stream") { model.quickCaptureTargetID = nil }
        } else {
            Button("Quick Capture Here") { model.quickCaptureTargetID = row.id }
        }
        AgentShareMenuItem(nodeID: row.id)
        Divider()
        Button("Delete…", role: .destructive) { onRequest(.delete(row.id)) }
    }

    private func rowIconButton(
        systemName: String,
        help: String,
        enabled: Bool,
        highlighted: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(
                    highlighted ? .white : (enabled ? Theme.slate : Theme.muted.opacity(0.35))
                )
                .frame(width: 22, height: 22)
                .background(
                    highlighted ? Theme.accent : Color.clear,
                    in: RoundedRectangle(cornerRadius: 5, style: .continuous)
                )
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .help(help)
    }
}

// MARK: - Read-only Detail pane

private struct DetailPaneView: View {
    @Bindable var model: VaultModel
    var onRequest: (NodeRequest) -> Void

    var body: some View {
        Group {
            if let detail = model.selectedDetail {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        if detail.breadcrumb.count > 1 {
                            Text(detail.breadcrumb.dropLast().map { $0.replacingOccurrences(of: "\n", with: " ") }.joined(separator: " › "))
                                .font(.caption)
                                .foregroundStyle(Theme.muted)
                        }

                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 8) {
                                if let subtitle = detail.subtitle {
                                    Text(subtitle)
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(Theme.accent)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 2.5)
                                        .background(Theme.organizedBadgeBg, in: Capsule())
                                }
                                Spacer()
                                Text(TimestampFormatter.string(from: detail.capturedAt))
                                    .font(.caption)
                                    .foregroundStyle(Theme.muted)
                            }

                            Text(detail.heading)
                                .font(.title3.weight(.semibold))
                                .foregroundStyle(Theme.ink)
                                .textSelection(.enabled)
                        }

                        HStack(spacing: 10) {
                            if let nodeID = detail.nodeID, model.selectedLayer != .tree {
                                Button("Show in outline") {
                                    model.showInTree(nodeID: nodeID)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            } else if detail.nodeID == nil, let noteID = detail.noteID {
                                Button("Convert to node") {
                                    if let newID = model.convert(noteID: noteID) {
                                        model.openNodeDetail(nodeID: newID)
                                    }
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(Theme.accent)
                                .controlSize(.small)
                            }

                            if let nodeID = detail.nodeID {
                                Button("Rename…") { onRequest(.rename(nodeID)) }
                                    .controlSize(.small)
                                Button("Move To…") { onRequest(.move(nodeID)) }
                                    .controlSize(.small)
                                Spacer()
                                Button("Delete…", role: .destructive) { onRequest(.delete(nodeID)) }
                                    .controlSize(.small)
                            }
                        }

                        Divider().overlay(Theme.horizon)

                        if detail.noteID != nil {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("ORIGINAL CAPTURE")
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .tracking(0.6)
                                    .foregroundStyle(Theme.muted)

                                if detail.isReadable {
                                    Text(detail.rawText)
                                        .font(.system(size: 14))
                                        .foregroundStyle(Theme.ink)
                                        .lineSpacing(4)
                                        .textSelection(.enabled)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .padding(14)
                                        .background(
                                            Theme.cardSurface,
                                            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        )
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                                .stroke(Theme.horizon.opacity(0.65), lineWidth: 1)
                                        )
                                } else {
                                    Text("This capture could not be decrypted or read.")
                                        .font(.callout)
                                        .foregroundStyle(.orange)
                                }
                            }
                        } else {
                            Text("Created directly in the outline (no source capture).")
                                .font(.callout)
                                .foregroundStyle(Theme.muted)
                        }

                        if let nodeID = detail.nodeID {
                            AgentShareSection(nodeID: nodeID)
                        }
                    }
                    .padding(20)
                }
            } else {
                VStack(spacing: 10) {
                    Image(systemName: "doc.text.magnifyingglass")
                        .font(.system(size: 28))
                        .foregroundStyle(Theme.muted)
                    Text("Nothing selected")
                        .font(.headline)
                        .foregroundStyle(Theme.ink)
                    Text("Select a node in the outline or a capture in Stream to see its details and original words.")
                        .font(.subheadline)
                        .foregroundStyle(Theme.muted)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 240)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(24)
            }
        }
        .background(Theme.detailSurface)
    }
}

// MARK: - Title prompt

/// Asks for a node title (new project, new node, rename). Return confirms,
/// Esc cancels, and an empty title cannot be confirmed.
private struct TitlePromptSheet: View {
    let heading: String
    let message: String
    let confirmLabel: String
    @Binding var title: String
    var onCommit: () -> Void
    var onCancel: () -> Void
    @FocusState private var isFocused: Bool

    private var canCommit: Bool {
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(heading)
                .font(.headline)
                .foregroundStyle(Theme.ink)
            if !message.isEmpty {
                Text(message)
                    .font(.callout)
                    .foregroundStyle(Theme.slate)
                    .fixedSize(horizontal: false, vertical: true)
            }
            TextField("Title", text: $title)
                .textFieldStyle(.roundedBorder)
                .focused($isFocused)
                .onSubmit { if canCommit { onCommit() } }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel, action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button(confirmLabel, action: onCommit)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canCommit)
            }
        }
        .padding(18)
        .frame(width: 380)
        .onAppear { isFocused = true }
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
