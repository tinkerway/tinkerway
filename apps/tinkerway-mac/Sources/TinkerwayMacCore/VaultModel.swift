import Foundation
import Observation
import TinkerwayVault
import TinkerwayVaultKeychain

/// A new, still empty outline row the user is typing into. It becomes a node
/// once it has a title; leaving it empty discards it. Each draft has its own
/// row ID so late edits from an earlier draft's text field are ignored.
public struct OutlineDraft: Equatable, Sendable {
    public let id: NodeID
    public var parentID: NodeID?
    /// Position among `parentID`'s children (or the roots).
    public var index: Int

    init(parentID: NodeID?, index: Int) {
        self.id = NodeID(UUID().uuidString.replacingOccurrences(of: "-", with: ""))!
        self.parentID = parentID
        self.index = index
    }
}

/// One flattened row of the outline for SwiftUI rendering.
public struct VisibleTreeRow: Identifiable, Equatable, Sendable {
    public let id: NodeID
    /// True for the empty row being typed into (see `OutlineDraft`).
    public let isDraft: Bool
    public let title: String
    public let depth: Int
    public let childCount: Int
    public let hasChildren: Bool
    public let isCollapsed: Bool
    public let sourceNoteID: NoteID?
    public let previousSiblingID: NodeID?
    public let parentID: NodeID?
    public let grandparentID: NodeID?
    public let siblingIndex: Int
    public let siblingCount: Int

    public var canMoveUp: Bool { siblingIndex > 0 }
    public var canMoveDown: Bool { siblingIndex < siblingCount - 1 }
}

/// A node offered in a picker (Move to), in
/// outline order with its depth for indentation.
public struct NodeChoice: Identifiable, Equatable, Sendable {
    public let id: NodeID
    public let title: String
    public let depth: Int
}

/// Minimal vault interface consumed by `VaultModel`.
/// `TinkerwayVault.Vault` conforms directly; tests can supply an in-memory double
/// without touching the macOS login Keychain.
public protocol VaultBacking: AnyObject {
    func stream() -> [StreamItem]
    func forest() throws -> [TreeNode]
    func source(of nodeID: NodeID) throws -> Note?
    @discardableResult func createNode(title: String, under parentID: NodeID?) throws -> NodeID
    func moveNode(_ nodeID: NodeID, to parent: NodeID?, at index: Int) throws
    func renameNode(_ nodeID: NodeID, to title: String) throws
    func deleteNode(_ nodeID: NodeID) throws
}

extension Vault: VaultBacking {}

/// Main app state over `TinkerwayVault`.
///
/// The master key never enters this type: it opens the vault via
/// `Vault.unlock(at:)` and reads/writes only plain note and node values.
@Observable
@MainActor
public final class VaultModel {
    public enum LoadState: Equatable {
        case unlocked
        case failed(String)
    }

    public private(set) var loadState: LoadState = .failed("Not unlocked yet.")
    public private(set) var vaultRoot: URL
    public private(set) var streamItems: [StreamItem] = []
    public private(set) var forest: [TreeNode] = []
    public private(set) var collapsedIDs: Set<NodeID> = []

    /// The row being edited (a node or the draft). The outline puts the
    /// typing cursor here whenever `focusRequest` changes.
    public private(set) var selectedID: NodeID?
    public private(set) var focusRequest: Int = 0
    public private(set) var draft: OutlineDraft?
    /// The node the outline is zoomed into: it heads the page and its
    /// children are the outline's top rows. Nil shows the whole outline.
    public private(set) var zoomID: NodeID?
    public var lastActionError: String?

    private var vault: (any VaultBacking)?
    private let opener: (URL) throws -> any VaultBacking

    /// Production initializer: unlocks `root` (or `TINKERWAY_VAULT_ROOT` if set,
    /// else `VaultLocation.defaultRoot`) using the OS Keychain.
    public convenience init(vaultRoot: URL? = nil) {
        self.init(
            vaultRoot: vaultRoot ?? Self.resolvedDefaultVaultRoot(),
            opener: { try Vault.unlock(at: $0) }
        )
    }

    /// Testable initializer that accepts an explicit opener closure (e.g. an
    /// in-memory or pre-opened vault with no Keychain interaction).
    public init(
        vaultRoot: URL,
        opener: @escaping (URL) throws -> any VaultBacking
    ) {
        self.vaultRoot = vaultRoot
        self.opener = opener
        unlock()
    }

