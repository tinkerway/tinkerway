# Mac workspace: outline, stream, and quick capture

Tinkerway's Mac app (`apps/tinkerway-mac`) pairs a nested **Tree** outline for organizing projects and work with an immutable **Stream** of raw captures, plus a global **Quick Capture** panel (`⌥Space`) that works over any app without Accessibility permission.

## Workspace layout

- **Split view:** The left pane holds the active layer (**Tree** or **Stream**) with the compose dock pinned at the bottom. The right pane shows the read-only detail view for the selected node or capture.
- **Quick Capture (`⌥Space` or menu bar icon):** Opens a floating panel over any app. **Enter** seals the capture into `notes/<id>.tw` and appends it to **Stream** as **Queued**; **Shift+Enter** inserts a newline; **Esc** dismisses. Customize the shortcut in **Settings (`⌘,`)**.
- **Stream:** Chronological history of every capture, marked **Queued** or **Organized**. Click a queued row to inspect the original text or hit **Convert** to derive a root node. Click an organized row (or **Show in tree**) to jump straight to its node in **Tree**.
- **Tree:** WorkFlowy-style nested outline with collapse/expand, **Add under (`+`)**, **Indent (`→`)**, and **Outdent (`←`)**. Nodes can be derived from a capture or created directly as project/area branches (optional `sourceNoteID`, Step 2).
- **Detail pane:** Displays the selected node's breadcrumb and title, plus its immutable **Original capture** when backed by a source note.

## One source of structure

Structure and metadata (IDs, titles, parent/child order) must not be double-owned by freeform text and UI widgets unless an explicit validation path keeps them consistent.

- `TinkerwayVault` owns IDs and ciphertext. Raw notes store verbatim text; titles and nesting live only in encrypted `tree.tw`.
- Stream and Tree decrypt in memory after unlock, never from plaintext filenames on disk.
- The Stream is append-only. Organizing a capture links a node; it never removes the capture from history.
- Do not let the UI and a hand-edited export silently diverge on the same facts (Markdown export in Step 4 is a separate pipe).
