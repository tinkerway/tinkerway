import Foundation

/// Whether a capture is waiting to be converted or already linked to a node.
public enum StreamStatus: Equatable, Sendable {
    case queued
    case organized(nodeID: NodeID, title: String)

    public var isQueued: Bool {
        if case .queued = self { return true }
        return false
    }

    public var nodeID: NodeID? {
        if case .organized(let nodeID, _) = self { return nodeID }
        return nil
    }

    public var nodeTitle: String? {
        if case .organized(_, let title) = self { return title }
        return nil
    }
}

/// One row of the append-only input stream: immutable capture plus status.
public struct StreamItem: Equatable, Sendable {
    public let id: NoteID
    public let rawText: String
    public let capturedAt: UInt64
    public let status: StreamStatus

    public init(id: NoteID, rawText: String, capturedAt: UInt64, status: StreamStatus) {
        self.id = id
        self.rawText = rawText
        self.capturedAt = capturedAt
        self.status = status
    }

    public var isQueued: Bool { status.isQueued }
    public var nodeID: NodeID? { status.nodeID }
    public var nodeTitle: String? { status.nodeTitle }
}
