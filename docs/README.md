# Docs

Short normative notes for the Tinkerway Mac app.

| Doc | Topic |
| --- | --- |
| [ROADMAP.md](../ROADMAP.md) | Shared plan, principles, build order, and decisions |
| [architecture.md](./architecture.md) | Swift vault package, SwiftUI Mac app next; Rust crate + Tauri app kept as reference |
| [vault-format.md](./vault-format.md) | Vault format v1, byte by byte: folder, `.tw` envelope, notes, tree, manifest, key, known gaps |
| [data-and-privacy.md](./data-and-privacy.md) | Vault-first privacy, Keychain, export vs sync |
| [notes-ui.md](./notes-ui.md) | Capture a thought, read the stream, convert it, nest it |
| [dev-setup.md](./dev-setup.md) | mise + hk + betterleaks, CI secrets scan, Cursor hooks |

Run the reference Tauri app: [`apps/tinkerway-tauri/README.md`](../apps/tinkerway-tauri/README.md). Test the Swift vault: [`packages/TinkerwayVault/README.md`](../packages/TinkerwayVault/README.md).
