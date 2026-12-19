# Vault format v1

Exact on-disk specification for Tinkerway vault format v1. A conforming reader or writer in any language (Swift, Rust, or a future port) can be implemented from this document alone and verified against the test vectors in [`fixtures/vault-v1/`](../fixtures/vault-v1/).

Format v1 is the format written by `crates/tinkerway-vault` and read and written byte for byte by `packages/TinkerwayVault`.

## Invariants

- **Note bodies and the node tree are ciphertext at rest.** Every `.tw` file is an AES-256-GCM envelope. Only the `manifest` (note IDs and capture timestamps) is plaintext.
- **Captures are immutable.** Once `notes/<id>.tw` is written, it is never rewritten, renamed, or moved. Organizing a capture adds a node in `tree.tw` without touching the note file.
- **The master key never lives in the vault folder or UI code.** It stays in the OS keystore and inside the vault core.

## Folder layout

A vault lives in a single root directory (`<vault_root>`):

```text
<vault_root>/
  manifest              # Plaintext UTF-8 index of note IDs and capture timestamps
  notes/
    <note_id>.tw        # Encrypted immutable note (TW01 envelope -> NTE1 or legacy payload)
  tree.tw               # Encrypted derived node tree (TW01 envelope -> TWTREE 1 payload); optional
```

### Default locations

The vault core accepts `<vault_root>` as a parameter. Default locations by platform:

- **macOS:** `~/Library/Application Support/ai.tinkerway.app/vault/`
- **Linux (reference crate):** `~/.local/share/ai.tinkerway.app/vault/` (XDG data home)

### Atomic writes

Every file write (`manifest`, `notes/<id>.tw`, `tree.tw`) writes the full file contents to a sibling temporary file `<filename>.tmp` in the same directory and renames it atomically onto `<filename>`.

A new note file `notes/<id>.tw` must fail with an error if the destination path already exists.

## Identifiers

`NoteId` and `NodeId` share the same representation:

- **Generation:** 16 cryptographically random bytes encoded as 32 lowercase ASCII hexadecimal characters (`0`–`9`, `a`–`f`).
- **Parsing:** trim leading and trailing whitespace, require exact length 32, require every character to be an ASCII hex digit (`0`–`9`, `a`–`f`, `A`–`F`), and normalize to lowercase. Reject any other input.

## Master key and OS keystore

- **Key material:** 32 random bytes (256-bit AES key).
- **Encoding:** 64 lowercase ASCII hexadecimal characters (UTF-8). Decoding trims leading and trailing whitespace, accepts uppercase or lowercase ASCII hex digits, requires an even length, and requires the decoded output to be exactly 32 bytes.
- **macOS Keychain item:**
  - Class: Generic Password (`kSecClassGenericPassword`)
  - Service (`kSecAttrService`): `ai.tinkerway.app`
  - Account (`kSecAttrAccount`): `vault-master-key`
  - Value (`kSecValueData`): UTF-8 bytes of the 64-character hex string
- **Linux reference crate fallback:** uses OS Secret Service / keyutils under the same service and account; if unavailable in headless environments, falls back to a `0600` file at `~/.local/share/ai.tinkerway.app/master-key`. macOS never uses a file fallback.
- **Safety rule on unlock:** if the Keychain item cannot be read (access denied, locked, corrupted, or missing while `manifest`, `tree.tw`, or any `notes/*.tw` file already exists in `<vault_root>`), unlock must fail with an error and **never** generate or store a new key over an existing vault. A new key may only be generated and stored when the item does not exist and the vault directory has no existing vault files.

## Encrypted envelope (`.tw`)

Both `notes/<id>.tw` and `tree.tw` use the `TW01` binary envelope:

| Offset | Length | Field | Description |
| --- | --- | --- | --- |
| `0` | `4` | Magic | ASCII bytes `TW01` (`0x54 0x57 0x30 0x31`) |
| `4` | `12` | Nonce | 96-bit cryptographically random AES-GCM nonce, fresh per seal |
| `16` | `N` | Ciphertext | AES-256-GCM ciphertext (`N` = plaintext byte length, may be `0`) |
| `16 + N` | `16` | Tag | 128-bit AES-GCM authentication tag |

- **Cipher:** AES-256-GCM with empty associated authenticated data (AAD = `""`).
- **Minimum valid envelope length:** `32` bytes (`4 + 12 + 16`).
- **CryptoKit equivalence:** `AES.GCM.SealedBox.combined` lays out `nonce (12) || ciphertext (N) || tag (16)`, so a `TW01` envelope is `Data("TW01".utf8) + sealedBox.combined`.
- **Error conditions:**
  - Reject envelopes shorter than `32` bytes or whose first 4 bytes are not `TW01` as an invalid envelope.
  - Reject envelopes that fail AES-GCM authentication (wrong key, modified nonce, modified ciphertext, or modified tag) as a decryption failure.

## Manifest (`manifest`)

