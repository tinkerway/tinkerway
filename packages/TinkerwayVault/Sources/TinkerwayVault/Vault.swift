import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// Unlocked format v1 vault handle.
///
/// Owns the vault root, manifest, encrypted notes, and encrypted node tree.
/// The master key is stored privately and never exposed through the public API.
public final class Vault: @unchecked Sendable {
    private static let notesDirectoryName = "notes"
    private static let noteExtension = "tw"

    public let rootURL: URL

    private let key: VaultKey
    private let fileManager: FileManager
    private let lock = NSLock()
    private var manifest: Manifest
    private var tree: NodeTree

    private init(
        rootURL: URL,
        key: VaultKey,
        manifest: Manifest,
        tree: NodeTree,
        fileManager: FileManager
    ) {
        self.rootURL = rootURL
        self.key = key
        self.manifest = manifest
        self.tree = tree
        self.fileManager = fileManager
    }

    /// Open (or initialize) a vault at `rootURL` using an explicit `VaultKey`.
    ///
    /// Prefer `AppleVault.open(at:)` from the `TinkerwayVaultApple` module in
    /// macOS/iOS app code so the key never enters UI targets.
    public static func open(
        at rootURL: URL,
        key: VaultKey,
        fileManager: FileManager = .default
    ) throws -> Vault {
        let notesDir = rootURL.appendingPathComponent(notesDirectoryName, isDirectory: true)
        do {
            try fileManager.createDirectory(at: notesDir, withIntermediateDirectories: true)
        } catch {
            throw VaultError.io(error.localizedDescription)
        }

        let manifest = try loadOrInitManifest(rootURL: rootURL, fileManager: fileManager)
        let tree = try loadTreeOrEmpty(rootURL: rootURL, key: key, fileManager: fileManager)
        return Vault(
            rootURL: rootURL,
            key: key,
            manifest: manifest,
            tree: tree,
            fileManager: fileManager
        )
    }

    /// List captured notes newest-first (`capturedAt` desc, `id` asc).
    public func listNotes() throws -> [Note] {
        lock.withLock {
            var notes: [Note] = []
            notes.reserveCapacity(manifest.notes.count)
            for entry in manifest.notes {
                if let note = try? readNoteUnlocked(id: entry.id) {
                    notes.append(note)
                } else {
                    notes.append(Note(id: entry.id, rawText: "", capturedAt: entry.capturedAt))
                }
            }
            notes.sort { lhs, rhs in
                if lhs.capturedAt != rhs.capturedAt {
                    return lhs.capturedAt > rhs.capturedAt
                }
                return lhs.id < rhs.id
            }
            return notes
        }
    }

    /// Captures that do not yet have a derived node in `tree.tw`.
    public func listUnprocessed() throws -> [Note] {
        lock.withLock {
            var notes: [Note] = []
            for entry in manifest.notes where tree.nodeForSource(entry.id) == nil {
                if let note = try? readNoteUnlocked(id: entry.id) {
                    notes.append(note)
                } else {
                    notes.append(Note(id: entry.id, rawText: "", capturedAt: entry.capturedAt))
                }
            }
            notes.sort { lhs, rhs in
                if lhs.capturedAt != rhs.capturedAt {
                    return lhs.capturedAt > rhs.capturedAt
                }
                return lhs.id < rhs.id
            }
            return notes
        }
    }

    /// Full append-only input stream, oldest-first (`capturedAt` asc, manifest order asc).
    public func listStream() throws -> [StreamItem] {
        lock.withLock {
            var indexed: [(Int, StreamItem)] = []
            indexed.reserveCapacity(manifest.notes.count)
            for (index, entry) in manifest.notes.enumerated() {
                let note: Note
                if let decoded = try? readNoteUnlocked(id: entry.id) {
                    note = decoded
                } else {
                    note = Note(id: entry.id, rawText: "", capturedAt: entry.capturedAt)
                }
                let status: StreamStatus
                if let node = tree.nodeForSource(note.id) {
                    status = .organized(nodeID: node.id, title: node.title)
                } else {
                    status = .queued
                }
                indexed.append((
                    index,
                    StreamItem(
                        id: note.id,
                        rawText: note.rawText,
                        capturedAt: note.capturedAt,
                        status: status
                    )
                ))
            }
            indexed.sort { lhs, rhs in
                if lhs.1.capturedAt != rhs.1.capturedAt {
                    return lhs.1.capturedAt < rhs.1.capturedAt
                }
                return lhs.0 < rhs.0
            }
            return indexed.map(\.1)
        }
    }

