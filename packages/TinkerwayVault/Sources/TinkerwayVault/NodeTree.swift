import Foundation

/// The outline tree of nodes, stored encrypted in the single `tree.tw` file.
///
/// Plaintext (TWTREE v1), UTF-8:
///
///     TWTREE 1\n
///     R <root id> <root id> ...\n
///     N <id> <created_at> <source note id or -> <parent id or -> <child count> <child id> ...\n
///     <title byte length>\n
///     <title bytes>\n
///     (one N block per node, sorted by id)
package struct NodeTree: Equatable {
    package static let fileName = "tree.tw"
    package static let magic = "TWTREE"
    package static let version: UInt32 = 1

    private(set) var nodes: [NodeID: Node]
    private(set) var rootIDs: [NodeID]

    package static func empty() -> NodeTree {
        NodeTree(nodes: [:], rootIDs: [])
    }

    // MARK: Queries

    func node(_ id: NodeID) -> Node? {
        nodes[id]
    }

    func node(forSource noteID: NoteID) -> Node? {
        nodes.values.first { $0.sourceNoteID == noteID }
    }

    /// Roots in order, each with children in order. Fails on a cycle or a
    /// dangling id.
    func forest() throws -> [TreeNode] {
        var visiting = Set<NodeID>()
        return try rootIDs.map { try build($0, visiting: &visiting) }
    }

    private func build(_ id: NodeID, visiting: inout Set<NodeID>) throws -> TreeNode {
        guard visiting.insert(id).inserted else {
            throw VaultError.corruptTree("cycle in node tree")
        }
        guard let node = nodes[id] else {
            throw VaultError.corruptTree("missing node \(id.rawValue)")
        }
        let children = try node.childIDs.map { try build($0, visiting: &visiting) }
        visiting.remove(id)
        return TreeNode(node: node, children: children)
    }

    // MARK: Changes

    /// Append `node` as the last root, or as the last child of its parent.
    mutating func insert(_ node: Node) throws {
        guard nodes[node.id] == nil else { throw VaultError.corruptTree("duplicate node id") }
        if let sourceNoteID = node.sourceNoteID {
            guard self.node(forSource: sourceNoteID) == nil else {
                throw VaultError.corruptTree("source note already has a node")
            }
        }
        if let parentID = node.parentID {
            guard let parent = nodes[parentID] else { throw VaultError.nodeNotFound }
            nodes[parentID] = parent.with(childIDs: parent.childIDs + [node.id])
        } else {
            rootIDs.append(node.id)
        }
        nodes[node.id] = node
    }

    /// Move `id` to the end of `newParent`'s children, or to the end of the
    /// roots when `newParent` is nil. Same parent is a no-op.
    mutating func reparent(_ id: NodeID, to newParent: NodeID?) throws {
        guard let node = nodes[id] else { throw VaultError.nodeNotFound }
        try checkMove(id, to: newParent)
        if node.parentID == newParent { return }
        detach(id)
        attach(id, to: newParent, at: Int.max)
    }

    /// Move `id` to position `index` among `newParent`'s children (or the
    /// roots when `newParent` is nil), counted without `id` itself. An index
    /// past either end is clamped.
    mutating func move(_ id: NodeID, to newParent: NodeID?, at index: Int) throws {
        guard nodes[id] != nil else { throw VaultError.nodeNotFound }
        try checkMove(id, to: newParent)
        detach(id)
        attach(id, to: newParent, at: index)
    }

    /// Replace the title of `id`. The title must already be trimmed and non-empty.
    mutating func rename(_ id: NodeID, to title: String) throws {
        guard let node = nodes[id] else { throw VaultError.nodeNotFound }
        nodes[id] = node.with(title: title)
    }

    /// Remove `id` and put its children, in order, where it was.
    mutating func remove(_ id: NodeID) throws {
        guard let node = nodes[id] else { throw VaultError.nodeNotFound }
        if let parentID = node.parentID, let parent = nodes[parentID] {
            nodes[parentID] = parent.with(childIDs: parent.childIDs.flatMap { $0 == id ? node.childIDs : [$0] })
        } else {
            rootIDs = rootIDs.flatMap { $0 == id ? node.childIDs : [$0] }
        }
        for childID in node.childIDs {
            nodes[childID] = nodes[childID]?.with(parentID: node.parentID)
        }
        nodes[id] = nil
    }

    private func checkMove(_ id: NodeID, to newParent: NodeID?) throws {
        if newParent == id { throw VaultError.cycle }
        if let parent = newParent {
            guard nodes[parent] != nil else { throw VaultError.nodeNotFound }
            if isAncestor(id, of: parent) { throw VaultError.cycle }
        }
    }

    /// Insert a detached `id` under `parentID` (or the roots) at a clamped index.
    private mutating func attach(_ id: NodeID, to parentID: NodeID?, at index: Int) {
        if let parentID, let parent = nodes[parentID] {
            var childIDs = parent.childIDs
            childIDs.insert(id, at: min(max(index, 0), childIDs.count))
            nodes[parentID] = parent.with(childIDs: childIDs)
        } else {
            rootIDs.insert(id, at: min(max(index, 0), rootIDs.count))
        }
        nodes[id] = nodes[id]?.with(parentID: parentID)
    }

    private func isAncestor(_ ancestor: NodeID, of start: NodeID) -> Bool {
        var current: NodeID? = start
        var guardCount = 0
        while let id = current {
            if id == ancestor { return true }
            current = nodes[id]?.parentID
            guardCount += 1
            if guardCount > nodes.count + 1 { return true }
        }
        return false
    }

    private mutating func detach(_ id: NodeID) {
        if let parentID = nodes[id]?.parentID {
            if let parent = nodes[parentID] {
                nodes[parentID] = parent.with(childIDs: parent.childIDs.filter { $0 != id })
            }
        } else {
            rootIDs.removeAll { $0 == id }
        }
    }

    // MARK: Encoding

    package func render() -> Data {
        var out = Data("\(NodeTree.magic) \(NodeTree.version)\n".utf8)
        var roots = "R"
        for id in rootIDs { roots += " " + id.rawValue }
        out.append(contentsOf: Array((roots + "\n").utf8))
        for id in nodes.keys.sorted(by: { $0.rawValue < $1.rawValue }) {
            let node = nodes[id]!
            let source = node.sourceNoteID?.rawValue ?? "-"
            var line = "N \(node.id.rawValue) \(node.createdAt) \(source) "
            line += node.parentID?.rawValue ?? "-"
            line += " \(node.childIDs.count)"
            for child in node.childIDs { line += " " + child.rawValue }
            out.append(contentsOf: Array((line + "\n").utf8))
            let title = Array(node.title.utf8)
            out.append(contentsOf: Array("\(title.count)\n".utf8))
            out.append(contentsOf: title)
            out.append(UInt8(ascii: "\n"))
        }
        return out
    }

    package static func parse(_ data: Data) throws -> NodeTree {
        let bytes = [UInt8](data)
        guard RustText.strictUTF8(bytes) != nil else {
            throw VaultError.corruptTree("tree is not utf-8")
        }
        var cursor = 0

        guard let header = readLine(bytes, &cursor) else { throw VaultError.corruptTree("empty tree") }
        var headerParts = RustText.splitWhitespace(header).makeIterator()
        guard let magic = headerParts.next() else { throw VaultError.corruptTree("missing magic") }
        guard magic == NodeTree.magic else { throw VaultError.corruptTree("bad magic \(magic)") }
        guard let versionText = headerParts.next() else { throw VaultError.corruptTree("missing version") }
        guard let version = RustText.parseUnsigned(versionText, as: UInt32.self) else {
            throw VaultError.corruptTree("bad version")
        }
        guard version == NodeTree.version else {
            throw VaultError.corruptTree("unsupported tree version \(version)")
        }

        guard let rootsLine = readLine(bytes, &cursor) else { throw VaultError.corruptTree("missing roots") }
        var rootParts = RustText.splitWhitespace(rootsLine).makeIterator()
        guard let rootTag = rootParts.next() else { throw VaultError.corruptTree("missing roots tag") }
        guard rootTag == "R" else { throw VaultError.corruptTree("expected R, got \(rootTag)") }
        var rootIDs: [NodeID] = []
        while let id = rootParts.next() { rootIDs.append(try NodeID(parsing: id)) }

        var nodes: [NodeID: Node] = [:]
        while cursor < bytes.count {
            guard let line = readLine(bytes, &cursor) else { break }
            if RustText.trim(line).isEmpty { continue }
            var cols = RustText.splitWhitespace(line).makeIterator()
            guard let tag = cols.next() else { throw VaultError.corruptTree("empty node line") }
            guard tag == "N" else { throw VaultError.corruptTree("expected N, got \(tag)") }
            guard let idText = cols.next() else { throw VaultError.corruptTree("node missing id") }
            let id = try NodeID(parsing: idText)
            guard let createdText = cols.next() else { throw VaultError.corruptTree("node missing created_at") }
            guard let createdAt = RustText.parseUnsigned(createdText, as: UInt64.self) else {
                throw VaultError.corruptTree("bad created_at")
            }
            guard let sourceText = cols.next() else { throw VaultError.corruptTree("node missing source") }
            let source: NoteID? = sourceText == "-" ? nil : try NoteID(parsing: sourceText)
            guard let parentText = cols.next() else { throw VaultError.corruptTree("node missing parent") }
            let parentID = parentText == "-" ? nil : try NodeID(parsing: parentText)
            guard let countText = cols.next() else { throw VaultError.corruptTree("node missing child count") }
            guard let childCount = RustText.parseUnsigned(countText, as: UInt.self) else {
                throw VaultError.corruptTree("bad child count")
            }
            var childIDs: [NodeID] = []
            for _ in 0..<childCount {
                guard let child = cols.next() else { throw VaultError.corruptTree("missing child id") }
                childIDs.append(try NodeID(parsing: child))
            }
            if cols.next() != nil { throw VaultError.corruptTree("extra child ids") }

            guard let lengthLine = readLine(bytes, &cursor) else {
                throw VaultError.corruptTree("missing title length")
            }
            guard let titleLength = RustText.parseUnsigned(RustText.trim(lengthLine), as: UInt.self) else {
                throw VaultError.corruptTree("bad title length")
            }
            guard titleLength <= UInt(bytes.count - cursor) else {
                throw VaultError.corruptTree("title overruns tree")
            }
            let end = cursor + Int(titleLength)
            // The Rust reader panics on a length that splits a character; this
            // port reports it as a corrupt tree instead.
            guard let title = RustText.strictUTF8(bytes[cursor..<end]) else {
                throw VaultError.corruptTree("title is not utf-8")
            }
            cursor = end
            if cursor < bytes.count {
                guard bytes[cursor] == UInt8(ascii: "\n") else {
                    throw VaultError.corruptTree("expected newline after title")
                }
                cursor += 1
            }
            // A repeated id replaces the earlier block, as in the Rust reader.
            nodes[id] = Node(id: id, title: title, parentID: parentID, childIDs: childIDs,
                             sourceNoteID: source, createdAt: createdAt)
        }

        let tree = NodeTree(nodes: nodes, rootIDs: rootIDs)
        try tree.validate()
        return tree
    }

    /// Bytes up to the next "\n" (no "\r" stripping), or to the end.
    private static func readLine(_ bytes: [UInt8], _ cursor: inout Int) -> String? {
        guard cursor < bytes.count else { return nil }
        let end = bytes[cursor...].firstIndex(of: UInt8(ascii: "\n")) ?? bytes.count
        // Splitting valid UTF-8 at "\n" always leaves valid UTF-8.
        let line = String(decoding: bytes[cursor..<end], as: UTF8.self)
        cursor = min(end + 1, bytes.count)
        return line
    }

    private func validate() throws {
        var seenRoots = Set<NodeID>()
        for id in rootIDs {
            guard seenRoots.insert(id).inserted else { throw VaultError.corruptTree("duplicate root") }
            guard let node = nodes[id] else { throw VaultError.corruptTree("root missing node") }
            if node.parentID != nil { throw VaultError.corruptTree("root has a parent") }
        }
        for (id, node) in nodes {
            if node.id != id { throw VaultError.corruptTree("node id mismatch") }
            if let parentID = node.parentID {
                guard let parent = nodes[parentID] else { throw VaultError.corruptTree("parent missing") }
                guard parent.childIDs.contains(id) else {
                    throw VaultError.corruptTree("parent child_ids missing node")
                }
            } else if !rootIDs.contains(id) {
                throw VaultError.corruptTree("orphan root node")
            }
            for child in node.childIDs {
                guard let childNode = nodes[child] else { throw VaultError.corruptTree("child missing") }
                guard childNode.parentID == id else { throw VaultError.corruptTree("child parent_id mismatch") }
            }
        }
    }
}

extension Node {
    func with(childIDs: [NodeID]) -> Node {
        Node(id: id, title: title, parentID: parentID, childIDs: childIDs, sourceNoteID: sourceNoteID, createdAt: createdAt)
    }

    func with(parentID: NodeID?) -> Node {
        Node(id: id, title: title, parentID: parentID, childIDs: childIDs, sourceNoteID: sourceNoteID, createdAt: createdAt)
    }

    func with(title: String) -> Node {
        Node(id: id, title: title, parentID: parentID, childIDs: childIDs, sourceNoteID: sourceNoteID, createdAt: createdAt)
    }
}
