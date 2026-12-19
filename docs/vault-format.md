# Vault format v1

This is the on-disk format read and written by [`packages/TinkerwayVault`](../packages/TinkerwayVault/), described closely enough to build a reader from this page alone.

Frozen format v1 test vaults with a fixed test key live in [`fixtures/vault-v1/`](../fixtures/vault-v1/) (see [`fixtures/README.md`](../fixtures/README.md)).

## 1. Folder layout

```text
~/Library/Application Support/ai.tinkerway.app/
  vault/                # the vault root
    manifest            # plaintext: which captures exist, in capture order
    notes/
      <note id>.tw      # one encrypted, immutable capture per file
    tree.tw             # encrypted: every node and all nesting
```

- The default vault root on macOS is `~/Library/Application Support/ai.tinkerway.app/vault/` (`VaultLocation.defaultRoot`, overridable for tests or custom vaults).
- `notes/` and `manifest` are created when a vault is opened and they are missing. A new `manifest` holds only its header line.
- `tree.tw` exists only after the first node is created. A missing `tree.tw` means an empty tree.
- Files are written atomically (write to a temporary file in the same folder, then rename over the target). Temporary names are not part of the format; readers ignore any file they do not expect.
- Nothing else is stored in the vault folder. The key is never in it.

## 2. Shared conventions

| Thing | Rule |
| --- | --- |
| Note id, node id | 16 random bytes written as 32 lowercase hex characters. On read: surrounding whitespace is trimmed, exactly 32 ASCII hex digits are required (either case), and the id is lowercased. Anything else is an invalid id. |
| Timestamps | Unix time in whole seconds, unsigned 64-bit. |
| Decimal numbers in text | ASCII digits, optional leading `+`, no sign otherwise, must fit the type (u32, u64 or usize). Writers write plain digits. |
| Whitespace | The Unicode `White_Space` property, not just ASCII. "Split on whitespace" drops empty pieces. |
| Text | UTF-8, validated strictly. Invalid UTF-8 fails. A byte order mark is kept as text, not stripped. |
| Byte order | Big-endian for every binary integer. |

## 3. The key

- One 32-byte AES-256 key encrypts every `.tw` file in the vault.
- It is created at random (from the OS random source) the first time a fresh vault is unlocked and no key exists. If vault files already exist on disk and no key is found in Keychain, opening fails and never overwrites the existing vault with a new key.
- **macOS:** a generic password in the user's login keychain (the file-based keychain, not the data protection keychain), accessed via Apple's Security framework (`SecItemCopyMatching` / `SecItemAdd`):
  - service: `ai.tinkerway.app`
  - account: `vault-master-key`
  - value: the key as 64 lowercase hex characters, UTF-8, no newline.
  - Readers accept surrounding whitespace and upper-case hex. Anything that does not decode to exactly 32 bytes is an error.
- If a vault's Keychain item was originally created by an earlier build, macOS may prompt once to allow the new binary to read it.

## 4. The `.tw` envelope

Every `notes/<id>.tw` and `tree.tw` is one envelope:

| Offset | Length | Content |
| --- | --- | --- |
| 0 | 4 | Magic `TW01` (ASCII `54 57 30 31`) |
| 4 | 12 | Nonce |
| 16 | n | AES-256-GCM ciphertext of the payload (same length as the payload) |
| 16 + n | 16 | AES-256-GCM authentication tag |

- Cipher: AES-256-GCM with a 96-bit nonce and a 128-bit tag. **No associated data.**
- A new random nonce is drawn for every seal. Sealing the same payload twice gives different files.
- The envelope is exactly `TW01` followed by CryptoKit's "combined" form (`nonce | ciphertext | tag`).
- Opening:
  1. Shorter than 32 bytes (4 + 12 + 16), or the first 4 bytes are not `TW01`: invalid envelope.
  2. Otherwise decrypt and check the tag with the vault key. A wrong key, or any changed byte after the magic, fails authentication.
- There is no version byte, no key id and no length field beyond the magic. The payload type is known from the file name.

## 5. The manifest (`manifest`)

Plaintext UTF-8. It lists every capture by id and time, in capture order. It never contains note text.

```text
TWMANIFEST 1 aes-256-gcm\n
<note id> <captured_at>\n
<note id> <captured_at>\n
...
```

Example:

```text
TWMANIFEST 1 aes-256-gcm
b01fd4738b55594594d9e7d16d124c1a 1797669968
fcf4f222f2c6da2aa59d2e683303818b 1797669968
```

Writing: exactly the shape above. Header fields are separated by one space; each entry is `<id> <captured_at>` followed by `\n`. The file ends with `\n`. Capturing a note appends one entry and rewrites the whole file atomically. Entries are never removed or reordered.

Reading:

1. The whole file must be valid UTF-8, or opening fails.
2. Split into lines (on `\n`, dropping one trailing `\r` per line). Skip lines that are empty or only whitespace.
3. The first remaining line is the header. Split it on whitespace:
   - token 1 must be `TWMANIFEST`;
   - token 2 must parse as a u32 (the version). Any value is accepted on read; writers write `1`;
   - token 3 must be `aes-256-gcm`;
   - further tokens are ignored.
