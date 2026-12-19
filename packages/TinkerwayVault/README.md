# TinkerwayVault

The Tinkerway vault core in Swift, with no UI code: reads and writes vault format v1 ([`docs/vault-format.md`](../../docs/vault-format.md)) byte for byte.

| Module | What's in it | Imports |
| --- | --- | --- |
| `TinkerwayVault` | `.tw` envelopes (CryptoKit AES-256-GCM), note and tree payloads, manifest, capture, Convert (`DefaultNoteProcessor`), direct node creation, add under, reparent, move, rename, delete (children promoted), the Stream, and the Tree | Foundation, CryptoKit |
| `TinkerwayVaultKeychain` | The Keychain master key (`ai.tinkerway.app` / `vault-master-key`) and the default vault folder | Foundation, Security |

The master key never leaves this package: `VaultKey` has `package` access, prints as `VaultKey(redacted)`, and nothing logs it. App code only does:

```swift
import TinkerwayVault
import TinkerwayVaultKeychain

let vault = try Vault.unlock()            // ~/Library/Application Support/ai.tinkerway.app/vault/
// or: try Vault.unlock(at: someFolderURL)

let projectID = try vault.createNode(title: "Tinkerway")
let noteID = try vault.capture("Plan launch 2024-1-5")
let nodeID = try vault.convert(noteID)    // title "Plan launch 2024-01-05"
try vault.addUnder(projectID, rawText: "first step")
let stream = vault.stream()               // every capture, oldest first, queued or organized
let tree = try vault.forest()             // roots in order, children in order
```

Captures are never rewritten or moved; structure lives only in `tree.tw`.

## Test

```bash
swift test --package-path packages/TinkerwayVault
```

Needs macOS 13+ with Xcode (CryptoKit). The tests read the frozen format v1 test vaults in [`fixtures/vault-v1/`](../../fixtures/vault-v1/) and never touch the real Keychain. CI runs them on macOS (`.github/workflows/swift.yml`).

Apple frameworks only. Adding any third-party package needs an explicit yes.
