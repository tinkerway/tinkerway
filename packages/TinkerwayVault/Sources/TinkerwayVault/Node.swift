/// A node in the tree. Structure lives only in `tree.tw`; a node can be
/// derived from an immutable capture (`sourceNoteID != nil`) or created
/// directly for a project or area (`sourceNoteID == nil`).
public struct Node: Equatable, Sendable {
    public let id: NodeID
    /// May contain new lines.
    public let title: String
    public let parentID: NodeID?
    public let childIDs: [NodeID]
    /// Nil for nodes created directly without a source capture.
    public let sourceNoteID: NoteID?
    /// Unix seconds.
    public let createdAt: UInt64

    init(id: NodeID, title: String, parentID: NodeID?, childIDs: [NodeID], sourceNoteID: NoteID?, createdAt: UInt64) {
        self.id = id
        self.title = title
        self.parentID = parentID
        self.childIDs = childIDs
        self.sourceNoteID = sourceNoteID
        self.createdAt = createdAt
    }
}

/// A node with its children resolved, in `childIDs` order.
public struct TreeNode: Equatable, Sendable {
    public let node: Node
    public let children: [TreeNode]

    public var id: NodeID { node.id }
    public var title: String { node.title }
    public var parentID: NodeID? { node.parentID }
    public var sourceNoteID: NoteID? { node.sourceNoteID }
}
