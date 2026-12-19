import Foundation
import Observation
import TinkerwayVault
import TinkerwayVaultKeychain

/// Which layer is active in the main workspace.
public enum WorkspaceLayer: String, CaseIterable, Identifiable, Sendable {
    case stream
    case tree

    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .stream: return "Stream"
        case .tree: return "Tree"
        }
    }
}

/// What the read-only detail pane is currently showing.
public enum DetailSelection: Equatable, Hashable, Sendable {
    case note(NoteID)
    case node(NodeID)
}

/// Read-only view data for the detail pane.
public struct DetailContent: Equatable, Sendable {
    public let heading: String
    public let subtitle: String?
    public let rawText: String
    public let capturedAt: UInt64
    public let isReadable: Bool
    public let noteID: NoteID?
    public let nodeID: NodeID?
    public let breadcrumb: [String]
}

/// One flattened row of the Tree outline for SwiftUI rendering.
public struct VisibleTreeRow: Identifiable, Equatable, Sendable {
    public let id: NodeID
    public let title: String
    public let depth: Int
    public let childCount: Int
    public let hasChildren: Bool
    public let isCollapsed: Bool
    public let sourceNoteID: NoteID?
    public let previousSiblingID: NodeID?
    public let parentID: NodeID?
    public let grandparentID: NodeID?

    public var canIndent: Bool { previousSiblingID != nil }
    public var canOutdent: Bool { parentID != nil }
}

/// Minimal vault interface consumed by `VaultModel`.
/// `TinkerwayVault.Vault` conforms directly; tests can supply an in-memory double
/// without touching the macOS login Keychain.
public protocol VaultBacking: AnyObject {
    func stream() -> [StreamItem]
    func forest() throws -> [TreeNode]
    func source(of nodeID: NodeID) throws -> Note?
    @discardableResult func capture(_ rawText: String) throws -> NoteID
    @discardableResult func convert(_ noteID: NoteID) throws -> NodeID
    @discardableResult func createNode(title: String, under parentID: NodeID?) throws -> NodeID
    @discardableResult func addUnder(_ parentID: NodeID, rawText: String) throws -> NodeID
    func reparent(_ nodeID: NodeID, to newParent: NodeID?) throws
}

extension Vault: VaultBacking {
    @discardableResult
    public func convert(_ noteID: NoteID) throws -> NodeID {
        try convert(noteID, using: DefaultNoteProcessor())
    }