Plaintext UTF-8 text using LF (`0x0A`) line endings.

### Format

Line 1 (header):

```text
TWMANIFEST 1 aes-256-gcm
```

Subsequent lines (one per captured note, in append order):

```text
<note_id> <captured_at>
```

- `<note_id>`: 32-character lowercase hex `NoteId`.
- `<captured_at>`: unsigned 64-bit decimal Unix timestamp in seconds (`u64`).

### Initialization and parsing rules

- When opening a vault whose `manifest` file does not exist, create `<vault_root>/notes/` and write an empty manifest:
  ```text
  TWMANIFEST 1 aes-256-gcm\n
  ```
- When parsing, ignore empty or whitespace-only lines.
- Split the header on whitespace:
  - Token 1 must equal `TWMANIFEST`.
  - Token 2 must parse as a decimal `u32` version (`1` in format v1).
  - Token 3 must equal `aes-256-gcm`.
- For each remaining non-empty line, split on whitespace:
  - Token 1 must parse as a valid `NoteId`.
  - Token 2 parses as decimal `u64` `captured_at` (if missing or unparseable, the reference Rust reader defaults to `0`; writers always write the decimal timestamp).

## Note payload (`notes/<id>.tw`)

Decrypting `notes/<id>.tw` yields a note payload. Captures whose text consists solely of Unicode whitespace are rejected before encoding.

### Current format (`NTE1`)

Used by all v1 writers:

| Offset | Length | Field | Description |
| --- | --- | --- | --- |
| `0` | `4` | Magic | ASCII bytes `NTE1` (`0x4E 0x54 0x45 0x31`) |
| `4` | `32` | `id` | 32 ASCII bytes of the note's lowercase hex `NoteId` |
| `36` | `8` | `captured_at` | Big-endian unsigned 64-bit Unix timestamp in seconds |
| `44` | `M` | `raw_text` | Verbatim UTF-8 text to the end of the payload (`M >= 0`) |

- Minimum payload length: `44` bytes.
- Validation on read:
  - Bytes `4..36` must be valid UTF-8, parse as a valid `NoteId`, and match the expected `NoteId` from the manifest/filename. A mismatch is an error.
  - Bytes `44..` must be valid UTF-8.
  - `captured_at` is taken from bytes `36..44` inside the decrypted payload.
- `raw_text` is preserved verbatim, including leading/trailing spaces and newlines.

### Legacy Demo v1 format (read-only compatibility)

Notes created before `NTE1` do not begin with `NTE1`. Readers accept them for backward compatibility; writers never emit this format.

| Offset | Length | Field | Description |
| --- | --- | --- | --- |
| `0` | `4` | `title_len` | Big-endian unsigned 32-bit byte length of the legacy title |
| `4` | `title_len` | `title` | UTF-8 title bytes (validated as UTF-8, then ignored) |
| `4 + title_len` | `M` | `raw_text` | UTF-8 note body to the end of the payload |

- Reject payloads shorter than `4` bytes, where `4 + title_len > payload.len`, or where either slice is invalid UTF-8.
- Because the legacy payload carries no embedded ID or timestamp, `id` and `captured_at` come from the manifest entry.

## Tree payload (`tree.tw`)

`tree.tw` is optional. If `tree.tw` does not exist on disk, the vault has an empty tree (`root_ids = []`, `nodes = {}`).

When present, decrypting `tree.tw` yields UTF-8 text using LF (`0x0A`) line endings.

### Format

```text
TWTREE 1
R <root_id_1> <root_id_2> ...
N <node_id> <created_at> <source_note_id> <parent_id_or_dash> <child_count> <child_id_1> ... <child_id_k>
<title_utf8_byte_len>
<title_utf8_bytes>
```

1. **Header line:** `TWTREE 1\n`.
   - Magic must equal `TWTREE`.
   - Version must parse as `u32` and equal `1`. Any other version is rejected.
2. **Roots line:** `R\n` (when empty) or `R <root_id_1> <root_id_2> ...\n`.
   - Tag must equal `R`.
   - Zero or more space-separated `NodeId` values in display order.
3. **Node records:** zero or more records. Writers emit node records sorted lexicographically by ASCII `node_id` for deterministic output. Readers ignore empty or whitespace-only lines between records. Each record has three parts:
   - **Metadata line:**
     `N <node_id> <created_at> <source_note_id> <parent_id_or_dash> <child_count>[ <child_id_1> ... <child_id_k>]\n`
     - Tag must equal `N`.
     - `<node_id>`: 32-hex `NodeId`.
     - `<created_at>`: decimal `u64` Unix timestamp in seconds.
     - `<source_note_id>`: 32-hex `NoteId` of the immutable source capture.
     - `<parent_id_or_dash>`: literal `-` when the node is a root, otherwise its parent's 32-hex `NodeId`.
     - `<child_count>`: decimal unsigned integer count of children.
     - Exactly `<child_count>` space-separated 32-hex child `NodeId` values in display order. Missing or extra tokens are rejected.
   - **Title byte-length line:**
     `<title_utf8_byte_len>\n`
     - Decimal unsigned integer equal to the exact **UTF-8 byte length** of the title (not character count or UTF-16 code units).
   - **Title bytes and delimiter:**
     - Exactly `<title_utf8_byte_len>` raw UTF-8 bytes. Because framing is by byte length, titles may contain `\n` newlines, whitespace, or multi-byte Unicode characters (such as `…` or emoji) verbatim.
     - Writers always append a single LF (`0x0A`) immediately after the title bytes. Readers require that if bytes remain after the title slice, the next byte is `0x0A` and consume it.

