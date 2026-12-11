# Capture and nest

The writing field is the live thought. Send seals it into the inbox as an immutable capture. Convert turns that capture into a derived node in a collapsible tree. Click a node to read the original words. You cannot change an older line.

## Flows

1. **Write** — Type in the field at the bottom. **Shift+Enter** inserts a newline; the field grows with the text. Nothing is sealed until you **Send**.
2. **Send** — **Enter** or the arrow button seals the thought into the vault and puts it in **Inbox**. The raw `.tw` file is not rewritten after that.
3. **Convert** — On an inbox row, **Convert** runs the single-pass processor (title, whitespace, dates) and places a root node in the tree. Convert again on the same capture is a no-op.
4. **Nest** — On a tree row, **+** aims compose at that node (“Add under …”). Send captures a new note, converts it, and appends it as an ordered child. **→** indents under the previous sibling; **←** outdents to the parent’s level.
5. **Read** — Click an inbox row or a tree title. The modal shows the immutable original text, labeled Original. **Esc** or the close control dismisses it. **Esc** with compose aimed at a parent cancels that aim.
6. **Collapse** — The disclosure control hides or shows children. Compose stays pinned at the bottom.

## One source of structure

Structure and metadata (ids, titles, parent/child order) must not be **double-owned** by freeform text **and** UI widgets unless there is an explicit validation path that keeps them consistent.

- The vault owns ids and ciphertext. Raw notes store verbatim text. Titles live on derived nodes, produced by the processor.
- Inbox and tree decrypt after unlock — not from plaintext filenames.
- Nesting is stored only in the encrypted node tree index, never by moving `.tw` files.

Do not let the UI and a hand-edited export silently diverge on the same facts (export is a separate pipe).
