# Architecture

Normative layout for the Tinkerway Mac app.

## Stack and boundaries

- **Vault core (`packages/TinkerwayVault`):** Owns encryption, format v1 files, captures, Convert, the Stream, and the Tree. It has **no UI code**. Its public API returns notes and nodes, **never** the master key.
- **Mac app (`apps/tinkerway-mac`):** Native SwiftUI macOS 15+ app calling `TinkerwayVault` directly. Apple frameworks only (`SwiftUI`, `AppKit`, `Carbon`). No webview, no IPC bridge between UI and vault. The local MCP gatekeeper (`AgentGatekeeper` in `TinkerwayMacCore`) answers agents from the app's in-memory tree over a user-only Unix socket; the same binary run with `--mcp` is the stdio relay agents launch.
- **Format spec and vectors:** [vault-format.md](./vault-format.md) describes format v1 byte by byte, and [`fixtures/vault-v1/`](../fixtures/vault-v1/) holds frozen v1 test vaults verified on macOS CI.

## Vault package shape

```text
packages/TinkerwayVault/
  Sources/TinkerwayVault/           # format, crypto, notes, tree, stream, convert
                                    #   Foundation + CryptoKit only
  Sources/TinkerwayVaultKeychain/   # thin: Keychain key + default vault folder
                                    #   Foundation + Security
  Tests/                            # XCTest, reads fixtures/vault-v1
```

- Format, crypto, and tree code makes **no SwiftUI, AppKit, UIKit, iCloud, or Keychain calls**. CI fails if `Sources/TinkerwayVault` imports `SwiftUI`, `AppKit`, `UIKit`, `Security`, or `CloudKit`.
- Keychain and file-location code stay in `TinkerwayVaultKeychain`, so the core tests run without touching the login Keychain or a real vault folder.
- The vault folder is a parameter; it defaults to `~/Library/Application Support/ai.tinkerway.app/vault/`.
- The master key has `package` access only: it never leaves `TinkerwayVault` and is never logged. CI fails if `apps/tinkerway-mac/Sources` imports `CryptoKit` or references `VaultKey`.
- Correctness for vault and domain logic must stay testable **without** a display.

## Repo shape

```text
packages/
  TinkerwayVault/      # Swift vault core — NO UI
apps/
  tinkerway-mac/       # Native SwiftUI macOS 15+ app (TinkerwayMacCore + TinkerwayMac)
fixtures/
  vault-v1/            # Frozen format v1 test vaults with a public test key
docs/                  # Normative specs and privacy rules
site/                  # tinkerway.ai landing page (Cloudflare Worker)
```

## Notes vs nodes

- A **Note** is an immutable capture (`id`, `rawText`, `capturedAt`) sealed in `notes/<id>.tw`. After capture, the file is never moved or rewritten.
- The **Stream** lists every capture in chronological order, each marked **Queued** or **Organized** (linked node ID + title). Conversion never removes a capture from the Stream.
- A **Node** lives in the encrypted `tree.tw` outline (`id`, `title`, `parentID`, `childIDs`, optional `sourceNoteID`, `createdAt`). A node can be created directly (for projects and areas, with `sourceNoteID == nil`) or converted from a capture.
- Conversion runs a single pass through a `NoteProcessor`. `DefaultNoteProcessor` is deterministic (title, whitespace, dates). An on-device or opt-in LLM pass can replace it later without changing storage or UI.

## What not to do

- Expose the master key, key hex, or raw key material outside `TinkerwayVault`, or log it.
- Mutate or relocate a raw `.tw` note after capture.
- Store structure outside `tree.tw` (no folders of notes, no titles inside note files).
- Call SwiftUI, AppKit, Keychain, or iCloud APIs from `Sources/TinkerwayVault`.
- Expose plaintext vault files on disk to sibling apps or AI agents (local MCP access in Step 3 goes through explicit, deny-by-default, logged branch grants hosted inside `apps/tinkerway-mac`).
- Change the vault format without updating `docs/vault-format.md` and `fixtures/vault-v1/` first. Until testers have real data, the format may change in place with no migration code (existing personal vaults are recreated or converted once by a throwaway script); after that, any breaking change needs a version bump and a migration path.
- Add another UI stack, a third-party Swift package, cloud sync, or automatic reorganization without an explicit decision from Rinas.

## Run

- Mac app: [`apps/tinkerway-mac/README.md`](../apps/tinkerway-mac/README.md).
- Swift vault tests: [`packages/TinkerwayVault/README.md`](../packages/TinkerwayVault/README.md).
