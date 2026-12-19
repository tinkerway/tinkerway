import Foundation

struct ManifestEntry: Equatable, Sendable {
    let id: NoteID
    let capturedAt: UInt64
}

struct Manifest: Equatable, Sendable {
    static let fileName = "manifest"
    static let magic = "TWMANIFEST"
    static let currentVersion: UInt32 = 1
    static let aeadID = "aes-256-gcm"

    var version: UInt32
    var aead: String
    var notes: [ManifestEntry]

    static func empty() -> Manifest {
        Manifest(version: currentVersion, aead: aeadID, notes: [])
    }
}

enum ManifestCodec {
    static func render(_ manifest: Manifest) -> Data {
        var out = "\(Manifest.magic) \(manifest.version) \(manifest.aead)\n"
        for entry in manifest.notes {
            out += "\(entry.id.rawValue) \(entry.capturedAt)\n"
        }
        return Data(out.utf8)
    }

    static func parse(_ data: Data) throws -> Manifest {
        guard let text = String(data: data, encoding: .utf8) else {
            throw VaultError.corruptManifest("manifest is not utf-8")
        }
        let nonEmptyLines = splitRustLines(text).filter { !isAllUnicodeWhitespace($0) }
        guard let header = nonEmptyLines.first else {
            throw VaultError.corruptManifest("empty manifest")
        }
        let parts = splitUnicodeWhitespace(header)
        guard let magic = parts.first else {
            throw VaultError.corruptManifest("missing magic")
        }
        guard magic == Manifest.magic else {
            throw VaultError.corruptManifest("bad magic \(magic)")
        }
        guard parts.count >= 2 else {
            throw VaultError.corruptManifest("missing version")
        }
        guard let version = UInt32(parts[1]) else {
            throw VaultError.corruptManifest("bad version")
        }
        guard version == Manifest.currentVersion else {
            throw VaultError.corruptManifest("unsupported version \(version)")
        }
        guard parts.count >= 3 else {
            throw VaultError.corruptManifest("missing aead")
        }
        let aead = parts[2]
        guard aead == Manifest.aeadID else {
            throw VaultError.corruptManifest("unsupported aead \(aead)")
        }

        var entries: [ManifestEntry] = []
        entries.reserveCapacity(max(0, nonEmptyLines.count - 1))
        for line in nonEmptyLines.dropFirst() {
            let cols = splitUnicodeWhitespace(line)
            guard let idString = cols.first else {
                throw VaultError.corruptManifest("note missing id")
            }
            let id = try NoteID(parsing: idString)
            let capturedAt: UInt64 = (cols.count >= 2 ? UInt64(cols[1]) : nil) ?? 0
            entries.append(ManifestEntry(id: id, capturedAt: capturedAt))
        }
        return Manifest(version: version, aead: aead, notes: entries)
    }
}
