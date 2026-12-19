import Foundation
import TinkerwayMacCore
@testable import TinkerwayVault

/// Deterministic in-memory vault double using real `TinkerwayVault` types and
/// `DefaultNoteProcessor` so `VaultModel` tests run without Keychain access.
final class FakeVault: VaultBacking {
    private var notes: [Note] = []
    private var nodesByID: [NodeID: Node] = [:]
    private var rootIDs: [NodeID] = []
    private var nextTimestamp: UInt64 = 1_700_000_000
    private let processor = DefaultNoteProcessor()

    func stream() -> [StreamItem] {
        notes.map { note in
            let status: StreamStatus
            if let node = nodesByID.values.first(where: { $0.sourceNoteID == note.id }) {
                status = .organized(nodeID: node.id, title: node.title)
            } else {
                status = .queued
            }
            return StreamItem(
                id: note.id,
                rawText: note.rawText,
                capturedAt: note.capturedAt,
                status: status,
                isReadable: true
            )
        }
    }

    func forest() throws -> [TreeNode] {
        func build(_ id: NodeID) -> TreeNode {
            let node = nodesByID[id]!
            return TreeNode(node: node, children: node.childIDs.map(build))
        }
        return rootIDs.map(build)
    }

    func source(of nodeID: NodeID) throws -> Note? {
        guard let node = nodesByID[nodeID] else {
            throw VaultError.nodeNotFound
        }
        guard let sourceNoteID = node.sourceNoteID else {
            return nil
        }
        guard let note = notes.first(where: { $0.id == sourceNoteID }) else {
            throw VaultError.noteNotFound
        }
        return note
    }

