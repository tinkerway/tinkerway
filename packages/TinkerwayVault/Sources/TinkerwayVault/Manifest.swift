import Foundation

/// The plaintext `manifest` file: which captures exist, in capture order.
/// Holds ids and timestamps only, never note text.
///
///     TWMANIFEST <version> aes-256-gcm\n
///     <note id> <captured_at>\n
///     ...
package struct Manifest: Equatable {
    package struct Entry: Equatable {
        package var id: NoteID
        package var capturedAt: UInt64
    }

    package static let fileName = "manifest"
    package static let magic = "TWMANIFEST"
    package static let currentVersion: UInt32 = 1
    package static let aead = "aes-256-gcm"

    package var version: UInt32
    package var aead: String
    package var entries: [Entry]

    package static func empty() -> Manifest {
        Manifest(version: currentVersion, aead: aead, entries: [])
    }

    package func render() -> Data {
        var out = "\(Manifest.magic) \(version) \(aead)\n"
        for entry in entries {
            out += "\(entry.id.rawValue) \(entry.capturedAt)\n"
        }
        return Data(out.utf8)
    }

    package static func parse(_ data: Data) throws -> Manifest {
        guard let text = RustText.strictUTF8(data) else {
            throw VaultError.io("manifest is not valid UTF-8")
        }
        var lines = RustText.lines(RustText.scalars(text))
            .filter { !RustText.trim($0).isEmpty }
            .makeIterator()
        guard let header = lines.next() else {
            throw VaultError.corruptManifest("empty manifest")
        }
        var parts = RustText.splitWhitespace(header).map { RustText.string($0) }.makeIterator()
        guard let magic = parts.next() else { throw VaultError.corruptManifest("missing magic") }
        guard magic == Manifest.magic else { throw VaultError.corruptManifest("bad magic \(magic)") }
        guard let versionText = parts.next() else { throw VaultError.corruptManifest("missing version") }
        // Any version number is accepted on read, as in the Rust crate.
        guard let version = RustText.parseUnsigned(versionText, as: UInt32.self) else {
            throw VaultError.corruptManifest("bad version")
        }
        guard let aead = parts.next() else { throw VaultError.corruptManifest("missing aead") }
        guard aead == Manifest.aead else { throw VaultError.corruptManifest("unsupported aead \(aead)") }

        var entries: [Entry] = []
        while let line = lines.next() {
            let cols = RustText.splitWhitespace(line).map { RustText.string($0) }
            // A missing or unreadable timestamp reads as 0. Extra columns are ignored.
            let capturedAt = cols.count > 1 ? RustText.parseUnsigned(cols[1], as: UInt64.self) ?? 0 : 0
            entries.append(Entry(id: try NoteID(parsing: cols[0]), capturedAt: capturedAt))
        }
        return Manifest(version: version, aead: aead, entries: entries)
    }
}
