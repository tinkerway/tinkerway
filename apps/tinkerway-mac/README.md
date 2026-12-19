# Tinkerway for macOS

Native SwiftUI macOS 14+ app built directly on [`packages/TinkerwayVault`](../../packages/TinkerwayVault/). Uses Apple frameworks only (`SwiftUI`, `AppKit`, `Carbon`).

## Run

```bash
swift run --package-path apps/tinkerway-mac
```

Or open `apps/tinkerway-mac/Package.swift` in Xcode and press **⌘R**.

By default, the app opens `~/Library/Application Support/ai.tinkerway.app/vault/` using the `ai.tinkerway.app` / `vault-master-key` macOS Keychain item shared with the Tauri reference app. On first launch, macOS may ask once to allow the new binary to read the Keychain item created by the Tauri app.

To try the app against a separate vault directory without touching your personal vault:

```bash
TINKERWAY_VAULT_ROOT=/path/to/vault swift run --package-path apps/tinkerway-mac
```

## Features (Step 1)

- **Capture:** bottom compose dock (`Enter` sends, `Shift+Enter` adds a new line). Captures are sealed in `notes/<id>.tw` and land in Stream as **Queued**.
- **Stream:** chronological history of every capture (**Queued** or **Organized**), with **Convert**, **Original**, and **Show in tree**.
- **Tree:** hierarchical outline with collapse/expand, **Add under (`+`)** (`Esc` cancels), **Indent (`→`)**, **Outdent (`←`)**, and a read-only detail pane showing the node title and immutable original capture.
- **Quick Capture:** global shortcut (`⌘⇧N` by default, using the Carbon Hot Key API with no Accessibility permission required) and menu bar icon that open a floating capture panel over any app. Change the shortcut anytime in **Settings (`⌘,`)**.

## Test

```bash
swift test --package-path apps/tinkerway-mac
```
