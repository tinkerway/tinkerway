import Foundation

/// Derived view of a captured note, with ordered nesting in `tree.tw`.
public struct Node: Equatable, Sendable {
    public let id: NodeID
    public let title: String
    public var parentID: NodeID?
    public var childIDs: [NodeID]
    public let sourceNoteID: NoteID
    public let createdAt: UInt64

    public init(
        id: NodeID,
        title: String,
        parentID: NodeID?,
        childIDs: [NodeID],
        sourceNoteID: NoteID,
        createdAt: UInt64
    ) {
        self.id = id
        self.title = title
        self.parentID = parentID
        self.childIDs = childIDs
        self.sourceNoteID = sourceNoteID
        self.createdAt = createdAt
    }
}

/// Nested tree row for display. `children` follows `childIDs` order.
public struct TreeNode: Equatable, Sendable {
    public let id: NodeID
    public let title: String
    public let parentID: NodeID?
    public let childIDs: [NodeID]
    public let sourceNoteID: NoteID
    public let createdAt: UInt64
    public let children: [TreeNode]

    public init(
        id: NodeID,
        title: String,
        parentID: NodeID?,
        childIDs: [NodeID],
        sourceNoteID: NoteID,
        createdAt: UInt64,
        children: [TreeNode]
    ) {
        self.id = id
        self.title = title
        self.parentID = parentID
        self.childIDs = childIDs
        self.sourceNoteID = sourceNoteID
        self.createdAt = createdAt
        self.children = children
    }

    init(node: Node, children: [TreeNode]) {
        self.id = node.id
        self.title = node.title
        self.parentID = node.parentID
        self.childIDs = node.childIDs
        self.sourceNoteID = node.sourceNoteID
        self.createdAt = node.createdAt
        self.children = children
    }
}
