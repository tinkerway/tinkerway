# Architecture

Normative layout for the Tinkerway Mac app.

## Where things are going

- **Vault core: a Swift package.** [`packages/TinkerwayVault`](../packages/TinkerwayVault/) owns encryption, the format v1 files, capture, Convert, the Stream and the Tree. It has **no UI code**. Its public API returns notes and nodes, **never** the master key.
- **Mac app: SwiftUI** (not built yet). It will call the vault package directly. No webview, no IPC layer between UI and vault.
- **Reference: the Rust crate and the Tauri app stay.** [`crates/tinkerway-vault`](../crates/tinkerway-vault/) and [`apps/tinkerway-tauri`](../apps/tinkerway-tauri/) are kept in the repo, still build, and still run. They define format v1: the Swift package must read and write the same files byte for byte. The format is written down in [vault-format.md](./vault-format.md), and the Rust-made test vaults in [`fixtures/vault-v1/`](../fixtures/vault-v1/) check both.

## Vault package shape

```text
packages/TinkerwayVault/
  Sources/TinkerwayVault/           # format, crypto, notes, tree, stream, convert
                                    #   Foundation + CryptoKit only
  Sources/TinkerwayVaultKeychain/   # thin: Keychain key + default vault folder
                                    #   Foundation + Security
  Tests/                            # XCTest, reads fixtures/vault-v1
```

- The format, crypto and tree code makes **no SwiftUI, iCloud or Keychain calls**. CI fails if `Sources/TinkerwayVault` imports SwiftUI, AppKit, UIKit, Security or CloudKit.
- Keychain and file-location code stay in the thin `TinkerwayVaultKeychain` module, so the core can be tested without a Keychain or a real vault folder.
- The vault folder is a parameter; it defaults to today's path, `~/Library/Application Support/ai.tinkerway.app/vault/`.
- The master key is `package` access only: it never leaves the Swift package and is never logged.
- Correctness for vault and domain must be testable **without** a display (as [DiskTree](https://github.com/tobi/disktree) does).

## Repo shape

```text
packages/
  TinkerwayVault/      # Swift vault core (the way forward) — NO UI
crates/
  tinkerway-vault/     # Rust vault crate — reference for format v1
apps/
  tinkerway-tauri/     # Tauri 2 + HTML/CSS/JS — reference app, still runs
fixtures/
  vault-v1/            # test vaults made by the Rust crate, fixed test key
```

Cargo workspace members (and defaults) stay `apps/tinkerway-tauri` and `crates/tinkerway-vault`.

## Notes vs nodes

- A **Note** is an immutable capture (`id`, `raw_text`, `captured_at`) sealed in `notes/<id>.tw`. After capture the file is never moved or rewritten.
- The **Stream** is every note in chronological order, each marked **Queued** or **Organized** (linked node id + title). Conversion does not drop a capture from the Stream.
- A **Node** is a derived view (`id`, `title`, `parent_id`, `child_ids`, `source_note_id`, `created_at`). Nesting lives only in the separate encrypted `tree.tw` index.
- Conversion is a single pass through a `NoteProcessor`. The default processor is deterministic (title, whitespace, dates). An LLM pass can replace it later without changing storage or UI.

The UI keeps two layers: **Stream** (immutable history) and **Tree** (organized nest).

## What not to do

- Expose the master key, key hex, or raw key material outside the vault package, or log it.
- Mutate or relocate a raw `.tw` note after capture.
- Put structure anywhere but `tree.tw` (no folders of notes, no titles inside note files).
- Call SwiftUI, Keychain or iCloud APIs from the format, crypto or tree code.
- Change format v1 without a new version and an explicit decision.
- Remove the Rust crate or Tauri app while they are the format reference.
- Add another UI stack, a third-party Swift package, agents, cloud sync, or automatic reorganization without an explicit decision.

## Run

- Swift vault tests: [`packages/TinkerwayVault/README.md`](../packages/TinkerwayVault/README.md).
- Reference Tauri app: [`apps/tinkerway-tauri/README.md`](../apps/tinkerway-tauri/README.md).
