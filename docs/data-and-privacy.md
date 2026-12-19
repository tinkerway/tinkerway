# Data and privacy

**Product rule:** private by default. Sibling apps on the same Mac must not read note bodies in plaintext.

## Vault-first

| Piece | Rule |
| --- | --- |
| Note bodies at rest | **Ciphertext** — AES-256-GCM envelopes (`.tw`) + small line-oriented `manifest`. Raw notes are append-only. Not open `.md` as the vault. Byte-level format: [vault-format.md](./vault-format.md). |
| Node tree at rest | **Ciphertext** — one `tree.tw` envelope (same master key). Ordered parent/child links; no raw note files are moved. |
| Master key | **OS keystore**: macOS Keychain generic password `ai.tinkerway.app` / `vault-master-key` (32-byte key, hex). The Swift package reads and writes the same item through the Security framework; the Rust crate through `keyring`. On Linux: Secret Service / keyutils via the same `keyring` API; if unavailable, a **0600** XDG file `…/ai.tinkerway.app/master-key` (dev/cloud VM fallback only). Never store the key in the vault folder or the repo. |
| Vault root | Application Support / XDG: `…/ai.tinkerway.app/vault/` (Swift: `VaultLocation.defaultRoot`, overridable; Rust: `directories`). |
| Prefs / paths | Plaintext JSON OK later (theme, last-selected id, vault root). |
| Plaintext in process | Only in app memory after unlock. Swift: the key stays inside the `TinkerwayVault` package (`package` access, redacted when printed, never logged); the public API returns notes and nodes only. Rust reference: Tauri commands return note DTOs; key never in the webview. |

Threat model (v0): resist casual filesystem browse and sync/backup of vault files without leaking note text. Full Keychain/process-memory attacks are out of scope for now.

**Do not** claim privacy from “files live under Application Support” alone. Privacy claim = **ciphertext on disk + key elsewhere**.

## Layout

```text
~/Library/Application Support/ai.tinkerway.app/   # Mac
~/.local/share/ai.tinkerway.app/                  # Linux (XDG)
  master-key            # Linux fallback only (0600); Mac uses Keychain
  vault/
    manifest            # TWMANIFEST header + note id / captured_at — no bodies
    notes/<id>.tw       # TW01 envelope; payload is immutable NTE1 (id, captured_at, raw_text)
    tree.tw             # TW01 envelope; derived nodes + ordered child lists
```

Raw notes store verbatim text inside the ciphertext and are never rewritten. Titles live on derived nodes in `tree.tw`. The input stream lists every capture (queued or organized) after unlock. Lists decrypt on unlock.

## Integrations, live node views, and branch-level grants

Sibling apps must never mount or read the vault as plaintext files on disk. External tools and AI agents connect only through explicit per-node connections or a local MCP gatekeeper hosted inside the Mac app:

- **Deny by default.** An agent or external tool sees nothing until the user explicitly grants a specific branch (a node and its descendants) or attaches a connection to a node.
- **Scoped and logged.** Agent grants start read-only, every request is logged with what was read and when, and the master key never leaves `TinkerwayVault`.
- **Per-node live views.** A node may connect to an external source (such as a project's database or status feed) to render a live view inside Tinkerway, without ever storing credentials in the repo or exposing unrelated vault branches.
- **Local only.** The gatekeeper serves local clients on the user's machine; nothing readable is sent to Tinkerway servers.

## Export vs sync

Keep pipes separate:

| Pipe | Moves | Plaintext? |
| --- | --- | --- |
| **Vault sync** | Ciphertext + manifest only | No |
| **Export markdown** | User-triggered “Export…” to a folder they choose (not Demo v1) | Yes — deliberate |
| **Key** | Keychain (Mac) / Secret Service or XDG file (Linux) | Never in synced vault folder |

## Migration

On launch, if cwd `.tinkerway-workspace/*.md` exists, notes are encrypted into the vault and plaintext files are **deleted** after a verified decrypt round-trip. The app no longer writes that folder.

## Crypto and keystore code

| Implementation | Encryption | Key storage |
| --- | --- | --- |
| Swift (`packages/TinkerwayVault`, the way forward) | **CryptoKit** `AES.GCM` (Apple) | **Security framework** `SecItem*` generic password (Apple), in the thin `TinkerwayVaultKeychain` module only |
| Rust reference (`crates/tinkerway-vault`) | `aes-gcm` | `keyring` |

Both seal the same `TW01` envelopes with the same key. The format, crypto and tree code in Swift has no Keychain, SwiftUI or iCloud calls.

## Swift CI / tests

The Swift tests open the Rust-made test vaults in [`fixtures/vault-v1/`](../fixtures/vault-v1/) with a fixed, public **test key** (bytes `00…1f`), never a real key, and never touch the real Keychain. They run on macOS in CI ([`.github/workflows/swift.yml`](../.github/workflows/swift.yml)).

## Linux CI / tests

Most vault unit tests use `Vault::open_with_key` (explicit test key). The keystore smoke test calls `load_or_create_master_key`, which on Linux uses Secret Service when a session D-Bus keyring is present, otherwise the XDG `master-key` file. Production Mac path remains Keychain-only via `keyring` (`apple-native`) — no file fallback.

## Open source vs secrets

Encryption **code** may be public. **Keys, key material, and plaintext vault data never go in the repo.**

## Approved dependencies

- **Swift:** Apple frameworks only — Foundation, CryptoKit, Security (and XCTest for tests). No third-party Swift packages.
- **Rust reference (Demo v1):** `keyring`, `aes-gcm`, `rand`, `zeroize`, `directories`.

Do not add further dependencies, in either language, without an explicit yes.