    @discardableResult
    public func addUnder(_ parentID: NodeID, rawText: String) throws -> NodeID {
        try addUnder(parentID, rawText: rawText, using: DefaultNoteProcessor())
    }
}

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

    public var selectedLayer: WorkspaceLayer = .stream
    public var selection: DetailSelection?
    public var aimedParentID: NodeID?
    public var composeText: String = ""
    public var lastActionError: String?

    public var quickCaptureShortcut: HotKeyShortcut
    public var hotKeyError: String?

    private var vault: (any VaultBacking)?
    private let opener: (URL) throws -> any VaultBacking
    private let shortcutStore: ShortcutStore

    /// Production initializer: unlocks `root` (or `TINKERWAY_VAULT_ROOT` if set,
    /// else `VaultLocation.defaultRoot`) using the OS Keychain.
    public convenience init(
        vaultRoot: URL? = nil,
        shortcutStore: ShortcutStore = ShortcutStore()
    ) {
        let resolvedRoot = vaultRoot ?? Self.resolvedDefaultVaultRoot()
        self.init(
            vaultRoot: resolvedRoot,
            shortcutStore: shortcutStore,
            opener: { try Vault.unlock(at: $0) }
        )
    }

    /// Testable initializer that accepts an explicit opener closure (e.g. an
    /// in-memory or pre-opened vault with no Keychain interaction).
    public init(
        vaultRoot: URL,
        shortcutStore: ShortcutStore = ShortcutStore(),
        opener: @escaping (URL) throws -> any VaultBacking
    ) {
        self.vaultRoot = vaultRoot
        self.shortcutStore = shortcutStore
        self.quickCaptureShortcut = shortcutStore.load()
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
        do {
            forest = try vault.forest()
        } catch {
            lastActionError = String(describing: error)
        }
        if selection == nil, let latest = streamItems.last {
            selection = .note(latest.id)
        }
    }

    // MARK: - Derived state

    public var isUnlocked: Bool {
        loadState == .unlocked
    }

    public var queuedCount: Int {
        streamItems.filter(\.isQueued).count
    }

    public var aimedParentTitle: String? {
        guard let aimedParentID else { return nil }
        return findNode(aimedParentID, in: forest)?.title
    }

    public var visibleTreeRows: [VisibleTreeRow] {
        var rows: [VisibleTreeRow] = []
        appendRows(from: forest, depth: 0, parentID: nil, grandparentID: nil, into: &rows)
        return rows
    }

    public var selectedDetail: DetailContent? {
        guard let selection, let vault else { return nil }
        switch selection {
        case .note(let noteID):
            guard let item = streamItems.first(where: { $0.id == noteID }) else { return nil }
            let breadcrumb: [String]
            if let nodeID = item.nodeID {
                breadcrumb = pathTitles(to: nodeID, in: forest) ?? []
            } else {
                breadcrumb = []
            }
            return DetailContent(
                heading: item.nodeTitle ?? "Original capture",
                subtitle: item.isQueued ? "Queued in Stream" : "Organized",
                rawText: item.rawText,
                capturedAt: item.capturedAt,
                isReadable: item.isReadable,
                noteID: item.id,
                nodeID: item.nodeID,
                breadcrumb: breadcrumb
            )

        case .node(let nodeID):
            guard let treeNode = findNode(nodeID, in: forest) else { return nil }
            let breadcrumb = pathTitles(to: nodeID, in: forest) ?? [treeNode.title]
            guard let sourceNoteID = treeNode.sourceNoteID else {
                return DetailContent(
                    heading: treeNode.title,
                    subtitle: "Outline node",
                    rawText: "",
                    capturedAt: treeNode.node.createdAt,
                    isReadable: true,
                    noteID: nil,
                    nodeID: treeNode.id,
                    breadcrumb: breadcrumb
                )
            }
            let source = try? vault.source(of: nodeID)
            let streamItem = streamItems.first(where: { $0.id == sourceNoteID })
            return DetailContent(
                heading: treeNode.title,
                subtitle: "Derived node",
                rawText: source?.rawText ?? streamItem?.rawText ?? "",
                capturedAt: source?.capturedAt ?? streamItem?.capturedAt ?? treeNode.node.createdAt,
                isReadable: source != nil || (streamItem?.isReadable ?? false),
                noteID: sourceNoteID,
                nodeID: treeNode.id,
                breadcrumb: breadcrumb
            )
        }
    }

    // MARK: - Capture & Stream actions

    /// Seal `rawText` into the vault as a new Queued capture in Stream.
    @discardableResult
    public func capture(_ rawText: String) -> Bool {
        guard let vault else { return false }
        do {
            let noteID = try vault.capture(rawText)
            lastActionError = nil
            reload()
            if selectedLayer == .stream {
                selection = .note(noteID)
            }
            return true
        } catch VaultError.emptyBody {
            return false
        } catch {
            lastActionError = String(describing: error)
            return false
        }
    }

    /// Submit the bottom compose dock: attaches under `aimedParentID` if aimed,
    /// otherwise captures into Stream as Queued.
    @discardableResult
    public func submitCompose() -> Bool {
        let text = composeText
        if let parentID = aimedParentID {
            guard let createdID = addUnder(parentID: parentID, rawText: text) else {
                return false
            }
            composeText = ""
            aimedParentID = nil
            selection = .node(createdID)
            return true
        } else {
            guard capture(text) else { return false }
            composeText = ""
            return true
        }
    }

    /// Convert a queued capture into a root node in Tree.
    @discardableResult
    public func convert(noteID: NoteID) -> NodeID? {
        guard let vault else { return nil }
        do {
            let nodeID = try vault.convert(noteID)
            lastActionError = nil
            reload()
            if selection == .note(noteID) {
                selection = .note(noteID)
            }
            return nodeID
        } catch {
            lastActionError = String(describing: error)
            return nil
        }
    }

    // MARK: - Tree actions

    @discardableResult
    public func addUnder(parentID: NodeID, rawText: String) -> NodeID? {
        guard let vault else { return nil }
        do {
            let newNodeID = try vault.addUnder(parentID, rawText: rawText)
            collapsedIDs.remove(parentID)
            lastActionError = nil
            reload()
            return newNodeID
        } catch VaultError.emptyBody {
            return nil
        } catch {
            lastActionError = String(describing: error)
            return nil
        }
    }

    /// Indent `nodeID` under its previous sibling.
    @discardableResult
    public func indent(nodeID: NodeID) -> Bool {
        guard let vault,
              let row = visibleTreeRows.first(where: { $0.id == nodeID }),
              let prevSiblingID = row.previousSiblingID else {
            return false
        }
        do {
            try vault.reparent(nodeID, to: prevSiblingID)
            collapsedIDs.remove(prevSiblingID)
            lastActionError = nil
            reload()
            selection = .node(nodeID)
            return true
        } catch {
            lastActionError = String(describing: error)
            return false
        }
    }

    /// Outdent `nodeID` up to its parent's level (or root if parent is a root).
    @discardableResult
    public func outdent(nodeID: NodeID) -> Bool {
        guard let vault,
              let row = visibleTreeRows.first(where: { $0.id == nodeID }),
              row.parentID != nil else {
            return false
        }
        do {
            try vault.reparent(nodeID, to: row.grandparentID)
            lastActionError = nil
            reload()
            selection = .node(nodeID)
            return true
        } catch {
            lastActionError = String(describing: error)
            return false
        }
    }

    public func toggleCollapse(nodeID: NodeID) {
        if collapsedIDs.contains(nodeID) {
            collapsedIDs.remove(nodeID)
        } else {
            collapsedIDs.insert(nodeID)
        }
    }

    public func showInTree(nodeID: NodeID) {
        if let ancestorIDs = ancestorIDs(of: nodeID, in: forest) {
            for ancestor in ancestorIDs {
                collapsedIDs.remove(ancestor)
            }
        }
        selectedLayer = .tree
        selection = .node(nodeID)
    }

    public func openOriginal(noteID: NoteID) {
        selection = .note(noteID)
    }

    public func openNodeDetail(nodeID: NodeID) {
        selection = .node(nodeID)
    }

    public func aimCompose(at parentID: NodeID?) {
        aimedParentID = parentID
        if let parentID {
            collapsedIDs.remove(parentID)
        }
    }

    public func cancelAim() {
        aimedParentID = nil
    }

    // MARK: - Shortcut settings

    public func updateQuickCaptureShortcut(_ shortcut: HotKeyShortcut) {
        quickCaptureShortcut = shortcut
        shortcutStore.save(shortcut)
    }

    public func resetQuickCaptureShortcut() {
        quickCaptureShortcut = shortcutStore.reset()
    }

    // MARK: - Tree traversal helpers

    private func appendRows(
        from nodes: [TreeNode],
        depth: Int,
        parentID: NodeID?,
        grandparentID: NodeID?,
        into rows: inout [VisibleTreeRow]
    ) {
        for (index, node) in nodes.enumerated() {
            let prevSibling = index > 0 ? nodes[index - 1].id : nil
            let collapsed = collapsedIDs.contains(node.id)
            rows.append(
                VisibleTreeRow(
                    id: node.id,
                    title: node.title,
                    depth: depth,
                    childCount: node.children.count,
                    hasChildren: !node.children.isEmpty,
                    isCollapsed: collapsed,
                    sourceNoteID: node.sourceNoteID,
                    previousSiblingID: prevSibling,
                    parentID: parentID,
                    grandparentID: grandparentID
                )
            )
            if !collapsed && !node.children.isEmpty {
                appendRows(
                    from: node.children,
                    depth: depth + 1,
                    parentID: node.id,
                    grandparentID: parentID,
                    into: &rows
                )
            }
        }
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

    private func pathTitles(to target: NodeID, in nodes: [TreeNode], trail: [String] = []) -> [String]? {
        for node in nodes {
            let nextTrail = trail + [node.title]
            if node.id == target { return nextTrail }
            if let found = pathTitles(to: target, in: node.children, trail: nextTrail) {
                return found
            }
        }
        return nil
    }
}
