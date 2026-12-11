# Data and privacy

**Product rule:** private by default. Sibling apps on the same Mac must not read note bodies in plaintext.

## Vault-first

| Piece | Rule |
| --- | --- |
| Note bodies at rest | **Ciphertext** — AES-256-GCM envelopes (`.tw`) + small line-oriented `manifest`. Raw notes are append-only. Not open `.md` as the vault. |
| Node tree at rest | **Ciphertext** — one `tree.tw` envelope (same master key). Ordered parent/child links; no raw note files are moved. |
| Master key | **OS keystore**: macOS Keychain entry `ai.tinkerway.app` / `vault-master-key` (32-byte key, hex). On Linux: Secret Service / keyutils via the same `keyring` API; if unavailable, a **0600** XDG file `…/ai.tinkerway.app/master-key` (dev/cloud VM fallback only). Never store the key in the vault folder or the repo. |
| Vault root | Application Support / XDG: `…/ai.tinkerway.app/vault/` via `directories`. |
| Prefs / paths | Plaintext JSON OK later (theme, last-selected id, vault root). |
| Plaintext in process | Only in Rust host memory after unlock (Tauri commands return note DTOs; key never in the webview). |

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

## Integrations are outbound only

Handoff means **tinkerway →** Cursor agent / MCP / local API (instructions out, results back). It does **not** mean other apps mount or read the vault as markdown.

## Export vs sync

Keep pipes separate:

| Pipe | Moves | Plaintext? |
| --- | --- | --- |
| **Vault sync** | Ciphertext + manifest only | No |
| **Export markdown** | User-triggered “Export…” to a folder they choose (not Demo v1) | Yes — deliberate |
| **Key** | Keychain (Mac) / Secret Service or XDG file (Linux) | Never in synced vault folder |

## Migration

On launch, if cwd `.tinkerway-workspace/*.md` exists, notes are encrypted into the vault and plaintext files are **deleted** after a verified decrypt round-trip. The app no longer writes that folder.

## Linux CI / tests

Most vault unit tests use `Vault::open_with_key` (explicit test key). The keystore smoke test calls `load_or_create_master_key`, which on Linux uses Secret Service when a session D-Bus keyring is present, otherwise the XDG `master-key` file. Production Mac path remains Keychain-only via `keyring` (`apple-native`) — no file fallback.

## Open source vs secrets

Encryption **code** may be public. **Keys, key material, and plaintext vault data never go in the repo.**

## Approved crypto / path crates (Demo v1)

`keyring`, `aes-gcm`, `rand`, `zeroize`, `directories` — do not add further deps without an explicit yes.
