# Data and privacy

**Product rule:** private by default. Sibling apps on the same Mac must not read note bodies in plaintext.

## Vault-first

| Piece | Rule |
| --- | --- |
| Note bodies at rest | **Ciphertext** — AES-256-GCM envelopes (`.tw`) + small line-oriented `manifest`. Raw notes are append-only. Not open `.md` as the vault. Byte-level format: [vault-format.md](./vault-format.md). |
| Node tree at rest | **Ciphertext** — one `tree.tw` envelope (same master key). Ordered parent/child links; no raw note files are moved. |
| Master key | **macOS Keychain** generic password `ai.tinkerway.app` / `vault-master-key` (32-byte key, 64 lowercase hex chars), accessed through Apple's Security framework in `TinkerwayVaultKeychain`. Never store the key in the vault folder or the repo. |
| Vault root | `~/Library/Application Support/ai.tinkerway.app/vault/` (`VaultLocation.defaultRoot`, overridable for tests or custom vaults). |
| Prefs / paths | Plaintext `UserDefaults` or JSON OK (shortcut, theme, last-selected ID, vault root). |
| Plaintext in process | Only in app memory after unlock. The key stays inside `TinkerwayVault` (`package` access, redacted when printed, never logged); the public API returns notes and nodes only. |

Threat model (v0): resist casual filesystem browse and sync/backup of vault files without leaking note text. Full Keychain/process-memory attacks are out of scope for now.

**Do not** claim privacy from "files live under Application Support" alone. Privacy claim = **ciphertext on disk + key elsewhere**.

## Layout

```text
~/Library/Application Support/ai.tinkerway.app/
  vault/
    manifest            # TWMANIFEST header + note id / captured_at — no bodies
    notes/<id>.tw       # TW01 envelope; payload is immutable NTE1 (id, captured_at, raw_text)
    tree.tw             # TW01 envelope; outline nodes + ordered child lists
  agent.sock            # local MCP socket (0600), only while the app runs
  agent-access.jsonl    # agent access log (0600): time, client, tool, node ID, allowed/denied; no titles or text
```

The shared branch's node ID is a plaintext preference (`UserDefaults`), like other prefs.

Raw notes store verbatim text inside the ciphertext and are never rewritten. Titles and nesting live on nodes in `tree.tw`. The input stream lists every capture (queued or organized) after unlock. Lists decrypt on unlock.

## Integrations, live node views, and branch-level grants

Sibling apps must never mount or read the vault as plaintext files on disk. External tools and AI agents connect only through explicit per-node connections or a local MCP gatekeeper hosted inside the Mac app:

- **Deny by default.** An agent or external tool sees nothing until the user explicitly grants a specific branch (a node and its descendants) or attaches a connection to a node.
- **Scoped and logged.** Agent grants start read-only, every request is logged with what was read and when, and the master key never leaves `TinkerwayVault`.
- **Per-node live views.** A node may connect to an external source (such as a project's database or status feed) to render a live view inside Tinkerway, without ever storing credentials in the repo or exposing unrelated vault branches.
- **Local only.** The gatekeeper serves local clients on the user's machine; nothing readable is sent to Tinkerway servers.
- **How it is built (Step 3).** The Mac app listens on a Unix socket only the current user can open, and agents launch `Tinkerway --mcp`, which relays bytes to that socket and holds no key. Agents read decrypted titles and captured text of the one shared branch from the app's memory; nothing outside it, including its parents, is returned. Client names in the log are what the agent reports about itself.

## Export vs sync

Keep pipes separate:

| Pipe | Moves | Plaintext? |
| --- | --- | --- |
| **Vault sync** | Ciphertext + manifest only | No |
| **Export markdown** | User-triggered "Export…" to a folder they choose (Step 4) | Yes — deliberate |
| **Key** | macOS / iCloud Keychain | Never in synced vault folder |

## Crypto and keystore code

| Module | Encryption | Key storage |
| --- | --- | --- |
| `TinkerwayVault` | **CryptoKit** `AES.GCM` (Apple) | None (key passed internally via `package` access) |
| `TinkerwayVaultKeychain` | None | **Security framework** `SecItem*` generic password (Apple) |

The format, crypto, and tree code in `TinkerwayVault` makes no Keychain, SwiftUI, AppKit, or iCloud calls.

## Swift CI / tests

The Swift tests open the frozen format v1 test vaults in [`fixtures/vault-v1/`](../fixtures/vault-v1/) with a fixed, public **test key** (bytes `00…1f`), never a real key, and never touch the real Keychain. They run on macOS in CI ([`.github/workflows/swift.yml`](../.github/workflows/swift.yml)).

## Open source vs secrets

Encryption **code** may be public. **Keys, key material, and plaintext vault data never go in the repo.**

## Approved dependencies

- **Swift:** Apple frameworks only — `Foundation`, `CryptoKit`, `Security`, `SwiftUI`, `AppKit`, `Carbon`, `Observation` (and `XCTest` for tests). No third-party Swift packages.

Do not add third-party dependencies without an explicit yes from Rinas.
