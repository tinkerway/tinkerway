import Foundation

/// An unlocked vault: immutable captures in `notes/<id>.tw`, their order in
/// `manifest`, and every bit of structure in `tree.tw`.
///
/// Rules this type keeps:
/// - A capture's file is written once and never rewritten or moved.
/// - Convert, add under, reparent, move, rename and delete only ever rewrite `tree.tw`.
/// - The master key stays inside this package and is never logged.
///
/// Not thread-safe: use one instance from one place at a time.
public final class Vault {
    public static let notesFolderName = "notes"
    public static let noteExtension = "tw"

    public let root: URL
    private let key: VaultKey
    private let clock: () -> UInt64
    private var manifest: Manifest
    private var tree: NodeTree

    /// Open the vault in `root`, creating `notes/` and an empty `manifest` if
    /// they are missing. Fails if `tree.tw` exists and does not open with `key`.
    package init(root: URL, key: VaultKey, clock: @escaping () -> UInt64 = Vault.unixNow) throws {
        self.root = root
        self.key = key
        self.clock = clock
        let fm = FileManager.default
        try ioCall { try fm.createDirectory(at: root.appendingPathComponent(Vault.notesFolderName),
                                            withIntermediateDirectories: true) }

        let manifestURL = root.appendingPathComponent(Manifest.fileName)
        if fm.fileExists(atPath: manifestURL.path) {
            manifest = try Manifest.parse(ioCall { try Data(contentsOf: manifestURL) })
        } else {
            manifest = .empty()
            try Vault.writeAtomic(manifest.render(), to: manifestURL)
        }

        let treeURL = root.appendingPathComponent(NodeTree.fileName)
        if Vault.isFile(treeURL) {
            let envelope = try ioCall { try Data(contentsOf: treeURL) }
            tree = try NodeTree.parse(Envelope.open(envelope, key: key))
        } else {
            tree = .empty()
        }
    }

    package static func unixNow() -> UInt64 {
        UInt64(max(0, Date().timeIntervalSince1970.rounded(.down)))
    }

    // MARK: Stream

    /// Every capture, oldest first (ties keep manifest order). Converted
    /// captures stay, marked organized. Only reads files.
    public func stream() -> [StreamItem] {
        let items = manifest.entries.enumerated().map { index, entry -> (Int, StreamItem) in
            let note = try? readNote(entry.id)
            let status: StreamStatus = tree.node(forSource: entry.id).map {
                .organized(nodeID: $0.id, title: $0.title)
            } ?? .queued
            let item = StreamItem(id: entry.id,
                                  rawText: note?.rawText ?? "",
                                  capturedAt: note?.capturedAt ?? entry.capturedAt,
                                  status: status,
                                  isReadable: note != nil)
            return (index, item)
        }
        return items
            .sorted { ($0.1.capturedAt, $0.0) < ($1.1.capturedAt, $1.0) }
            .map(\.1)
    }

    /// Every capture, newest first (ties by id). Unreadable notes come back
    /// with empty text, as in the Rust crate.
    public func notes() -> [Note] {
        manifest.entries
            .map { entry in
                (try? readNote(entry.id)) ?? Note(id: entry.id, rawText: "", capturedAt: entry.capturedAt)
            }
            .sorted { ($1.capturedAt, $0.id.rawValue) < ($0.capturedAt, $1.id.rawValue) }
    }

    /// Captures without a node yet, newest first.
    public func queuedNotes() -> [Note] {
        notes().filter { tree.node(forSource: $0.id) == nil }
    }

    public func readNote(_ id: NoteID) throws -> Note {
        guard let entry = manifest.entries.first(where: { $0.id == id }) else { throw VaultError.noteNotFound }
        let url = noteURL(id)
        guard Vault.isFile(url) else { throw VaultError.noteNotFound }
        let envelope = try ioCall { try Data(contentsOf: url) }
        let payload = try Envelope.open(envelope, key: key)
        return try NoteCodec.decode(id: id, manifestCapturedAt: entry.capturedAt, payload: payload)
    }

    // MARK: Capture and convert

    /// Seal `rawText` exactly as given into a new `notes/<id>.tw`, then append
    /// it to the manifest. Text that is only whitespace is refused.
    @discardableResult
    public func capture(_ rawText: String) throws -> NoteID {
        try NoteCodec.rejectEmpty(rawText)
        let note = Note(id: .generate(), rawText: rawText, capturedAt: clock())
        let url = noteURL(note.id)
        if FileManager.default.fileExists(atPath: url.path) {
            throw VaultError.io("note file already exists")
        }
        try Vault.writeAtomic(Envelope.seal(NoteCodec.encode(note), key: key), to: url)

        var next = manifest
        next.entries.append(.init(id: note.id, capturedAt: note.capturedAt))
        try Vault.writeAtomic(next.render(), to: root.appendingPathComponent(Manifest.fileName))
        manifest = next
        return note.id
    }

    /// Convert a capture into a new root node. Converting the same capture
    /// again returns its existing node and changes nothing.
    @discardableResult
    public func convert(_ noteID: NoteID, using processor: NoteProcessor = DefaultNoteProcessor()) throws -> NodeID {
        if let existing = tree.node(forSource: noteID) { return existing.id }
        return try deriveNode(from: noteID, parent: nil, processor: processor)
    }