### Tree structural validation

After parsing all records, readers validate the tree and reject violations as a corrupt tree:

- `root_ids` contains no duplicates.
- Every ID in `root_ids` exists in `nodes` and has `parent_id == None`.
- Every node with `parent_id == None` is present in `root_ids`.
- Every node with `parent_id == Some(p)` references an existing node `p` whose `child_ids` contains this node's ID.
- Every ID in a node's `child_ids` exists in `nodes` and has `parent_id == Some(node.id)`.
- Walking the forest from `root_ids` must not encounter a cycle.

Mutations (`insert`, `reparent`) preserve these invariants:

- Each `source_note_id` maps to at most one node (`process_note` is idempotent and returns the existing node if already converted).
- `reparent` rejects moving a node under itself or any of its descendants (`Cycle`), and rejects unknown node or parent IDs (`NodeNotFound`). Moving a node appends it to the end of its new parent's `child_ids` (or `root_ids` when moved to root).

## Listing order and default conversion

To keep behavior identical across cores:

- **`list_notes`:** decrypts every manifest entry, sorted **newest first** by `captured_at` descending, tie-breaking by `id` ascending (ASCII).
- **`list_stream`:** every manifest entry, sorted **oldest first** by `captured_at` ascending, tie-breaking by original manifest line order ascending. Each item is marked `Queued` if no node references its `NoteId` as `source_note_id`, or `Organized(node_id, title)` if one does.
- **`DefaultNoteProcessor` (title derivation):**
  1. Split `raw_text` into lines (`\n` or `\r\n`), trim Unicode whitespace from each line, and pick the first non-empty line (or `""` if none).
  2. Collapse runs of Unicode whitespace into single ASCII spaces (`" "`).
  3. Normalize standalone dates `YYYY-M-D` and `YYYY/M/D` (4-digit year, same separator `-` or `/`, month `1`–`12`, day `1`–`31`, not immediately preceded or followed by an ASCII digit) to `YYYY-MM-DD`.
  4. If the resulting line is empty, return `"Untitled"`.
  5. Take at most the first 8 whitespace-separated words joined by `" "`.
  6. If the joined string has more than 60 Unicode scalar values, truncate to the first 57 Unicode scalar values and append `"…"` (`U+2026`).
  7. If the line had more than 8 words, append `"…"` (`U+2026`).

## Test vectors

[`fixtures/vault-v1/`](../fixtures/vault-v1/) holds reference vaults generated by the Rust crate `tinkerway-vault` using a fixed, non-secret test key (`000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f`), exact payload byte vectors, and broken files/vaults that every reader must reject:

- `populated-vault/`: `NTE1` notes, a legacy Demo v1 note, a queued capture, and nested nodes including a title with an embedded newline and multi-byte UTF-8.
- `empty-tree-vault/`: captured notes with no `tree.tw`.
- `broken/`: tampered ciphertext byte, tampered GCM tag byte, bad magic, truncated envelope, mismatched embedded `NoteId`, bad manifest header, unsupported `TWTREE` version, and structurally corrupt tree.
- `vectors.json`: expected values and fixed byte vectors (exact `TW01` envelope with a fixed nonce, exact `NTE1` bytes, exact `TWTREE 1` bytes, exact `manifest` bytes).

## Known gaps of format v1

Format v1 matches the existing Demo v1 vault so current notes open with zero migration. These known limitations are scheduled to be addressed in format v2 (Step 3 of `ROADMAP.md`):

1. **The `TW01` header is not authenticated.** AES-256-GCM uses empty AAD, so the 4-byte `TW01` magic, file path, and file type are not bound into the authentication tag. Swapping `tree.tw` or legacy note envelopes is not caught by the AEAD tag alone (only `NTE1` checks its embedded `NoteId` after decryption).
2. **The envelope has no key ID or separate format version field.** There is no explicit key identifier or structured version header outside the `TW01` magic, which makes key rotation and format evolution rigid.
3. **One key encrypts everything directly.** The single 32-byte master key in Keychain encrypts every note and `tree.tw` directly, with no wrapped data encryption key (DEK) or independent recovery key wrapping.
4. **Every tree change rewrites the single `tree.tw` file.** Because the entire tree lives in one encrypted file, concurrent edits on two synced devices cannot be merged cleanly without a per-node or append-only change log format.