    public static func resolvedDefaultVaultRoot() -> URL {
        if let override = ProcessInfo.processInfo.environment["TINKERWAY_VAULT_ROOT"],
           !override.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return URL(fileURLWithPath: (override as NSString).expandingTildeInPath, isDirectory: true)
        }
        return VaultLocation.defaultRoot
    }

    // MARK: - Unlock & refresh

    public func unlock() {
        do {
            let opened = try opener(vaultRoot)
            self.vault = opened
            self.loadState = .unlocked
            self.lastActionError = nil
            reload()
        } catch {
            self.vault = nil
            self.streamItems = []
            self.forest = []
            self.loadState = .failed(String(describing: error))
        }
    }

    public func reload() {
        guard let vault else { return }
        streamItems = vault.stream()
        let zoomTrail = zoomID.flatMap { id in ancestorIDs(of: id, in: forest).map { $0 + [id] } } ?? []
        do {
            forest = try vault.forest()
        } catch {
            lastActionError = String(describing: error)
        }
        // Forget references to nodes that no longer exist (deleted). A zoom
        // into a deleted node falls back to its closest remaining parent.
        if let id = zoomID, findNode(id, in: forest) == nil {
            zoomID = zoomTrail.last { findNode($0, in: forest) != nil }
        }
        if let parent = draft?.parentID, findNode(parent, in: forest) == nil { draft = nil }
        if let id = selectedID, id != draft?.id, findNode(id, in: forest) == nil { selectedID = nil }
    }

    // MARK: - Derived state

    public var isUnlocked: Bool {
        loadState == .unlocked
    }

    /// The node `id` with its children, wherever it sits in the outline.
    public func treeNode(_ id: NodeID) -> TreeNode? {
        findNode(id, in: forest)
    }

    /// Parents `nodeID` can move under: every node outside its own subtree.
    public func moveDestinations(for nodeID: NodeID) -> [NodeChoice] {
        var choices: [NodeChoice] = []
        appendChoices(from: forest, depth: 0, excluding: nodeID, into: &choices)
        return choices
    }

    /// The outline as shown: expanded nodes in order, plus the draft row.
    /// When zoomed, the zoomed node's children are the top rows.
    public var visibleTreeRows: [VisibleTreeRow] {
        var rows: [VisibleTreeRow] = []
        appendRows(from: children(of: zoomID), depth: 0, parentID: zoomID,
                   grandparentID: zoomID.flatMap { treeNode($0)?.parentID }, into: &rows)
        return rows
    }

    /// The zoomed node's parents, top first, for the breadcrumb.
    public var zoomPath: [TreeNode] {
        guard let zoomID, let trail = ancestorIDs(of: zoomID, in: forest) else { return [] }
        return trail.compactMap(treeNode)
    }

    // MARK: - Zoom

    /// Make `nodeID` the page: its children become the outline. The cursor
    /// goes to its first child, or to a new empty row when it has none.
    public func zoom(into nodeID: NodeID) {
        guard let node = treeNode(nodeID) else { return }
        draft = nil
        zoomID = nodeID
        if let first = node.children.first {
            focus(first.id)
        } else {
            startDraft(under: nodeID, at: 0)
        }
    }

    /// Zoom out one level, with the cursor on the node just left.
    public func zoomOut() {
        guard let zoomID else { return }
        draft = nil
        self.zoomID = treeNode(zoomID)?.parentID
        focus(zoomID)
    }

    /// Show the whole outline (the breadcrumb's first item).
    public func zoomToTop() {
        guard let zoomID else { return }
        draft = nil
        self.zoomID = nil
        reveal(nodeID: zoomID)
    }

    /// Return in the zoomed node's title: save it and open a first child.
    public func insertFirstChild(title: String) {
        guard let zoomID else { return }
        commitTitle(zoomID, title)
        startDraft(under: zoomID, at: 0)
    }

    /// The sealed capture behind a node made from a capture, when its words
    /// say more than the node's title. Captures never change.
    public func capturedText(for nodeID: NodeID) -> String? {
        guard let item = streamItems.first(where: { $0.nodeID == nodeID }), item.isReadable else { return nil }
        let text = item.rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text != treeNode(nodeID)?.title else { return nil }
        return text
    }

    // MARK: - Inline editing

    /// Open an empty row at `index` among `parentID`'s children (the top level
    /// when nil) with the cursor in it.
    public func startDraft(under parentID: NodeID?, at index: Int) {
        if let parentID { collapsedIDs.remove(parentID) }
        let next = OutlineDraft(parentID: parentID, index: index)
        draft = next
        focus(next.id)
    }

    /// Open an empty row at the end of the outline's top level (the zoomed
    /// node's children when zoomed).
    public func startProject() {
        startDraft(under: zoomID, at: children(of: zoomID).count)
    }

    /// The cursor entered row `id` (a click, or `focusRequest`). An empty
    /// draft elsewhere goes away.
    public func beginEditing(_ id: NodeID) {
        if let draft, draft.id != id { self.draft = nil }
        selectedID = id
    }

    /// Save what was typed into row `id`: rename a node, or turn a draft with
    /// text into a node in its place. Returns the row's node ID afterwards,
    /// or nil for an empty draft or a row that no longer exists.
    @discardableResult
    public func commitTitle(_ id: NodeID, _ text: String) -> NodeID? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let draft, draft.id == id {
            guard !trimmed.isEmpty, let vault else { return nil }
            do {
                let nodeID = try vault.createNode(title: trimmed, under: draft.parentID)
                try vault.moveNode(nodeID, to: draft.parentID, at: draft.index)
                self.draft = nil
                lastActionError = nil
                reload()
                if selectedID == id { selectedID = nodeID }
                return nodeID
            } catch {
                lastActionError = String(describing: error)
                return nil
            }
        }
        guard let node = treeNode(id) else { return nil }
        if !trimmed.isEmpty, trimmed != node.title {
            rename(nodeID: id, to: trimmed)
        }
        return id
    }

    /// Enter in row `id`: save it and open a new row below it, as its first
    /// child when its children are showing, else as its next sibling.
    public func insertRow(after id: NodeID, text: String) {
        guard let nodeID = commitTitle(id, text),
              let row = visibleTreeRows.first(where: { $0.id == nodeID }) else { return }
        if row.hasChildren, !row.isCollapsed {
            startDraft(under: nodeID, at: 0)
        } else {
            startDraft(under: row.parentID, at: row.siblingIndex + 1)
        }
    }

    /// Tab in row `id`: save it and nest it under the row above at its level.
    public func indentRow(_ id: NodeID, text: String) {
        if var next = draft, next.id == id {
            let siblings = children(of: next.parentID)
            guard next.index > 0, next.index <= siblings.count else { return }
            let previous = siblings[next.index - 1]
            collapsedIDs.remove(previous.id)
            next.parentID = previous.id
            next.index = previous.children.count
            draft = next
            focus(id)
            return
        }
        guard let nodeID = commitTitle(id, text) else { return }
        indent(nodeID: nodeID)
    }

    /// Shift-Tab in row `id`: save it and move it out to just after its parent.
    public func outdentRow(_ id: NodeID, text: String) {
        if var next = draft, next.id == id {
            guard let parentID = next.parentID, parentID != zoomID,
                  let parent = visibleTreeRows.first(where: { $0.id == parentID }) else { return }
            next.parentID = parent.parentID
            next.index = parent.siblingIndex + 1
            draft = next
            focus(id)
            return
        }
        guard let nodeID = commitTitle(id, text) else { return }
        outdent(nodeID: nodeID)
    }

    /// ↑ or ↓ in row `id`: save it and put the cursor in the row above or
    /// below. Leaving an empty draft drops it.
    public func moveCursor(from id: NodeID, text: String, by offset: Int) {
        let isEmptyDraft = draft?.id == id && text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let fromID = isEmptyDraft ? id : commitTitle(id, text)
        let rows = visibleTreeRows
        guard let fromID, let index = rows.firstIndex(where: { $0.id == fromID }),
              rows.indices.contains(index + offset) else { return }
        if isEmptyDraft { draft = nil }
        focus(rows[index + offset].id)
    }

    /// ⌫ in an empty row: remove it and put the cursor in the row above. A
    /// node with children stays; delete it from its menu instead.
    public func removeEmptyRow(_ id: NodeID) {
        let rows = visibleTreeRows
        guard let index = rows.firstIndex(where: { $0.id == id }) else { return }
        let neighbor = index > 0 ? rows[index - 1].id : (rows.count > 1 ? rows[1].id : nil)
        if draft?.id == id {
            draft = nil
        } else {
            guard treeNode(id)?.children.isEmpty == true, perform({ try $0.deleteNode(id) }) else { return }
        }
        if let neighbor { focus(neighbor) } else { selectedID = nil }
    }

    /// The cursor left row `id` without moving to another row (Esc, or a
    /// click elsewhere): save it, and drop it if it is an empty draft.
    public func endEditing(_ id: NodeID, text: String, deselect: Bool) {
        let nodeID = commitTitle(id, text)
        if draft?.id == id, nodeID == nil, deselect || selectedID != id { draft = nil }
        if deselect, selectedID == id || selectedID == nodeID { selectedID = nil }
    }

    // MARK: - Tree actions

    /// Create a node directly (no capture): a project at the top level when
    /// `parentID` is nil, otherwise the last child of `parentID`.
    @discardableResult
    public func createNode(title: String, under parentID: NodeID? = nil) -> NodeID? {
        guard let vault else { return nil }
        do {
            let nodeID = try vault.createNode(title: title, under: parentID)
            if let parentID { collapsedIDs.remove(parentID) }
            lastActionError = nil
            reload()
            focus(nodeID)
            return nodeID
        } catch VaultError.emptyTitle {
            return nil
        } catch {
            lastActionError = String(describing: error)
            return nil
        }
    }

    @discardableResult
    public func rename(nodeID: NodeID, to title: String) -> Bool {
        perform { try $0.renameNode(nodeID, to: title) }
    }

    /// Delete `nodeID`; its children move up into its place. The cursor moves
    /// to the row above.
    @discardableResult
    public func delete(nodeID: NodeID) -> Bool {
        let rows = visibleTreeRows.filter { !$0.isDraft }
        let index = rows.firstIndex { $0.id == nodeID }
        let neighbor = index.flatMap { $0 > 0 ? rows[$0 - 1].id : nil }
        guard perform({ try $0.deleteNode(nodeID) }) else { return false }
        if let neighbor {
            focus(neighbor)
        } else if let first = visibleTreeRows.first(where: { !$0.isDraft }) {
            focus(first.id)
        }
        return true
    }

    /// Move `nodeID` to the end of `parentID`'s children (top level when nil).
    @discardableResult
    public func move(nodeID: NodeID, to parentID: NodeID?) -> Bool {
        guard perform({ try $0.moveNode(nodeID, to: parentID, at: Int.max) }) else { return false }
        if let parentID { collapsedIDs.remove(parentID) }
        focus(nodeID)
        return true
    }

    @discardableResult
    public func moveUp(nodeID: NodeID) -> Bool {
        guard let row = visibleTreeRows.first(where: { $0.id == nodeID && !$0.isDraft }), row.canMoveUp,
              perform({ try $0.moveNode(nodeID, to: row.parentID, at: row.siblingIndex - 1) }) else { return false }
        focus(nodeID)
        return true
    }

    @discardableResult
    public func moveDown(nodeID: NodeID) -> Bool {
        guard let row = visibleTreeRows.first(where: { $0.id == nodeID && !$0.isDraft }), row.canMoveDown,
              perform({ try $0.moveNode(nodeID, to: row.parentID, at: row.siblingIndex + 1) }) else { return false }
        focus(nodeID)
        return true
    }

    /// Indent `nodeID` to the end of its previous sibling's children.
    @discardableResult
    public func indent(nodeID: NodeID) -> Bool {
        guard let row = visibleTreeRows.first(where: { $0.id == nodeID && !$0.isDraft }),
              let previousID = row.previousSiblingID,
              perform({ try $0.moveNode(nodeID, to: previousID, at: Int.max) }) else { return false }
        collapsedIDs.remove(previousID)
        focus(nodeID)
        return true
    }

    /// Outdent `nodeID` to just after its parent.
    @discardableResult
    public func outdent(nodeID: NodeID) -> Bool {
        let rows = visibleTreeRows
        guard let row = rows.first(where: { $0.id == nodeID && !$0.isDraft }),
              let parentID = row.parentID, parentID != zoomID,
              let parent = rows.first(where: { $0.id == parentID }),
              perform({ try $0.moveNode(nodeID, to: row.grandparentID, at: parent.siblingIndex + 1) }) else {
            return false
        }
        focus(nodeID)
        return true
    }

    public func toggleCollapse(nodeID: NodeID) {
        setCollapsed(nodeID, !collapsedIDs.contains(nodeID))
    }

    /// Hide or show `nodeID`'s children. A draft inside goes away.
    public func setCollapsed(_ nodeID: NodeID, _ collapsed: Bool) {
        guard collapsed else {
            collapsedIDs.remove(nodeID)
            return
        }
        guard treeNode(nodeID)?.children.isEmpty == false else { return }
        collapsedIDs.insert(nodeID)
        if let parentID = draft?.parentID,
           parentID == nodeID || (ancestorIDs(of: parentID, in: forest) ?? []).contains(nodeID) {
            draft = nil
        }
        if let selectedID, selectedID != nodeID,
           (ancestorIDs(of: selectedID, in: forest) ?? []).contains(nodeID) {
            focus(nodeID)
        }
    }

    /// Expand the path to `nodeID` and put the cursor in it, zooming out to
    /// the whole outline when it sits outside the zoomed node.
    public func reveal(nodeID: NodeID) {
        if let zoomID, !(ancestorIDs(of: nodeID, in: forest) ?? []).contains(zoomID) {
            draft = nil
            self.zoomID = nil
        }
        if let ancestorIDs = ancestorIDs(of: nodeID, in: forest) {
            for ancestor in ancestorIDs {
                collapsedIDs.remove(ancestor)
            }
        }
        focus(nodeID)
    }

    private func focus(_ id: NodeID) {
        selectedID = id
        focusRequest += 1
    }

    private func children(of parentID: NodeID?) -> [TreeNode] {
        guard let parentID else { return forest }
        return treeNode(parentID)?.children ?? []
    }

    /// Run a tree edit, reload, and report failures in `lastActionError`.
    private func perform(_ edit: (any VaultBacking) throws -> Void) -> Bool {
        guard let vault else { return false }
        do {
            try edit(vault)
            lastActionError = nil
            reload()
            return true
        } catch VaultError.emptyTitle {
            return false
        } catch {
            lastActionError = String(describing: error)
            return false
        }
    }

    // MARK: - Tree traversal helpers

    private func appendChoices(from nodes: [TreeNode], depth: Int, excluding: NodeID?, into choices: inout [NodeChoice]) {
        for node in nodes where node.id != excluding {
            choices.append(NodeChoice(id: node.id, title: node.title, depth: depth))
            appendChoices(from: node.children, depth: depth + 1, excluding: excluding, into: &choices)
        }
    }

    private func appendRows(
        from nodes: [TreeNode],
        depth: Int,
        parentID: NodeID?,
        grandparentID: NodeID?,
        into rows: inout [VisibleTreeRow]
    ) {
        let draftHere = draft.flatMap { $0.parentID == parentID ? $0 : nil }
        func appendDraft(_ draft: OutlineDraft, at index: Int) {
            rows.append(
                VisibleTreeRow(
                    id: draft.id,
                    isDraft: true,
                    title: "",
                    depth: depth,
                    childCount: 0,
                    hasChildren: false,
                    isCollapsed: false,
                    sourceNoteID: nil,
                    previousSiblingID: index > 0 ? nodes[index - 1].id : nil,
                    parentID: parentID,
                    grandparentID: grandparentID,
                    siblingIndex: index,
                    siblingCount: nodes.count
                )
            )
        }
        for (index, node) in nodes.enumerated() {
            if let draftHere, draftHere.index == index { appendDraft(draftHere, at: index) }
            let prevSibling = index > 0 ? nodes[index - 1].id : nil
            let collapsed = collapsedIDs.contains(node.id)
            rows.append(
                VisibleTreeRow(
                    id: node.id,
                    isDraft: false,
                    title: node.title,
                    depth: depth,
                    childCount: node.children.count,
                    hasChildren: !node.children.isEmpty,
                    isCollapsed: collapsed,
                    sourceNoteID: node.sourceNoteID,
                    previousSiblingID: prevSibling,
                    parentID: parentID,
                    grandparentID: grandparentID,
                    siblingIndex: index,
                    siblingCount: nodes.count
                )
            )
            if !collapsed && (!node.children.isEmpty || draft?.parentID == node.id) {
                appendRows(
                    from: node.children,
                    depth: depth + 1,
                    parentID: node.id,
                    grandparentID: parentID,
                    into: &rows
                )
            }
        }
        if let draftHere, draftHere.index >= nodes.count { appendDraft(draftHere, at: nodes.count) }
    }

    private func findNode(_ id: NodeID, in nodes: [TreeNode]) -> TreeNode? {
        for node in nodes {
            if node.id == id { return node }
            if let found = findNode(id, in: node.children) { return found }
        }
        return nil
    }

    private func ancestorIDs(of target: NodeID, in nodes: [TreeNode], trail: [NodeID] = []) -> [NodeID]? {
        for node in nodes {
            if node.id == target { return trail }
            if let found = ancestorIDs(of: target, in: node.children, trail: trail + [node.id]) {
                return found
            }
        }
        return nil
    }
}