    /// Decrypt and decode a single immutable note by ID.
    public func readNote(id: NoteID) throws -> Note {
        try lock.withLock {
            try readNoteUnlocked(id: id)
        }
    }

    /// Capture raw text verbatim into a new immutable `.tw` envelope and update `manifest`.
    @discardableResult
    public func captureNote(_ rawText: String) throws -> NoteID {
        try lock.withLock {
            try captureNoteUnlocked(rawText)
        }
    }

    /// Single-pass conversion: derive a root node from an immutable capture.
    /// Idempotent — returns the existing node ID if already converted.
    @discardableResult
    public func processNote(
        id noteID: NoteID,
        processor: some NoteProcessor = DefaultNoteProcessor()
    ) throws -> NodeID {
        try lock.withLock {
            if let existing = tree.nodeForSource(noteID) {
                return existing.id
            }
            return try deriveNodeUnlocked(noteID: noteID, parentID: nil, processor: processor)
        }
    }

    /// Capture a new note, convert it, and attach it as an ordered child of `parentID`.
    @discardableResult
    public func addSubnode(
        parentID: NodeID,
        rawText: String,
        processor: some NoteProcessor = DefaultNoteProcessor()
    ) throws -> NodeID {
        try lock.withLock {
            guard tree.get(parentID) != nil else {
                throw VaultError.nodeNotFound
            }
            let noteID = try captureNoteUnlocked(rawText)
            return try deriveNodeUnlocked(noteID: noteID, parentID: parentID, processor: processor)
        }
    }

    /// Move `nodeID` to be the last child of `newParentID` (or the last root if `nil`).
    public func reparentNode(id nodeID: NodeID, newParentID: NodeID?) throws {
        try lock.withLock {
            try tree.reparent(nodeID, to: newParentID)
            try saveTreeUnlocked()
        }
    }

    /// Nested forest of derived nodes following root and child display order.
    public func listTree() throws -> [TreeNode] {
        try lock.withLock {
            try tree.forest()
        }
    }

    /// Fetch a derived node by ID.
    public func getNode(id: NodeID) throws -> Node {
        try lock.withLock {
            guard let node = tree.get(id) else {
                throw VaultError.nodeNotFound
            }
            return node
        }
    }

    /// Read the immutable source note linked to a derived node.
    public func getSource(nodeID: NodeID) throws -> Note {
        try lock.withLock {
            guard let node = tree.get(nodeID) else {
                throw VaultError.nodeNotFound
            }
            return try readNoteUnlocked(id: node.sourceNoteID)
        }
    }

    // MARK: - Internal unlocked helpers

    private func readNoteUnlocked(id: NoteID) throws -> Note {
        guard let entry = manifest.notes.first(where: { $0.id == id }) else {
            throw VaultError.noteNotFound
        }
        let path = noteURL(for: id)
        var isDir: ObjCBool = false
        guard fileManager.fileExists(atPath: path.path, isDirectory: &isDir), !isDir.boolValue else {
            throw VaultError.noteNotFound
        }
        let envelope: Data
        do {
            envelope = try Data(contentsOf: path)
        } catch {
            throw VaultError.io(error.localizedDescription)
        }
        let plaintext: Data
        do {
            plaintext = try Envelope.open(envelope: envelope, key: key)
        } catch let error as CryptoError {
            throw VaultError.crypto(error)
        }
        return try NoteCodec.decode(
            expectedID: id,
            manifestCapturedAt: entry.capturedAt,
            data: plaintext
        )
    }

    private func captureNoteUnlocked(_ rawText: String) throws -> NoteID {
        try NoteCodec.rejectEmpty(rawText)
        let id = NoteID.generate()
        let capturedAt = nowUnixSeconds()
        let note = Note(id: id, rawText: rawText, capturedAt: capturedAt)
        try writeNewNoteUnlocked(note)
        manifest.notes.append(ManifestEntry(id: id, capturedAt: capturedAt))
        try Self.saveManifest(rootURL: rootURL, manifest: manifest)
        return id
    }