4. Every other line is one entry. Split on whitespace:
   - token 1 must be a valid note id, or opening fails;
   - token 2 is `captured_at`. If it is missing or does not parse as a u64, it reads as `0`;
   - further tokens are ignored.
5. Duplicate ids are not rejected. Lookups use the first matching entry.
6. A note exists only if it is in the manifest. A `.tw` file in `notes/` with no manifest entry is ignored.

## 6. Note files (`notes/<id>.tw`)

The file name is the note id followed by `.tw`. Inside the envelope is the note payload. A capture's file is written once and never rewritten, renamed or moved.

### NTE1 payload (written today)

| Offset | Length | Content |
| --- | --- | --- |
| 0 | 4 | Magic `NTE1` (ASCII) |
| 4 | 32 | Note id, 32 ASCII hex characters (lowercase when written) |
| 36 | 8 | `captured_at`, u64 big-endian |
| 44 | rest | The captured text, UTF-8, exactly as typed |

- The text is verbatim: no trimming, no normalization, no line-ending changes. Leading and trailing spaces, blank lines and `\r\n` are all kept.
- Reading: if the payload starts with `NTE1`, it must be at least 44 bytes, the id field must be valid UTF-8 and a valid id, and it must equal the id the note was looked up by (the manifest id). Otherwise the note is invalid. This stops one note's file being passed off as another's.
- `captured_at` comes from the payload. When written, it is the same value as in the manifest entry.

### Older payload (Demo v1, read only)

Any payload that does not start with `NTE1` is read as the first format:

| Offset | Length | Content |
| --- | --- | --- |
| 0 | 4 | `title_len`, u32 big-endian |
| 4 | `title_len` | An old title, UTF-8. Checked, then discarded |
| 4 + `title_len` | rest | The note text, UTF-8 |

- Fewer than 4 bytes, `title_len` running past the end, or invalid UTF-8 in either part: invalid note.
- This payload has no id and no time: `captured_at` comes from the manifest entry.
- Nothing writes this payload any more.

### Captures

- Text made only of whitespace (including the empty string) is refused.
- A capture picks a new random id, takes `captured_at` from the clock, writes `notes/<id>.tw` (failing if the file already exists), then appends to the manifest.

## 7. The tree (`tree.tw`)

Inside the envelope is the tree payload, TWTREE v1. It is UTF-8 text with length-prefixed titles, so titles may contain new lines. All structure (which node is where, and in what order) lives only here.

### Layout

```text
TWTREE 1\n
R[ <root id>]...\n
then, for each node, sorted by node id (ascending, byte order):
N <id> <created_at> <source note id or -> <parent id or -> <child count>[ <child id>]...\n
<title length in bytes>\n
<title bytes>\n
```

- `R` is followed by the root node ids in display order, each preceded by one space. With no roots the line is just `R`.
- `<source note id or ->` is a 32-character note id for a capture-derived node, or `-` for a node created directly in the outline without a source capture (Step 2 extension; fully backward-compatible with all earlier v1 vaults).
- `<parent id or ->` is `-` for a root node.
- `<child count>` is the number of child ids that follow on the same line, in display order.
- `<title length in bytes>` is the UTF-8 byte length of the title, in decimal.
- The title bytes are followed by one `\n`, including after the last node.
- An empty tree is exactly `TWTREE 1\nR\n` (11 bytes).

Example: one direct project root with one capture-derived child whose title has a new line (`<A>`, `<B>`, `<n2>` stand for 32-character ids, with `<A>` sorting before `<B>`):

```text
TWTREE 1
R <A>
N <A> 1797669968 - - 1 <B>
9
Groceries
N <B> 1797669968 <n2> <A> 0
39
Two-line title
second line of the title
```

The second title is `Two-line title\nsecond line of the title`: 14 + 1 + 24 = 39 bytes. A reader takes the next 39 bytes as the title whatever they contain, then expects `\n`.

### Reading

1. The whole payload must be valid UTF-8.
2. "Read a line" means: take bytes up to the next `\n` (or to the end) and move past the `\n`. No `\r` is stripped here.
3. Header line, split on whitespace: `TWTREE`, then a u32 version that must be `1`. Further tokens are ignored. A missing header line fails as an empty tree.
4. Roots line, split on whitespace: first token `R`, then zero or more node ids, each of which must be valid.
5. While bytes remain:
   1. Read a line. If it is empty or only whitespace, skip it.
   2. Split on whitespace. Tokens: `N`, id, `created_at` (u64), source note id (`-` or a valid note id), parent (`-` or a valid node id), child count, then exactly that many child ids. Too few or any extra token fails.
   3. Read the next line, trim it, parse it as the title byte length.
   4. Fail if that many bytes do not remain. Take exactly that many bytes as the title.
   5. If bytes remain, the next byte must be `\n`; skip it.
   6. If the same node id appears twice, the later block replaces the earlier one.
