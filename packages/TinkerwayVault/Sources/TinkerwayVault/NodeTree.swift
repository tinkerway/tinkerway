import Foundation

struct NodeTree: Equatable, Sendable {
    static let fileName = "tree.tw"
    static let magic = "TWTREE"
    static let currentVersion: UInt32 = 1

    var nodes: [NodeID: Node]
    var rootIDs: [NodeID]

    static func empty() -> NodeTree {
        NodeTree(nodes: [:], rootIDs: [])
    }

    func get(_ id: NodeID) -> Node? {
        nodes[id]
    }

    func nodeForSource(_ noteID: NoteID) -> Node? {
        nodes.values.first(where: { $0.sourceNoteID == noteID })
    }

    mutating func insert(_ node: Node) throws {
        if nodes[node.id] != nil {
            throw VaultError.corruptTree("duplicate node id")
        }
        if nodeForSource(node.sourceNoteID) != nil {
            throw VaultError.corruptTree("source note already has a node")
        }
        if let parentID = node.parentID {
            guard var parent = nodes[parentID] else {
                throw VaultError.nodeNotFound
            }
            parent.childIDs.append(node.id)
            nodes[parentID] = parent
        } else {
            rootIDs.append(node.id)
        }
        nodes[node.id] = node
    }

    mutating func reparent(_ id: NodeID, to newParentID: NodeID?) throws {
        guard let existing = nodes[id] else {
            throw VaultError.nodeNotFound
        }
        if newParentID == id {
            throw VaultError.cycle
        }
        if let parentID = newParentID {
            guard nodes[parentID] != nil else {
                throw VaultError.nodeNotFound
            }
            if isAncestor(id, of: parentID) {
                throw VaultError.cycle
            }
        }

        if existing.parentID == newParentID {
            return
        }

        detach(id)
        if let parentID = newParentID, var parent = nodes[parentID] {
            parent.childIDs.append(id)
            nodes[parentID] = parent
        } else {
            rootIDs.append(id)
        }
        if var updated = nodes[id] {
            updated.parentID = newParentID
            nodes[id] = updated
        }
    }

    func forest() throws -> [TreeNode] {
        var visiting: Set<NodeID> = []
        return try rootIDs.map { try buildEntry($0, visiting: &visiting) }
    }

    func validate() throws {
        var seenRoots: Set<NodeID> = []
        for id in rootIDs {
            guard seenRoots.insert(id).inserted else {
                throw VaultError.corruptTree("duplicate root")
            }
            guard let node = nodes[id] else {
                throw VaultError.corruptTree("root missing node")
            }
            guard node.parentID == nil else {
                throw VaultError.corruptTree("root has a parent")
            }
        }

        for (id, node) in nodes {
            guard node.id == id else {
                throw VaultError.corruptTree("node id mismatch")
            }
            if let parentID = node.parentID {
                guard let parent = nodes[parentID] else {
                    throw VaultError.corruptTree("parent missing")
                }
                guard parent.childIDs.contains(id) else {
                    throw VaultError.corruptTree("parent child_ids missing node")
                }
            } else {
                guard rootIDs.contains(id) else {
                    throw VaultError.corruptTree("orphan root node")
                }
            }

            for childID in node.childIDs {
                guard let child = nodes[childID] else {
                    throw VaultError.corruptTree("child missing")
                }
                guard child.parentID == id else {
                    throw VaultError.corruptTree("child parent_id mismatch")
                }
            }
        }
    }

    private func isAncestor(_ ancestor: NodeID, of nodeID: NodeID) -> Bool {
        var current: NodeID? = nodeID
        var guardCount = 0
        while let id = current {
            if id == ancestor {
                return true
            }
            current = nodes[id]?.parentID
            guardCount += 1
            if guardCount > nodes.count + 1 {
                return true
            }
        }
        return false
    }

    private mutating func detach(_ id: NodeID) {
        if let parentID = nodes[id]?.parentID {
            if var parent = nodes[parentID] {
                parent.childIDs.removeAll(where: { $0 == id })
                nodes[parentID] = parent
            }
        } else {
            rootIDs.removeAll(where: { $0 == id })
        }
    }

    private func buildEntry(_ id: NodeID, visiting: inout Set<NodeID>) throws -> TreeNode {
        guard visiting.insert(id).inserted else {
            throw VaultError.corruptTree("cycle in node tree")
        }
        guard let node = nodes[id] else {
            throw VaultError.corruptTree("missing node \(id.rawValue)")
        }
        var children: [TreeNode] = []
        children.reserveCapacity(node.childIDs.count)
        for childID in node.childIDs {
            children.append(try buildEntry(childID, visiting: &visiting))
        }
        visiting.remove(id)
        return TreeNode(node: node, children: children)
    }
}

enum TreeCodec {
    static func render(_ tree: NodeTree) -> Data {
        var out = Data()
        out.append(contentsOf: "\(NodeTree.magic) \(NodeTree.currentVersion)\n".utf8)

        var rootsLine = "R"
        for id in tree.rootIDs {
            rootsLine += " \(id.rawValue)"
        }
        rootsLine += "\n"
        out.append(contentsOf: rootsLine.utf8)

        let sortedIDs = tree.nodes.keys.sorted()
        for id in sortedIDs {
            guard let node = tree.nodes[id] else { continue }
            let parent = node.parentID?.rawValue ?? "-"
            var line = "N \(node.id.rawValue) \(node.createdAt) \(node.sourceNoteID.rawValue) \(parent) \(node.childIDs.count)"
            for childID in node.childIDs {
                line += " \(childID.rawValue)"
            }
            line += "\n"
            out.append(contentsOf: line.utf8)

            let titleBytes = Array(node.title.utf8)
            out.append(contentsOf: "\(titleBytes.count)\n".utf8)
            out.append(contentsOf: titleBytes)
            out.append(UInt8(ascii: "\n"))
        }
        return out
    }

