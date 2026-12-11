# Capture, stream, and nest

The writing field is the live thought. Send seals it into an immutable **input stream**. Convert turns a queued capture into a derived node in the **tree**. The two layers stay separate: history of everything sent, then the organized nest on top. You cannot change an older line.

## Flows

1. **Write** — Type in the field at the bottom. **Shift+Enter** inserts a newline; the field grows with the text. Nothing is sealed until you **Send**.
2. **Send** — **Enter** or the arrow button seals the thought into the vault and appends it to **Stream**. The raw `.tw` file is not rewritten after that.
3. **Stream** — The Stream tab is the full chronological history. **Queued** means unprocessed. **Organized** means a derived node exists. Click a queued row to read the original; **Convert** runs the processor. Click an organized row (or **Show in tree**) to jump to that node in Tree. **Original** still opens the immutable source.
4. **Convert** — On a queued stream row, **Convert** runs the single-pass processor (title, whitespace, dates) and places a root node in the tree. The stream row stays, now badged **Organized**. Convert again on the same capture is a no-op.
5. **Nest** — On a tree row, **+** aims compose at that node (“Add under …”). Send captures a new note, converts it, and appends it as an ordered child. **→** indents under the previous sibling; **←** outdents to the parent’s level.
6. **Read** — Click a queued stream row or a tree title. The modal shows the immutable original text, labeled Original. **Esc** or the close control dismisses it. **Esc** with compose aimed at a parent cancels that aim.
7. **Collapse** — The disclosure control hides or shows children. Compose stays pinned at the bottom. **Stream** / **Tree** in the header switches layers.

## One source of structure

Structure and metadata (ids, titles, parent/child order) must not be **double-owned** by freeform text **and** UI widgets unless there is an explicit validation path that keeps them consistent.

- The vault owns ids and ciphertext. Raw notes store verbatim text. Titles live on derived nodes, produced by the processor.
- Stream and tree decrypt after unlock — not from plaintext filenames.
- Nesting is stored only in the encrypted node tree index, never by moving `.tw` files.
- The stream is append-only. Organizing a capture links a node; it does not remove the capture from history.

Do not let the UI and a hand-edited export silently diverge on the same facts (export is a separate pipe).
