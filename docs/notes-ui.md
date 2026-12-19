# Mac workspace: outline, stream, and quick capture

Tinkerway's Mac app (`apps/tinkerway-mac`) opens on a nested **Outline** of projects and work, next to an immutable **Stream** of raw captures, plus a global **Quick Capture** panel (`⌥Space`) that works over any app without Accessibility permission.

## Workspace layout

- **Split view:** The left pane holds the active layer (**Outline**, the default, or **Stream**) with the compose dock pinned at the bottom. The right pane shows the detail view for the selected node or capture.
- **Quick Capture (`⌥Space` or menu bar icon):** Opens a floating panel over any app. Its destination menu files the thought into **Stream** as **Queued** or straight under a chosen node, and keeps that choice until changed (**Quick Capture Here** on a node sets it too; a bolt marks it in the outline). **Enter** saves; **Shift+Enter** inserts a newline; **Esc** dismisses. Customize the shortcut in **Settings (`⌘,`)**.
- **Stream:** Chronological history of every capture, marked **Queued** or **Organized**. Click a queued row to inspect the original text or hit **Convert** to derive a root node. Click an organized row (or **Show in outline**) to jump straight to its node.
- **Outline:** WorkFlowy-style nested outline with collapse/expand, **New project**, **Add under (`+`)**, **Indent (`→`)**, and **Outdent (`←`)**. Each node's **⋯** or right-click menu adds **Rename**, **New Node Inside**, **Move Up**/**Move Down** (also `⌥⌘↑`/`⌥⌘↓` on the selected node), **Move To** (a picker of every parent outside the node's own branch), and **Delete**. Deleting promotes the node's children into its place and returns its capture, if any, to Stream as Queued. Nodes can be derived from a capture or created directly as projects or areas (no source capture).
- **Detail pane:** Displays the selected node's breadcrumb and title, **Rename**, **Move To** and **Delete**, plus its immutable **Original capture** when backed by a source note. Renaming changes only the node title, never the capture.

## One source of structure

Structure and metadata (IDs, titles, parent/child order) must not be double-owned by freeform text and UI widgets unless an explicit validation path keeps them consistent.

- `TinkerwayVault` owns IDs and ciphertext. Raw notes store verbatim text; titles and nesting live only in encrypted `tree.tw`.
- Stream and Tree decrypt in memory after unlock, never from plaintext filenames on disk.
- The Stream is append-only. Organizing a capture links a node; it never removes the capture from history.
- Do not let the UI and a hand-edited export silently diverge on the same facts (Markdown export in Step 4 is a separate pipe).