    @discardableResult
    func createNode(title: String, under parentID: NodeID? = nil) throws -> NodeID {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw VaultError.emptyTitle }
        if let parentID, nodesByID[parentID] == nil {
            throw VaultError.nodeNotFound
        }
        nextTimestamp += 1
        let node = Node(
            id: .generate(),
            title: trimmed,
            parentID: parentID,
            childIDs: [],
            sourceNoteID: nil,
            createdAt: nextTimestamp
        )
        if let parentID, let parent = nodesByID[parentID] {
            nodesByID[parentID] = Node(
                id: parent.id,
                title: parent.title,
                parentID: parent.parentID,
                childIDs: parent.childIDs + [node.id],
                sourceNoteID: parent.sourceNoteID,
                createdAt: parent.createdAt
            )
        } else {
            rootIDs.append(node.id)
        }
        nodesByID[node.id] = node
        return node.id
    }

    @discardableResult
    func capture(_ rawText: String) throws -> NoteID {
        if rawText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw VaultError.emptyBody
        }
        nextTimestamp += 1
        let note = Note(id: .generate(), rawText: rawText, capturedAt: nextTimestamp)
        notes.append(note)
        return note.id
    }

    @discardableResult
    func convert(_ noteID: NoteID) throws -> NodeID {
        if let existing = nodesByID.values.first(where: { $0.sourceNoteID == noteID }) {
            return existing.id
        }
        return try derive(noteID: noteID, parentID: nil)
    }

    @discardableResult
    func addUnder(_ parentID: NodeID, rawText: String) throws -> NodeID {
        guard nodesByID[parentID] != nil else { throw VaultError.nodeNotFound }
        let noteID = try capture(rawText)
        return try derive(noteID: noteID, parentID: parentID)
    }

    func reparent(_ nodeID: NodeID, to newParent: NodeID?) throws {
        guard let node = nodesByID[nodeID] else { throw VaultError.nodeNotFound }
        if newParent == nodeID { throw VaultError.cycle }
        if let newParent {
            guard nodesByID[newParent] != nil else { throw VaultError.nodeNotFound }
            var cur: NodeID? = newParent
            while let id = cur {
                if id == nodeID { throw VaultError.cycle }
                cur = nodesByID[id]?.parentID
            }
        }
        if node.parentID == newParent { return }

        if let oldParentID = node.parentID, let oldParent = nodesByID[oldParentID] {
            nodesByID[oldParentID] = Node(
                id: oldParent.id,
                title: oldParent.title,
                parentID: oldParent.parentID,
                childIDs: oldParent.childIDs.filter { $0 != nodeID },
                sourceNoteID: oldParent.sourceNoteID,
                createdAt: oldParent.createdAt
            )
        } else {
            rootIDs.removeAll { $0 == nodeID }
        }

        if let newParent, let parent = nodesByID[newParent] {
            nodesByID[newParent] = Node(
                id: parent.id,
                title: parent.title,
                parentID: parent.parentID,
                childIDs: parent.childIDs + [nodeID],
                sourceNoteID: parent.sourceNoteID,
                createdAt: parent.createdAt
            )
        } else {
            rootIDs.append(nodeID)
        }

        nodesByID[nodeID] = Node(
            id: node.id,
            title: node.title,
            parentID: newParent,
            childIDs: node.childIDs,
            sourceNoteID: node.sourceNoteID,
            createdAt: node.createdAt
        )
    }

    func moveNode(_ nodeID: NodeID, to parent: NodeID?, at index: Int) throws {
        guard nodesByID[nodeID] != nil else { throw VaultError.nodeNotFound }
        var cur = parent
        while let id = cur {
            if id == nodeID { throw VaultError.cycle }
            guard let node = nodesByID[id] else { throw VaultError.nodeNotFound }
            cur = node.parentID
        }
        detach(nodeID)
        var siblings = parent.map { nodesByID[$0]!.childIDs } ?? rootIDs
        siblings.insert(nodeID, at: min(max(index, 0), siblings.count))
        setChildren(of: parent, to: siblings)
        nodesByID[nodeID] = nodesByID[nodeID]!.with(parentID: parent)
    }

    func renameNode(_ nodeID: NodeID, to title: String) throws {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw VaultError.emptyTitle }
        guard let node = nodesByID[nodeID] else { throw VaultError.nodeNotFound }
        nodesByID[nodeID] = node.with(title: trimmed)
    }

    func deleteNode(_ nodeID: NodeID) throws {
        guard let node = nodesByID[nodeID] else { throw VaultError.nodeNotFound }
        let siblings = node.parentID.map { nodesByID[$0]!.childIDs } ?? rootIDs
        setChildren(of: node.parentID, to: siblings.flatMap { $0 == nodeID ? node.childIDs : [$0] })
        for child in node.childIDs {
            nodesByID[child] = nodesByID[child]!.with(parentID: node.parentID)
        }
        nodesByID[nodeID] = nil
    }

    private func detach(_ nodeID: NodeID) {
        let parent = nodesByID[nodeID]!.parentID
        let siblings = parent.map { nodesByID[$0]!.childIDs } ?? rootIDs
        setChildren(of: parent, to: siblings.filter { $0 != nodeID })
    }

    private func setChildren(of parent: NodeID?, to childIDs: [NodeID]) {
        if let parent {
            nodesByID[parent] = nodesByID[parent]!.with(childIDs: childIDs)
        } else {
            rootIDs = childIDs
        }
    }

    private func derive(noteID: NoteID, parentID: NodeID?) throws -> NodeID {
        guard let note = notes.first(where: { $0.id == noteID }) else {
            throw VaultError.noteNotFound
        }
        let output = try processor.process(note)
        nextTimestamp += 1
        let node = Node(
            id: .generate(),
            title: output.title,
            parentID: parentID,
            childIDs: [],
            sourceNoteID: note.id,
            createdAt: nextTimestamp
        )
        if let parentID, let parent = nodesByID[parentID] {
            nodesByID[parentID] = Node(
                id: parent.id,
                title: parent.title,
                parentID: parent.parentID,
                childIDs: parent.childIDs + [node.id],
                sourceNoteID: parent.sourceNoteID,
                createdAt: parent.createdAt
            )
        } else {
            rootIDs.append(node.id)
        }
        nodesByID[node.id] = node
        return node.id
    }
}