    static func parse(_ data: Data) throws -> NodeTree {
        let bytes = Array(data)
        guard String(bytes: bytes, encoding: .utf8) != nil else {
            throw VaultError.corruptTree("tree is not utf-8")
        }

        var cursor = 0
        guard let header = try readLine(bytes: bytes, cursor: &cursor) else {
            throw VaultError.corruptTree("empty tree")
        }
        let headerParts = splitUnicodeWhitespace(header)
        guard let magic = headerParts.first else {
            throw VaultError.corruptTree("missing magic")
        }
        guard magic == NodeTree.magic else {
            throw VaultError.corruptTree("bad magic \(magic)")
        }
        guard headerParts.count >= 2 else {
            throw VaultError.corruptTree("missing version")
        }
        guard let version = UInt32(headerParts[1]) else {
            throw VaultError.corruptTree("bad version")
        }
        guard version == NodeTree.currentVersion else {
            throw VaultError.corruptTree("unsupported tree version \(version)")
        }

        guard let rootsLine = try readLine(bytes: bytes, cursor: &cursor) else {
            throw VaultError.corruptTree("missing roots")
        }
        let rootParts = splitUnicodeWhitespace(rootsLine)
        guard let rootsTag = rootParts.first else {
            throw VaultError.corruptTree("missing roots tag")
        }
        guard rootsTag == "R" else {
            throw VaultError.corruptTree("expected R, got \(rootsTag)")
        }
        var rootIDs: [NodeID] = []
        rootIDs.reserveCapacity(max(0, rootParts.count - 1))
        for rawID in rootParts.dropFirst() {
            rootIDs.append(try NodeID(parsing: rawID))
        }

        var nodes: [NodeID: Node] = [:]
        while cursor < bytes.count {
            guard let line = try readLine(bytes: bytes, cursor: &cursor) else {
                break
            }
            if isAllUnicodeWhitespace(line) {
                continue
            }
            let cols = splitUnicodeWhitespace(line)
            guard let tag = cols.first else {
                throw VaultError.corruptTree("empty node line")
            }
            guard tag == "N" else {
                throw VaultError.corruptTree("expected N, got \(tag)")
            }
            guard cols.count >= 6 else {
                throw VaultError.corruptTree("incomplete node header")
            }
            let id = try NodeID(parsing: cols[1])
            guard let createdAt = UInt64(cols[2]) else {
                throw VaultError.corruptTree("bad created_at")
            }
            let sourceNoteID = try NoteID(parsing: cols[3])
            let parentID: NodeID? = cols[4] == "-" ? nil : try NodeID(parsing: cols[4])
            guard let childCount = Int(cols[5]), childCount >= 0 else {
                throw VaultError.corruptTree("bad child count")
            }
            let expectedCols = 6 + childCount
            if cols.count < expectedCols {
                throw VaultError.corruptTree("missing child id")
            }
            if cols.count > expectedCols {
                throw VaultError.corruptTree("extra child ids")
            }
            var childIDs: [NodeID] = []
            childIDs.reserveCapacity(childCount)
            for idx in 0..<childCount {
                childIDs.append(try NodeID(parsing: cols[6 + idx]))
            }

            guard let lenLine = try readLine(bytes: bytes, cursor: &cursor) else {
                throw VaultError.corruptTree("missing title length")
            }
            guard let titleLen = Int(trimUnicodeWhitespace(lenLine)), titleLen >= 0 else {
                throw VaultError.corruptTree("bad title length")
            }
            guard cursor + titleLen <= bytes.count else {
                throw VaultError.corruptTree("title overruns tree")
            }
            guard let title = String(bytes: bytes[cursor..<(cursor + titleLen)], encoding: .utf8) else {
                throw VaultError.corruptTree("title is not valid utf-8")
            }
            cursor += titleLen
            if cursor < bytes.count {
                guard bytes[cursor] == UInt8(ascii: "\n") else {
                    throw VaultError.corruptTree("expected newline after title")
                }
                cursor += 1
            }

            nodes[id] = Node(
                id: id,
                title: title,
                parentID: parentID,
                childIDs: childIDs,
                sourceNoteID: sourceNoteID,
                createdAt: createdAt
            )
        }

        let tree = NodeTree(nodes: nodes, rootIDs: rootIDs)
        try tree.validate()
        return tree
    }

    private static func readLine(bytes: [UInt8], cursor: inout Int) throws -> String? {
        guard cursor < bytes.count else { return nil }
        let start = cursor
        while cursor < bytes.count && bytes[cursor] != UInt8(ascii: "\n") {
            cursor += 1
        }
        let end = cursor
        if cursor < bytes.count {
            cursor += 1 // consume LF
        }
        guard let line = String(bytes: bytes[start..<end], encoding: .utf8) else {
            throw VaultError.corruptTree("tree line is not utf-8")
        }
        return line
    }
}
