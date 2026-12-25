# Mac workspace: the outline

Tinkerway's Mac app (`apps/tinkerway-mac`) is one nested **Outline** of projects and work that you type into directly, like an outliner. There is no separate capture box, stream, or global capture shortcut.

## Workspace layout

- **Outline (the whole window):** Click any row and type to change its title. **Return** saves the row and opens a new one below it (its first child when its children show, else its next sibling). **Tab** and **Shift-Tab** indent and outdent; outdenting places the row right after its old parent. **↑**/**↓** move the cursor between rows (within a wrapped title first). **⌥⌘↑**/**⌥⌘↓** reorder siblings, **⌘↑**/**⌘↓** fold and unfold, **⌫** in an empty row removes it, and **Esc** stops editing. A new row is saved once it has text; leaving it empty discards it. **New project** (or an empty outline) opens a top-level row. A strip at the bottom of the window lists these keys.
- **Zoom:** click a row's bullet, or press **⌘]**, to zoom into it. The node becomes the page: a breadcrumb (Outline › parents) to go back, its title in large type (edit it in place; Return adds the first item inside), its original capture if it has one, and an AI agents line with **Share with Agents** or **Stop Sharing**. Its children are the outline, and every typing key works as usual, but Shift-Tab can't move a row out of the zoomed node. **⌘[** zooms out one level. If the zoomed node is deleted the view falls back to its parent, and the app reopens where you were zoomed. The fold arrow left of each bullet folds and unfolds as before.
- **Row menu (⋯ or right-click):** **Move Up**/**Move Down**, **Move To** (a picker of every parent outside the node's own branch), **Share with Agents**/**Stop Sharing with Agents**, and **Delete**. Deleting promotes the node's children into its place.
- **Original capture:** older vaults hold nodes made from captures. Such a node shows the capture's words under its title while it is selected, when they say more than the title. Renaming changes only the node title, never the capture. Captures that were never placed in the outline stay sealed in the vault but are no longer shown.
- **Header:** the **Agents on/off** pill opens Agent Access (shared branch, access log, setup commands).

## One source of structure

Structure and metadata (IDs, titles, parent/child order) must not be double-owned by freeform text and UI widgets unless an explicit validation path keeps them consistent.

- `TinkerwayVault` owns IDs and ciphertext. Raw notes store verbatim text; titles and nesting live only in encrypted `tree.tw`.
- Captures and the outline decrypt in memory after unlock, never from plaintext filenames on disk.
- Captures are append-only. Organizing a capture links a node; it never rewrites or removes the capture. The app no longer creates captures; typing in the outline creates and renames nodes only.
- Do not let the UI and a hand-edited export silently diverge on the same facts (Markdown export in Step 4 is a separate pipe).