6. Validate the whole tree, failing on any of:
   - a root id listed twice, a root id with no node, or a root whose node has a parent;
   - a node with no parent that is not in the root list;
   - a node whose parent does not exist, or whose parent does not list it as a child;
   - a listed child that does not exist, or whose parent is not this node.
7. Cycles are not checked when the file is read. Listing the tree walks from the roots and fails on a cycle or a missing node.

A title length that ends inside a multi-byte UTF-8 character is reported as a corrupt tree.

### Writing

The tree is rendered exactly as in "Layout", sealed in a new envelope with a new nonce, and written over `tree.tw` atomically. Every change to the tree rewrites the whole file.

### Opening a vault

If `tree.tw` exists, it is opened while opening the vault. A wrong key, a changed byte or a corrupt tree makes the whole vault fail to open. Notes are opened one at a time, later.

## 8. Operations

How `TinkerwayVault` changes files. None of these rewrite or move a note file.

| Operation | Files written |
| --- | --- |
| Capture | new `notes/<id>.tw`, then `manifest` |
| Convert a capture | `tree.tw`: a new root node, appended to the end of the root list. Converting a capture that already has a node returns that node and writes nothing. |
| Create node directly | `tree.tw`: a new node with `source note id` set to `-`, appended to the end of `parent`'s children (or the root list when `parent` is nil). Touches neither `notes/` nor `manifest`. |
| Add under a node | new `notes/<id>.tw`, `manifest`, then `tree.tw`: a new node appended to the end of the parent's children. Fails before capturing if the parent does not exist. |
| Reparent | `tree.tw`: the node is removed from its old parent (or the root list) and appended to the end of the new parent's children (or the root list). Moving a node under itself or under its own descendant is refused. Moving it to the parent it already has changes nothing in the tree. |
| Move to a position | `tree.tw`: the node is removed from its old parent (or the root list) and inserted at `index` in the new parent's children (or the root list). `index` counts positions with the node already removed; below 0 means first, past the end means last. Moving within the same parent reorders siblings. The same cycle rules as reparent apply. If the tree would not change, nothing is written. |
| Rename a node | `tree.tw`: the node's title is replaced with the new title, trimmed of surrounding whitespace. An empty title is refused. The source capture keeps its words. If the title is unchanged, nothing is written. |
| Delete a node | `tree.tw`: the node is removed, and its children, in order, take its place in its parent's children (or the root list), with their parent set to the deleted node's parent. Its source capture stays in `notes/` and `manifest`, and shows as queued in the stream again. |

A new node gets a new random id, `created_at` from the clock, a title, no children, and either `source note id` set to its capture or `-` when created directly. One capture has at most one node; any number of direct nodes may have `-`.

### The stream

The stream is every manifest entry, read and sorted oldest first by `captured_at`, ties kept in manifest order. A capture is **organized** if some node has it as its source note, and **queued** otherwise. A note that cannot be read (missing file, wrong key, changed byte) is still listed with empty text, `isReadable = false`, and the manifest's `captured_at`.

### Title rules of the default processor

Convert stores a title on the new node; the capture keeps its words (`DefaultNoteProcessor` in `Processor.swift`):

1. Split the text into lines (on `\n`, dropping one trailing `\r`), trim each, and take the first non-empty one (or the empty string).
2. Split it on whitespace and join with single spaces.
3. Rewrite dates: `YYYY-M-D` or `YYYY/M/D` (4-digit year, 1–2 digit month 1–12, 1–2 digit day 1–31, the same separator twice, no ASCII digit right before or after) becomes `YYYY-MM-DD`.
4. If the result is empty, the title is `Untitled`.
5. Keep the first 8 words, joined with single spaces. If that is longer than 60 Unicode scalars, keep the first 57 and add `…`. If there were more than 8 words, add `…` (so both can apply).

## 9. Known gaps of v1

These are properties of format v1 as it exists, kept as-is for compatibility. Format v2 is out of scope here.

1. **The `TW01` header isn't authenticated.** The magic is checked on read but is not part of the AES-GCM associated data (there is none). The envelope also does not bind the file's role or name: nothing in a `tree.tw` envelope says it is a tree. NTE1 note payloads carry their own id, which covers swapping one note file for another, but not the older payload.
2. **The envelope has no key id or version.** A reader cannot tell which key sealed a file, or which envelope version it is, except by trying to open it. Changing the key or the cipher needs a new magic or a side channel.
3. **One key encrypts everything.** Every note and the tree use the same master key, with random 96-bit nonces. There is no per-file or per-purpose key, and no way to rotate the key without re-sealing every file (which would also rewrite the "never rewritten" captures).
4. **Every tree change rewrites the single `tree.tw`.** Convert, add under, reparent, move, rename and delete each re-render and re-seal the whole tree. Cost grows with the number of nodes, and two writers (for example two devices syncing the folder) can only conflict on one file, last write wins.

Smaller things noticed while writing this page:

- The `manifest` is plaintext: anyone with the folder sees how many captures exist, their ids and their times. Note text is never in it.
- Nothing detects a whole file being rolled back to an older valid version (for example an older `tree.tw`), or a manifest entry being removed.
- The manifest version number is not checked on read.
