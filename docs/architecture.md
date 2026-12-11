# Architecture

Normative layout for the tinkerway desktop app.

## Tauri is the UI shell

[Tauri 2](https://v2.tauri.app/) owns the window and system webview. Domain logic, vault IO, paths, and crypto live in **plain Rust crates** with **no webview or Tauri types** in their public APIs. The shell calls vault APIs through `#[tauri::command]` handlers and returns note/node DTOs only — **never** the master key.

## No Rails-like native framework

There is no batteries-included “Rails for desktop.” Web stacks (Loco, Axum+ORM, etc.) are the wrong shape for the vault. Good defaults = **Cargo workspace discipline** plus small, approved crates — not an application framework.

## Workspace shape (DiskTree-style)

```text
crates/
  tinkerway-vault/     # encrypt, immutable notes, node tree, processor, Keychain — NO UI
apps/
  tinkerway-tauri/     # ship binary — Tauri 2 + plain HTML/CSS/JS
```

Mirror [DiskTree](https://github.com/tobi/disktree): correctness for vault/domain must be testable **without** a display or WebView. Prefer modules inside the vault crate over premature micro-crates.

Workspace members (and defaults) are `apps/tinkerway-tauri` and `crates/tinkerway-vault`.

## Notes vs nodes

- A **Note** is an immutable capture (`id`, `raw_text`, `captured_at`) sealed in `notes/<id>.tw`. After capture the file is never moved or rewritten.
- The **input stream** is every note in chronological order, each marked **Queued** or **Organized** (linked `node_id` + title). Conversion does not drop a capture from the stream.
- A **Node** is a derived view (`id`, `title`, `parent_id`, `child_ids`, `source_note_id`, `created_at`). Nesting lives in a separate encrypted `tree.tw` index.
- Conversion is a single pass through a `NoteProcessor` trait. The default processor is deterministic (title, whitespace, dates). An LLM pass can replace it later without changing storage or UI.

The UI keeps two layers: **Stream** (immutable history) and **Tree** (organized nest).

## What not to do

- Pass the master key, key hex, or raw key material through IPC / into the webview.
- Mutate or relocate a raw `.tw` note after capture.
- Put vault seal/open in long-lived frontend state beyond unlocked session DTOs.
- Structure the notes product as an HTTP/ORM “model layer.”
- Add another UI stack (React/SvelteKit, a second shell) without an explicit decision.
- Ship agents, cloud sync, or automatic reorganization in this slice.

## Run

How to build and run: [`apps/tinkerway-tauri/README.md`](../apps/tinkerway-tauri/README.md).
