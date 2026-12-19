# Data and privacy

**Product rule:** private by default. Sibling apps on the same Mac must not read note bodies in plaintext.

## Vault-first

| Piece | Rule |
| --- | --- |
| Note bodies at rest | **Ciphertext** — AES-256-GCM envelopes (`.tw`) + small line-oriented `manifest`. Raw notes are append-only. Not open `.md` as the vault. |
| Node tree at rest | **Ciphertext** — one `tree.tw` envelope (same master key). Ordered parent/child links; no raw note files are moved. |
| Master key | **OS keystore**: macOS Keychain generic password `ai.tinkerway.app` / `vault-master-key` (32-byte key stored as 64-char hex UTF-8), accessed through Apple's Security framework (`TinkerwayVaultApple`) or `keyring` (`apple-native`) in the Rust reference crate. If the key cannot be read or is missing over an existing vault, unlock fails and never creates a new key over existing files. On Linux (Rust reference crate only): Secret Service / keyutils, or a **0600** XDG file `…/ai.tinkerway.app/master-key` (dev/cloud VM fallback). Never store the key in the vault folder or the repo. |
| Vault root | Parameterized in `TinkerwayVault`; defaults to `~/Library/Application Support/ai.tinkerway.app/vault/` on macOS (`~/.local/share/ai.tinkerway.app/vault/` on Linux). |
| Prefs / paths | Plaintext JSON / UserDefaults OK for non-sensitive UI prefs (theme, shortcut, last-selected id, vault root). |
| Plaintext in process | Only inside the unlocked vault core after unlock. Apps receive plain note/node values; the master key never leaves the vault package and is never logged. |

Threat model (v1): resist casual filesystem browse and sync/backup of vault files without leaking note text. Full Keychain/process-memory attacks are out of scope for now. See [`docs/vault-format.md`](./vault-format.md) for the exact format specification and known v1 gaps.

**Do not** claim privacy from “files live under Application Support” alone. Privacy claim = **ciphertext on disk + key elsewhere**.

## Layout

```text
~/Library/Application Support/ai.tinkerway.app/   # Mac
~/.local/share/ai.tinkerway.app/                  # Linux (XDG, reference crate)
  master-key            # Linux fallback only (0600); Mac uses Keychain
  vault/
    manifest            # TWMANIFEST header + note id / captured_at — no bodies
    notes/<id>.tw       # TW01 envelope; payload is immutable NTE1 (id, captured_at, raw_text)
    tree.tw             # TW01 envelope; derived nodes + ordered child lists
```

Raw notes store verbatim text inside the ciphertext and are never rewritten. Titles live on derived nodes in `tree.tw`. The input stream lists every capture (queued or organized) after unlock. Lists decrypt on unlock.

## Integrations are outbound only

Handoff means **tinkerway →** Cursor agent / MCP / local API (instructions out, results back). It does **not** mean other apps mount or read the vault as markdown.

## Export vs sync

Keep pipes separate:

| Pipe | Moves | Plaintext? |
| --- | --- | --- |
| **Vault sync** | Ciphertext + manifest only | No |
| **Export markdown** | User-triggered “Export…” to a folder they choose (Step 3) | Yes — deliberate |
| **Key** | Keychain (Mac) / Secret Service or XDG file (Linux) | Never in synced vault folder |

## Migration

In the reference Tauri app, if cwd `.tinkerway-workspace/*.md` exists on launch, notes are encrypted into the vault and plaintext files are **deleted** after a verified decrypt round-trip. Neither app writes that folder.

## CI / tests

- **macOS Swift CI:** `swift test --package-path packages/TinkerwayVault` tests the core against explicit non-secret test keys and `fixtures/vault-v1/`, tests Keychain safety rules with a mock backend (no login Keychain interaction required), and cross-checks Swift-written vaults against the Rust crate.
- **Linux Rust CI:** `cargo test -p tinkerway-vault` uses `Vault::open_with_key` (explicit test key) and verifies the same `fixtures/vault-v1/` test vaults. The keystore smoke test uses Secret Service when present or the Linux XDG `master-key` fallback. Production Mac paths remain Keychain-only — no file fallback.

## Open source vs secrets

Encryption **code** and non-secret **test vectors** (generated with a fixed, obviously non-secret test key) may be public. **Real keys, key material, and personal vault data never go in the repo.**

## Approved dependencies

New third-party dependencies always require Rinas's explicit yes.

- **Swift core & Apple apps:** Apple system frameworks only — `CryptoKit`, `Security`, `Foundation` (plus `SwiftUI` and `AppKit` in the Mac app shell). No third-party Swift packages by default.
- **Reference Rust crate (`crates/tinkerway-vault`):** `keyring`, `aes-gcm`, `rand`, `zeroize`, `directories`.
