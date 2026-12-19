/// Whether a capture is still waiting, or already has a node in the tree.
public enum StreamStatus: Equatable, Sendable {
    case queued
    case organized(nodeID: NodeID, title: String)
}

/// One row of the Stream: an immutable capture plus its status. Converting a
/// capture never removes it from the Stream.
public struct StreamItem: Equatable, Sendable {
    public let id: NoteID
    /// Empty when the note could not be read (see `isReadable`).
    public let rawText: String
    public let capturedAt: UInt64
    public let status: StreamStatus
    /// False when the note file is missing, changed, or sealed with another
    /// key. The Rust crate shows such rows with empty text and no flag.
    public let isReadable: Bool

    public var isQueued: Bool { status == .queued }

    public var nodeID: NodeID? {
        if case .organized(let id, _) = status { return id }
        return nil
    }

    public var nodeTitle: String? {
        if case .organized(_, let title) = status { return title }
        return nil
    }
}
