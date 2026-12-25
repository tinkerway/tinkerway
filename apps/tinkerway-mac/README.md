# Tinkerway for macOS

Native SwiftUI macOS 15+ app built directly on [`packages/TinkerwayVault`](../../packages/TinkerwayVault/). Uses Apple frameworks only (`SwiftUI`, `AppKit`).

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

## Features

- **Outline (the whole window):** click a row and type to rename it in place. **Return** adds a row below, **Tab**/**Shift-Tab** indent and outdent, **↑**/**↓** move between rows, **⌥⌘↑**/**⌥⌘↓** reorder, **⌘↑**/**⌘↓** fold, **⌫** in an empty row removes it, and **Esc** stops editing. Click a row's bullet (or **⌘]**) to zoom into it, with a breadcrumb back; **⌘[** zooms out. The **⋯**/right-click menu has **Move Up**/**Move Down**, **Move To**, **Share with Agents**, and **Delete** (children move up into its place). A node made from a capture in an older vault shows the immutable original words under its title while selected.
- **AI agents (Step 3):** choose **Share with Agents** on a node to let Amp, Claude, or Cursor read that node and everything under it, read-only. Nothing is shared by default, only one branch is shared at a time, and **Stop Sharing** (row menu, Agent Access window, or menu bar) takes effect on the agent's next request. The header's **Agents on/off** pill opens **Agent Access**, with the shared branch, an access log of every read and denial, and the setup commands. Tinkerway stays in the menu bar after you close the window so agents can keep reading.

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