    private func deriveNodeUnlocked(
        noteID: NoteID,
        parentID: NodeID?,
        processor: some NoteProcessor
    ) throws -> NodeID {
        let note = try readNoteUnlocked(id: noteID)
        let output: ProcessOutput
        do {
            output = try processor.process(note)
        } catch let error as VaultError {
            throw error
        } catch {
            throw VaultError.processFailed(error.localizedDescription)
        }
        let node = Node(
            id: NodeID.generate(),
            title: output.title,
            parentID: parentID,
            childIDs: [],
            sourceNoteID: note.id,
            createdAt: nowUnixSeconds()
        )
        try tree.insert(node)
        try saveTreeUnlocked()
        return node.id
    }

    private func writeNewNoteUnlocked(_ note: Note) throws {
        let path = noteURL(for: note.id)
        if fileManager.fileExists(atPath: path.path) {
            throw VaultError.noteAlreadyExists
        }
        let plaintext = NoteCodec.encode(note)
        let envelope: Data
        do {
            envelope = try Envelope.seal(plaintext: plaintext, key: key)
        } catch let error as CryptoError {
            throw VaultError.crypto(error)
        }
        try Self.writeAtomic(data: envelope, to: path)
    }

    private func saveTreeUnlocked() throws {
        let plaintext = TreeCodec.render(tree)
        let envelope: Data
        do {
            envelope = try Envelope.seal(plaintext: plaintext, key: key)
        } catch let error as CryptoError {
            throw VaultError.crypto(error)
        }
        let path = rootURL.appendingPathComponent(NodeTree.fileName)
        try Self.writeAtomic(data: envelope, to: path)
    }

    private func noteURL(for id: NoteID) -> URL {
        rootURL
            .appendingPathComponent(Self.notesDirectoryName, isDirectory: true)
            .appendingPathComponent("\(id.rawValue).\(Self.noteExtension)")
    }

    private func nowUnixSeconds() -> UInt64 {
        let interval = Date().timeIntervalSince1970
        return interval > 0 ? UInt64(interval) : 0
    }

    // MARK: - Static disk helpers

    private static func loadOrInitManifest(
        rootURL: URL,
        fileManager: FileManager
    ) throws -> Manifest {
        let manifestURL = rootURL.appendingPathComponent(Manifest.fileName)
        if !fileManager.fileExists(atPath: manifestURL.path) {
            let empty = Manifest.empty()
            try saveManifest(rootURL: rootURL, manifest: empty)
            return empty
        }
        let data: Data
        do {
            data = try Data(contentsOf: manifestURL)
        } catch {
            throw VaultError.io(error.localizedDescription)
        }
        return try ManifestCodec.parse(data)
    }

    private static func saveManifest(rootURL: URL, manifest: Manifest) throws {
        let manifestURL = rootURL.appendingPathComponent(Manifest.fileName)
        let data = ManifestCodec.render(manifest)
        try writeAtomic(data: data, to: manifestURL)
    }

    private static func loadTreeOrEmpty(
        rootURL: URL,
        key: VaultKey,
        fileManager: FileManager
    ) throws -> NodeTree {
        let treeURL = rootURL.appendingPathComponent(NodeTree.fileName)
        var isDir: ObjCBool = false
        guard fileManager.fileExists(atPath: treeURL.path, isDirectory: &isDir), !isDir.boolValue else {
            return NodeTree.empty()
        }
        let envelope: Data
        do {
            envelope = try Data(contentsOf: treeURL)
        } catch {
            throw VaultError.io(error.localizedDescription)
        }
        let plaintext: Data
        do {
            plaintext = try Envelope.open(envelope: envelope, key: key)
        } catch let error as CryptoError {
            throw VaultError.crypto(error)
        }
        return try TreeCodec.parse(plaintext)
    }

    private static func writeAtomic(data: Data, to destination: URL) throws {
        let fileName = destination.lastPathComponent
        guard !fileName.isEmpty else {
            throw VaultError.io("bad vault path")
        }
        let tmpURL = destination.deletingLastPathComponent().appendingPathComponent("\(fileName).tmp")
        do {
            try data.write(to: tmpURL, options: [])
        } catch {
            throw VaultError.io(error.localizedDescription)
        }
        let result = rename(tmpURL.path, destination.path)
        if result != 0 {
            let err = errno
            try? FileManager.default.removeItem(at: tmpURL)
            throw VaultError.io("atomic rename failed (errno \(err))")
        }
    }
}
