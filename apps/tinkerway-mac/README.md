# Tinkerway for macOS

Native SwiftUI macOS 15+ app built directly on [`packages/TinkerwayVault`](../../packages/TinkerwayVault/). Uses Apple frameworks only (`SwiftUI`, `AppKit`, `Carbon`).

## Run

Build and launch a local `Tinkerway.app` bundle (with the app icon and ad-hoc signature):

```bash
./apps/tinkerway-mac/scripts/build-app.sh debug
open apps/tinkerway-mac/.build/Tinkerway.app
```

## Package a DMG for testers

```bash
./apps/tinkerway-mac/scripts/package-dmg.sh
```

This builds a universal (Apple silicon and Intel) release `Tinkerway.app` and writes `apps/tinkerway-mac/.build/Tinkerway-0.1.0.dmg` with the app and an Applications shortcut. Set `TINKERWAY_VERSION` and `TINKERWAY_BUILD` to change the version.

A DMG testers can open needs a **Developer ID Application** certificate in the keychain and notarization credentials:

- **Signing:** the script uses the first `Developer ID Application` identity it finds, or `TINKERWAY_SIGN_IDENTITY`. It signs with the hardened runtime and a secure timestamp. The app needs no entitlements.
- **Notarization:** an App Store Connect API key (`ASC_KEY_PATH`, `ASC_KEY_ID`, `ASC_ISSUER_ID`), or a profile saved once with `xcrun notarytool store-credentials` (`NOTARY_PROFILE`). The script submits the DMG, waits for Apple, staples the ticket, and checks the DMG and app with Gatekeeper.

Without a Developer ID identity the DMG is signed ad hoc. It opens directly on the Mac that built it; on any other Mac, macOS blocks the first launch until you click **Open Anyway** in **System Settings → Privacy & Security**, and asks again for Keychain access after each new build. With an identity but no notarization credentials the script stops with an error, because testers' Macs would block the app.

The app stays unsandboxed, so it opens the same vault folder and Keychain item as `swift run`. Developer ID builds keep one code identity across versions, so macOS asks to allow Keychain access once (when switching from a local build) rather than after every update.

Or run directly via SwiftPM:

```bash
swift run --package-path apps/tinkerway-mac
```

Or open `apps/tinkerway-mac/Package.swift` in Xcode and press **⌘R**.

By default, the app opens `~/Library/Application Support/ai.tinkerway.app/vault/` using the `ai.tinkerway.app` / `vault-master-key` macOS Keychain item. On first launch against a vault created by an earlier build, macOS may ask once to allow the new binary to read the Keychain item.

To try the app against a separate vault directory without touching your personal vault:

```bash
TINKERWAY_VAULT_ROOT=/path/to/vault swift run --package-path apps/tinkerway-mac
```

## Features (Steps 1 and 2)

- **Outline (opens first):** projects and nested nodes with collapse/expand, **New project**, **Add under (`+`)** (`Esc` cancels), **Indent (`→`)**, **Outdent (`←`)**, and a **⋯**/right-click menu for **Rename**, **New Node Inside**, **Move Up**/**Move Down** (`⌥⌘↑`/`⌥⌘↓`), **Move To**, **Quick Capture Here**, and **Delete** (children move up into its place; its capture returns to Stream as Queued). The detail pane shows the node title, breadcrumb, and immutable original capture.
- **Capture:** bottom compose dock (`Enter` sends, `Shift+Enter` adds a new line). Captures are sealed in `notes/<id>.tw` and land in Stream as **Queued**.
- **Stream:** chronological history of every capture (**Queued** or **Organized**), with **Convert**, **Original**, and **Show in outline**.
- **AI agents (Step 3):** select a node and choose **Share with Agents** to let Amp, Claude, or Cursor read that node and everything under it, read-only. Nothing is shared by default, only one branch is shared at a time, and **Stop Sharing** (detail pane, Agent Access window, or menu bar) takes effect on the agent's next request. **Agent Access…** shows the shared branch, an access log of every read and denial, and the setup commands.
- **Quick Capture:** global shortcut (`⌥Space` by default, using the Carbon Hot Key API with no Accessibility permission required) and menu bar icon that open a floating capture panel over any app. Its destination menu sends the thought to Stream or straight under a chosen node. Change the shortcut anytime in **Settings (`⌘,`)**.

## Connect an AI agent

Tinkerway is a local MCP server. Agents launch the app binary with `--mcp`, which relays to the running app over a socket only your user can open, and starts Tinkerway in the background if it is closed. The Agent Access window shows these commands with the right path for your build:

```bash
amp mcp add tinkerway -- /Applications/Tinkerway.app/Contents/MacOS/Tinkerway --mcp
claude mcp add tinkerway -- /Applications/Tinkerway.app/Contents/MacOS/Tinkerway --mcp
```

For Claude Desktop or Cursor, add the same command and `["--mcp"]` args under `mcpServers` in their config. Agents get two read-only tools, `read_branch` and `read_node`, and only ever see the shared branch.

## Test

```bash
swift test --package-path apps/tinkerway-mac
```
