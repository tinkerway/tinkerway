# Tinkerway roadmap

Last updated: 25 Dec 2026. Owner: Rinas.

This file is the shared plan for Tinkerway. Rinas plans with Claude (Claude Duet) and builds with Amp Code. Both read this file, and the repo is the source of truth.

## The idea

Tinkerway is one private, encrypted node tree on your Mac for your thoughts, projects, and connected tools. You type your projects and thoughts straight into a WorkFlowy-style tree you own. Each project node can connect to the tools behind it to show live views (such as a side project's database or live status) right inside the tree, and your Mac app acts as a deny-by-default Gatekeeper (local MCP server) so the AI agents you already use (Amp, Claude, Cursor) can read only the exact branch you grant, with a log.

The first goal is a version Rinas uses and enjoys every day. Other people come after that, and money after that.

## Principles

- **Nothing readable reaches Tinkerway.** Notes are encrypted on the device. Any server or cloud only ever holds encrypted data.
- **Captures are immutable.** A capture is sealed once saved. Nodes are the organized layer on top (title, place in the tree, links).
- **One Swift core.** A Swift package, `TinkerwayVault`, owns the vault format, encryption, notes and the tree, using CryptoKit. Keep that format and tree logic free of SwiftUI, iCloud and Keychain calls; key storage and file sync sit in a thin Apple layer beside it. Apps are thin shells over the package. The key never reaches UI code.
- **The format spec is the product.** `docs/vault-format.md` describes every file byte by byte, and a folder of test vectors (fixed inputs, exact expected bytes, and broken files that must fail) defines what correct means. Change the spec and vectors first, then the code. Any later core for Windows or Android must pass the same vectors.
- **Native Mac app first.** SwiftUI on macOS 15+ (`apps/tinkerway-mac`) is the whole product for now. iPhone and other platforms come later.
- **Small, demoable slices.** Build in small slices Rinas can run and test before shipping to `main` (no formal PR ceremony required).
- **New dependencies need Rinas's yes.** Apple frameworks only by default. Ask before adding anything else.
- **License:** Rinas chose Apache-2.0 on 19 Dec, plus a trademark on the name, with paid parts such as a sync relay kept closed. The repo is still under O'Saasy until a lawyer checks the switch. Don't change LICENSE without Rinas.

## Already shipped

| Date | What | PR / Commit |
| --- | --- | --- |
| 19 Dec 2026 | Mac app opens Rinas's existing vault from an installable `Tinkerway.app` (Step 1 Done) | `e67137a` |
| 19 Dec 2026 | Native SwiftUI macOS 14+ app (`apps/tinkerway-mac`) with `⌘⇧N` quick capture | `25a4819` |
| 19 Dec 2026 | Swift vault core (`packages/TinkerwayVault`), format v1 spec (`docs/vault-format.md`), frozen v1 fixtures (`fixtures/vault-v1/`) | #7 |
| 11 Dec 2026 | Read every capture in the Stream, then jump to its node (retired Tauri v1) | #6 |
| 11 Dec 2026 | Capture a thought, nest it, read the original (retired Tauri v1) | #4 |
| Before 11 Dec | Capture a thought, then read it back: encrypted vault, Keychain key (retired Tauri v1) | #1 |

Today's app is the native SwiftUI Mac app (`apps/tinkerway-mac`) on `packages/TinkerwayVault`: the whole window is one outline you type into inline (Return for a new row, Tab and Shift-Tab to indent and outdent, arrows to move, titles edited in place, reorder, fold, move to any parent, delete with children promoted), and the original capture text under nodes made from older captures. Clicking a row's bullet zooms into that node (⌘] / ⌘[), WorkFlowy-style. Quick Capture and the Stream are gone. It also shares one branch with local AI agents through a read-only MCP gatekeeper (Step 3). It has no links, search, export, or backup yet.

## Build order

Status values: Not started, In progress, In review, Done. Amp updates the Status line and adds dated notes under each step.

### Step 1: Mac app on your vault

- **Goal:** a native SwiftUI Mac app Rinas can capture into every day, on a Swift core that opens the existing vault.
- **In scope:** `docs/vault-format.md` describing format v1 (envelope, note payload, tree, manifest, Keychain entry), with a section on its known gaps; frozen v1 test vectors with a fixed test key (never a real key); the `TinkerwayVault` Swift package that reads and writes v1 byte for byte and passes those vectors, taking the vault folder as a parameter so Step 7 can point it at iCloud; the Mac app at `apps/tinkerway-mac` that opens the existing vault with the same Keychain entry; capture (Enter sends, Shift+Enter new line); Stream with Convert and the original text; Tree with collapse, add under, indent and outdent; a read-only detail view with title and captured text; quick capture from a global shortcut and a menu bar icon, without needing the Accessibility permission if possible; a small settings view for the shortcut.
- **Out of scope:** rename, delete, links, search, sync, export, AI, agents, editing capture text, node metadata fields (Step 5), changing the Keychain entry, notarized releases.
- **Done when:** the app opens Rinas's existing vault with nothing lost; a thought captured from any app shows up in the Stream as Queued; Convert, add under, indent and outdent persist after relaunch; the Swift tests pass the test vectors and app tests on macOS CI; the key never reaches UI code.
- **Ask Rinas first:** the minimum macOS version and the default shortcut.
- **Status:** Done
- **Notes:**
  - 19 Dec: PR #7, format v1 spec (`docs/vault-format.md`), frozen test fixtures (`fixtures/vault-v1/`), `TinkerwayVault` Swift package, and macOS CI. Added Keychain existing-vault guard (`aa38ec2`). Rinas picked **macOS 14+** and **`⌘⇧N`** as default quick-capture shortcut; shipped `apps/tinkerway-mac` (`25a4819`).
  - 19 Dec: Repo audit approved by Rinas — removed `apps/tinkerway-tauri/`, `crates/tinkerway-vault/`, Cargo workspace, `rust.yml`, and `RustInteropTests.swift`; preserved `icon-1024.png` under `apps/tinkerway-mac/Assets/`; extended `TWTREE 1` to allow `-` for optional `sourceNoteID` ahead of Step 2. Still waiting on Rinas to test `apps/tinkerway-mac` against their real vault before marking Step 1 Done.
  - 19 Dec: Raised the target to **macOS 15+** and the default shortcut to **`⌥Space`** (Rinas's later pick); added `apps/tinkerway-mac/scripts/build-app.sh` to build an ad-hoc-signed `Tinkerway.app` with the app icon, plus a hidden title bar. `apps/tinkerway-mac` on `main` stays the only Mac codebase.
  - 19 Dec: Rinas installed the ad hoc `Tinkerway-0.1.0.dmg` from Step 4 (`e67137a`) and confirmed it opens his existing vault with all captures and the tree intact. Step 1 Done.

### Step 2: Edit the tree and create project nodes (v0.1 · Track 1A)

- **Goal:** keep the tree tidy without leaving the app, and create project or area branches directly.
- **In scope:** rename a node; delete a node (promote its children up to its parent, keep the original capture in Stream); move a node to any parent with a picker; reorder siblings; create a node directly (for organizing projects and branches without needing a messy capture first, backed by optional `sourceNoteID` in `TWTREE 1`); aim quick capture at a chosen node; shift default app landing and copy toward the project outline. Spec and vectors first, then the Swift package and its tests, then the Mac app.
- **Out of scope:** editing captured text (captures remain immutable), undo history, bulk edits.
- **Done when:** create, rename, delete, move and reorder work in the Mac app, survive relaunch, and are covered by package tests.
- **Status:** In review
- **Notes:**
  - 19 Dec: `TWTREE 1` extended to allow `-` in the source note slot, with `Node.sourceNoteID` optional and `Vault.createNode(title:under:)` added so Step 2 can create direct project nodes without breaking existing v1 vaults.
  - 19 Dec: Rinas settled delete behavior (promote children up, keep original capture in Stream) and confirmed captured text stays immutable. Can run in parallel with Step 3 (local MCP) and Step 4 (Mac packaging).
  - 19 Dec: Built. `TinkerwayVault` gained `moveNode(_:to:at:)`, `renameNode(_:to:)` and `deleteNode(_:)` with no change to the `TWTREE 1` layout (spec rows in `docs/vault-format.md` §8, tests on the `nested` fixture). The Mac app opens on the Outline with **New project**, a node menu (rename, new node inside, move up/down, move to, delete), `⌥⌘↑`/`⌥⌘↓` reordering, and a Quick Capture destination menu. Checked end to end on macOS 27 against a scratch vault, including relaunch. Waiting on Rinas to try it on his vault.
  - 24 Dec: Rinas found the app hard to use (two tabs, a separate message box, click-then-type). Reworked it into a plain outliner: the Stream tab, the bottom compose box and the detail pane are gone, and the outline is the whole window. Click a row and type; Return adds a row, Tab/Shift-Tab indent and outdent, arrows move between rows, ⌥⌘↑/↓ reorder, ⌘↑/↓ fold, ⌫ removes an empty row. Typed rows are plain nodes, so existing captures stay immutable. Share with Agents moved to the row menu (⋯ or right-click). No vault or format change. Checked on a macOS 26 satellite against a scratch vault, including relaunch.
  - 24 Dec: Rinas dropped `⌥Space` Quick Capture and said queued captures can go (prototype, no production data). Removed the Quick Capture panel, the global hotkey and its Settings, and the Carbon dependency. The app no longer creates captures; queued captures stay sealed in the vault but are no longer shown, and nodes from older captures still show their original words.
  - 25 Dec: Rinas tried three ways to open a node in a clickable prototype (zoom, side panel, open in place) and picked zoom. Clicking a row's bullet, or ⌘], zooms in: the node becomes the page, with a clickable breadcrumb, its title edited in place (Return adds the first child), its original capture, and an AI agents line with Share or Stop Sharing. ⌘[ zooms out one level. Typing keys work the same inside a zoom; Shift-Tab can't move a row out of the zoomed node. Deleting the zoomed node falls back to its parent, and the app reopens where you were zoomed. Notes on a node, tool cards and recent agent reads are left out for now. No vault or format change.

### Step 3: Single-branch local MCP gatekeeper (v0.1 · Track 1B)

- **Goal:** prove the core daily loop by letting Amp, Claude, or Cursor read one explicitly granted branch of Rinas's vault locally, deny by default, with a log.
- **In scope:** a local MCP server hosted inside `apps/tinkerway-mac`; explicit per-branch read-only grant controls (deny by default, revocable in one click); a local access log showing which client read which branch and when; the master key stays inside `TinkerwayVault` and never reaches MCP clients.
- **Out of scope:** remote or cloud MCP, agent write-back (wait until read-only proves useful), cross-app connectors, automatic crawling.
- **Done when:** Rinas can grant a single branch (node and descendants) to Amp or Claude, confirm non-granted branches are denied, inspect the access log, and run a two-week real-use test.
- **Kill criterion:** after two weeks of daily use with Amp or Claude reading a real project branch, if Rinas opens the tree unprompted most days, continue expanding the agent-tree workflow. Otherwise simplify Tinkerway back toward a personal capture and project outline tool.
- **Status:** In review
- **Notes:**
  - 19 Dec: Pulled ahead of iCloud sync, Markdown export, encrypted search, and iPhone after product positioning review; `docs/data-and-privacy.md` updated to allow explicit, deny-by-default, logged local MCP grants. Can run in parallel with Step 2 (projects/outline) and Step 4 (Mac packaging) over the existing read-only `Vault` API.
  - 19 Dec: Gatekeeper built in `apps/tinkerway-mac` with no `TinkerwayVault` changes. The app serves MCP on a Unix socket only the current user can open (`agent.sock`, next to the vault folder), and agents launch the app binary with `--mcp` as a stdio server that relays to it (and starts Tinkerway in the background if it is closed). Two read-only tools, `read_branch` and `read_node`. One branch is shared at a time, chosen from the node detail pane (**Share with Agents**), and revoked from there, the Agent Access window, or the menu bar in one click; the grant survives relaunch. Every read is logged with client name, tool, node ID, and allowed or denied in `agent-access.jsonl` (IDs only, no titles or text). Client names are self-reported by the agent, so the log cannot prove which app connected. Next: Rinas connects Amp or Claude to a real project branch and starts the two-week test.

### Step 4: Shippable Mac app bundle and DMG (v0.1 · Track 1C)

- **Goal:** package `apps/tinkerway-mac` as a real Mac app testers can install and run without `swift run`.
- **In scope:** signed, notarized `Tinkerway.app` bundle and downloadable DMG; wire `apps/tinkerway-mac/Assets/icon-1024.png` as the app icon; set app display name to `Tinkerway` (replacing `TinkerwayMac` in the menu bar and Settings); confirm vault path behavior (unsandboxed vs. App Sandbox).
- **Out of scope:** Mac App Store distribution, auto-updater, iPhone bundle.
- **Done when:** a tester can drag `Tinkerway.app` from a signed DMG, launch it with the real app icon and name, and open or create an encrypted vault cleanly.
- **Status:** In progress
- **Notes:**
  - 19 Dec: Added to the v0.1 build order (parallel with Steps 2 and 3) per Rinas's v0.1 shippable-software bar.
  - 19 Dec: Added `apps/tinkerway-mac/scripts/package-dmg.sh`: a universal (Apple silicon and Intel) release `Tinkerway.app` in a drag-to-Applications DMG, signed with Developer ID and the hardened runtime, notarized with `notarytool`, stapled, and checked with Gatekeeper. CI builds an ad hoc DMG on every push so the script keeps working. Tested on a clean macOS 15 Mac with a throwaway signing identity: the app installs from the DMG, shows the Tinkerway name and icon, creates a new vault and Keychain key, and reopens it after relaunch. The app stays unsandboxed: App Sandbox would move the vault into a container and cut it off from the existing Keychain item, and Developer ID distribution doesn't need it. Blocked: Developer ID certificates and notarization need the paid Apple Developer Program, which Rinas doesn't have yet. Until then, Rinas tests an ad hoc DMG (first launch needs **Open Anyway** in Privacy & Security).

### Step 5: Encrypted node metadata and first live tool views (v0.1 · Track 2)

- **Goal:** fulfill `"tools"` in `"Visualize your work across projects, tools, and AI agents."` by letting project nodes attach and render live views of the tools behind them.
- **In scope:** add encrypted node metadata fields (project status and tool connection references) straight to the tree format in `docs/vault-format.md`, then `TinkerwayVault` and its tests; regenerate `fixtures/vault-v1/` to match the new layout; recreate or convert Rinas's vault once with a throwaway script (not shipped in the app); keep tool credentials in macOS Keychain, never in vault files; attach and render the first 1 to 2 live tool views inside a project node.
- **Out of scope:** any v1-to-v2 migration code (nobody uses Tinkerway in production yet; formal migrations wait until testers have real data), iCloud Drive sync and conflict merging (Step 7), dozens of SaaS connectors, built-in app generator.
- **Ask Rinas first:** which 1 to 2 concrete live tool views ship in v0.1, and whether to stay Apple-frameworks-only or allow one lightweight dependency or CLI bridge.
- **Done when:** the regenerated fixtures and package tests cover the new node fields, Rinas's vault opens with the new layout after the one-time script, a user can attach a live tool view to a project node with credentials stored only in Keychain, and the live view renders inside the workspace.
- **Status:** Not started
- **Notes:**
  - 19 Dec: Pulled ahead of iCloud sync and search so v0.1 stands true to the tagline. Depends on Step 2 (project nodes in UI).
  - 19 Dec: Rinas dropped the v1-to-v2 migration. Node metadata fields go straight into the tree format, his vault is recreated or converted once with a throwaway script, and `fixtures/vault-v1/` is regenerated. Formal migrations start once testers have real data.

### Step 6: Project overview, Markdown export, and tag v0.1 (v0.1 · Track 3)

- **Goal:** bring projects, live tool views, and active AI agent grants together in one calm overview and give early testers a safe exit hatch before tagging `v0.1`.
- **In scope:** project-level overview surfacing active tool status and granted AI agents at a glance; deliberate Markdown export to a folder the user picks (one Markdown file per node in folders mirroring the tree); end-to-end real-vault dogfooding before tagging `v0.1`.
- **Out of scope:** iCloud sync, recovery key flow, on-device search, node-to-node links, Smart Organize, scoped agent write-back.
- **Done when:** Rinas dogfoods the signed `Tinkerway.app` on a real vault with projects, live tool views, and an active Amp/Claude MCP grant, verifies Markdown export, and approves tagging `v0.1`.
- **Status:** Not started
- **Notes:**
  - 19 Dec: Converges Steps 2, 3, 4, and 5 into the first public testable `v0.1` tag.

### Step 7: Never lose it (iCloud sync and recovery · post-v0.1)

- **Goal:** the vault survives a lost or replaced Mac, and syncs through Rinas's own iCloud.
- **In scope:** finish format v2 multi-device pieces (wrapped random vault key via iCloud Keychain and recovery key, mergeable per-node or append-only encrypted tree changes with merge rules and test cases in the spec); encrypted vault in iCloud Drive with `NSFileCoordinator` and conflict merging; recovery key shown once at setup (save as PDF, print, or password manager), viewable/replaceable in settings, and a restore flow that uses it.
- **Out of scope:** a Tinkerway relay, Windows or Android, live collaboration, plain Markdown as the storage format.
- **Done when:** a second Mac signed into the same iCloud opens the vault with no typing; a fresh install restores everything from the recovery key alone; a rename on one Mac and a move on another both survive; tampered or swapped files fail to open; iCloud only ever holds encrypted files.
- **Status:** Not started
- **Notes:**
  - 19 Dec: Deferred to post-v0.1 per Rinas's approval (no iCloud sync in v0.1); node metadata fields and Markdown export moved into Steps 5 and 6 for v0.1. Format v2 here covers only the multi-device pieces, and its migration plan gets written once testers have real data.

### Step 8: Connect the dots (post-v0.1)

- **Goal:** link any node to any other, and attach relevant external links or paths if validated in Steps 2 to 5.
- **In scope:** links stored as encrypted tree changes in format v2, added to the spec and vectors first; add a link from a node's detail view by picking another node by title; a "Linked from" list of backlinks; remove a link.
- **Out of scope:** the visual map, AI-suggested links.
- **Done when:** Rinas can link two nodes in a couple of clicks, see the link from both sides, and links survive sync and relaunch.
- **Status:** Not started
- **Notes:**

### Step 9: Find things (post-v0.1)

- **Goal:** find any node or capture fast.
- **In scope:** search across node titles and captured text, run on the device after unlock; jump from a result to its node or capture. Any index on disk must be encrypted.
- **Out of scope:** AI or semantic search, search across other apps.
- **Done when:** searching Rinas's real vault feels instant and finds titles and text, with no plaintext written to disk.
- **Status:** Not started
- **Notes:**

## After a few weeks of daily use

These wait until Rinas has used the v0.1 Mac loop in daily work, so the details come from real use.

- **More connected live views on nodes:** expand beyond the first 1 to 2 v0.1 tool views based on real usage.
- **Smart organize:** Convert suggests a title and a place in the tree using Apple's on-device model. Your own API key is an opt-in, and Apple's Private Cloud Compute is a labeled opt-in. Falls back to today's title cleanup on unsupported Macs.
- **Visual map:** see nodes and their links as a picture.
- **Scoped agent write-back:** let granted agents propose updates or status notes back to their granted branch, reviewed by Rinas before sealing.

## Later

- iPhone app (SwiftUI on `TinkerwayVault`, reading the Step 7 iCloud vault; deferred while the native Mac app is the whole product).
- Windows and Android, with a second core ported against the format v2 spec and test vectors, plus a sync relay that stores only encrypted data.
- Importers for Google Drive and the Grok bot's docs.
- Opt-in cloud agents.
- Sharing a branch with another person.

## Open decisions (Rinas's)

- Before Step 5 (live tool views): which 1 to 2 concrete live tool views ship in v0.1, and whether to stay Apple-frameworks-only or allow one lightweight dependency or CLI bridge.
- Before the license switch ships: lawyer check, and filing the trademark.
- Before Windows or Android: the language of the second core, and who runs the relay (Tinkerway, the user, or both).
- After v0.1 real-use test: confirm whether to keep `"Visualize your work across projects, tools, and AI agents."` or adjust public copy based on real daily use.

## Decisions made

| Date | Decision |
| --- | --- |
| 25 Dec 2026 | Clicking a node's bullet zooms into it (WorkFlowy-style), over a side panel or opening it in place (Rinas) |
| 24 Dec 2026 | Drop `⌥Space` Quick Capture; queued captures are no longer shown (prototype, nothing to keep) |
| 24 Dec 2026 | Drop the Stream tab and the separate message box; the outline is the whole app, and you type into nodes inline like an outliner (Rinas) |
| 19 Dec 2026 | No format migration before v0.1: Step 5 adds node metadata fields straight to the tree format, Rinas's vault is recreated or converted once with a throwaway script, and `fixtures/vault-v1/` is regenerated. Formal migrations wait until testers have real data |
| 19 Dec 2026 | Mac app targets macOS 15+ with `⌥Space` as the default quick-capture shortcut (replaces macOS 14+ / `⌘⇧N`) |
| 19 Dec 2026 | Approved v0.1 plan: tag `v0.1` once the Mac app is shippable software delivering projects, tools, and AI agents (Steps 2–6). Steps 2 (projects/outline), 3 (local MCP), and 4 (Mac `.app`/DMG) run in parallel; Step 5 adds encrypted node metadata and first live tool views; Step 6 adds project overview and Markdown export. Promote children on delete (keeping original capture in Stream), keep captures immutable, and defer iCloud sync to post-v0.1 (Step 7). |
| 19 Dec 2026 | Repo cleanup approved: removed `apps/tinkerway-tauri/`, `crates/tinkerway-vault/`, Cargo workspace, `rust.yml`, and `RustInteropTests.swift`; preserved `icon-1024.png` under `apps/tinkerway-mac/Assets/`; extended `TWTREE 1` to accept `-` for optional `sourceNoteID` in Step 2; moved iPhone app to `Later` |
| 19 Dec 2026 | Build order updated: Mac app, edit & direct project nodes, single-branch local MCP gatekeeper (two-week validation), format v2 + iCloud sync & backup, links, search |
| 19 Dec 2026 | Positioning: `"Visualize your work across projects, tools, and AI agents."` Personal, local-first counterpart to Cloudflare OS's core idea in a WorkFlowy-style encrypted outline on Mac, where nodes hold private context, connect to live tool views (such as a project's database), and grant AI agents access branch by branch |
| 19 Dec 2026 | Revised `docs/data-and-privacy.md` outbound-only rule to permit explicit, deny-by-default, logged local MCP branch grants and per-node live tool views while keeping vault files encrypted on disk and the master key inside `TinkerwayVault` |
| 19 Dec 2026 | iCloud sync first, before any relay |
| 19 Dec 2026 | Native SwiftUI Mac app replaces the Tauri shell |
| 19 Dec 2026 | All Swift core plus a written format spec and test vectors. The Rust vault is about 1,650 lines of code and its format has to change before sync anyway, so a bridge isn't worth its daily cost yet. Trade-off: Windows or Android later needs a second core, checked against the vectors |
| 19 Dec 2026 | Vault format v2 before sync: authenticated header, a vault key wrapped by separate keys, a tree two devices can merge, plus optional `sourceNoteID` and link/status metadata |
| 19 Dec 2026 | Storage stays encrypted, with a Markdown export |
| 19 Dec 2026 | License: Apache-2.0 plus trademark, paid parts closed (not yet applied) |
| 19 Dec 2026 | Ship small, demoable slices directly to `main` (no formal PR ceremony); remove `.cursor/rules/pr-feature-first.mdc` |
| 19 Dec 2026 | Step 1 Mac app targets macOS 14+ with `⌘⇧N` as the default quick-capture shortcut |

## How to keep this file

- Amp updates a step's Status when work starts, when a slice is ready for review, and when it ships, and adds a dated line under Notes for anything learned or changed.
- Move finished work into Already shipped with its PR or commit reference.
- Don't change the order, scope or decisions without Rinas's yes. Put a proposed change under Notes as a question instead.
- Add new decisions to Decisions made with the date.