    /// Capture `rawText`, convert it, and append it as the last child of `parentID`.
    @discardableResult
    public func addUnder(_ parentID: NodeID, rawText: String,
                         using processor: NoteProcessor = DefaultNoteProcessor()) throws -> NodeID {
        guard tree.node(parentID) != nil else { throw VaultError.nodeNotFound }
        let noteID = try capture(rawText)
        return try deriveNode(from: noteID, parent: parentID, processor: processor)
    }

    // MARK: Tree

    /// Create a node directly in the tree without capturing a source note.
    /// Rewrites only `tree.tw` and never touches `notes/` or `manifest`.
    @discardableResult
    public func createNode(title: String, under parentID: NodeID? = nil) throws -> NodeID {
        let trimmed = RustText.trim(title)
        guard !trimmed.isEmpty else { throw VaultError.emptyTitle }
        if let parentID {
            guard tree.node(parentID) != nil else { throw VaultError.nodeNotFound }
        }
        let node = Node(id: .generate(), title: trimmed, parentID: parentID, childIDs: [],
                        sourceNoteID: nil, createdAt: clock())
        var next = tree
        try next.insert(node)
        try saveTree(next)
        return node.id
    }

    /// Move a node to the end of a new parent's children, or to the end of the
    /// roots when `newParent` is nil. Rewrites only `tree.tw`.
    public func reparent(_ nodeID: NodeID, to newParent: NodeID?) throws {
        var next = tree
        try next.reparent(nodeID, to: newParent)
        try saveTree(next)
    }

    /// Move a node to position `index` among `parent`'s children (or the roots
    /// when `parent` is nil), counted as if the node were already removed; an
    /// index past either end is clamped. Moving within the same parent
    /// reorders siblings. Rewrites only `tree.tw`, and nothing when the tree
    /// would not change.
    public func moveNode(_ nodeID: NodeID, to parent: NodeID?, at index: Int) throws {
        var next = tree
        try next.move(nodeID, to: parent, at: index)
        if next != tree { try saveTree(next) }
    }

    /// Give a node a new title. The capture it came from keeps its words.
    /// Rewrites only `tree.tw`, and nothing when the title is unchanged.
    public func renameNode(_ nodeID: NodeID, to title: String) throws {
        let trimmed = RustText.trim(title)
        guard !trimmed.isEmpty else { throw VaultError.emptyTitle }
        var next = tree
        try next.rename(nodeID, to: trimmed)
        if next != tree { try saveTree(next) }
    }

    /// Delete a node and promote its children, in order, into its place. Its
    /// source capture stays in `notes/` and `manifest` and shows as queued in
    /// the stream again. Rewrites only `tree.tw`.
    public func deleteNode(_ nodeID: NodeID) throws {
        var next = tree
        try next.remove(nodeID)
        try saveTree(next)
    }

    /// Roots in order, each with its children in order.
    public func forest() throws -> [TreeNode] {
        try tree.forest()
    }

    public func node(_ id: NodeID) throws -> Node {
        guard let node = tree.node(id) else { throw VaultError.nodeNotFound }
        return node
    }

    /// The immutable capture a node was made from, or `nil` when the node was
    /// created directly without a source capture.
    public func source(of nodeID: NodeID) throws -> Note? {
        guard let sourceNoteID = try node(nodeID).sourceNoteID else { return nil }
        return try readNote(sourceNoteID)
    }

    // MARK: Private

    private func deriveNode(from noteID: NoteID, parent: NodeID?, processor: NoteProcessor) throws -> NodeID {
        let note = try readNote(noteID)
        let output = try processor.process(note)
        let node = Node(id: .generate(), title: output.title, parentID: parent, childIDs: [],
                        sourceNoteID: note.id, createdAt: clock())
        var next = tree
        try next.insert(node)
        try saveTree(next)
        return node.id
    }

    private func saveTree(_ next: NodeTree) throws {
        let envelope = try Envelope.seal(next.render(), key: key)
        try Vault.writeAtomic(envelope, to: root.appendingPathComponent(NodeTree.fileName))
        tree = next
    }

    private func noteURL(_ id: NoteID) -> URL {
        root.appendingPathComponent(Vault.notesFolderName)
            .appendingPathComponent("\(id.rawValue).\(Vault.noteExtension)")
    }

    private static func isFile(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) && !isDirectory.boolValue
    }

    private static func writeAtomic(_ data: Data, to url: URL) throws {
        try ioCall { try data.write(to: url, options: .atomic) }
    }
}

/// Run a Foundation file call and report failures as `VaultError.io`.
func ioCall<T>(_ body: () throws -> T) throws -> T {
    do {
        return try body()
    } catch let error as VaultError {
        throw error
    } catch {
        throw VaultError.io(error.localizedDescription)
    }
}

extension Vault: CustomStringConvertible, CustomReflectable {
    public var description: String { "Vault(\(root.path))" }
    public var customMirror: Mirror { Mirror(self, children: ["root": root], displayStyle: .class) }
}
