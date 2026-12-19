# Dev setup

Secrets stay out of git. Agents also have a short always-on reminder in [`.cursor/rules/no-secrets.mdc`](../.cursor/rules/no-secrets.mdc).

## Local

```bash
mise install
hk install --mise   # wires pre-commit via mise
```

`hk` runs **betterleaks** on staged files (`hk.pkl`). Optional full scan:

```bash
mise run secrets-scan
```

On macOS (Xcode 16 / Swift 6.0+, macOS 15+):

```bash
swift test --package-path packages/TinkerwayVault
swift test --package-path apps/tinkerway-mac
swift run --package-path apps/tinkerway-mac
```

## CI

[`.github/workflows/secrets.yml`](../.github/workflows/secrets.yml) runs betterleaks on push to `main`, every PR, and daily.

[`.github/workflows/swift.yml`](../.github/workflows/swift.yml) runs on a macOS runner (CryptoKit and the Security framework are Apple-only): checks that `TinkerwayVault` imports no UI, Keychain, or iCloud framework, runs `swift test` on `packages/TinkerwayVault`, checks that `apps/tinkerway-mac` imports no `CryptoKit` or `VaultKey`, and runs `swift build` and `swift test` on `apps/tinkerway-mac`.

## Cursor agents

[`.cursor/hooks.json`](../.cursor/hooks.json) blocks `git commit` when staged secrets or sensitive paths appear (`failClosed`).
