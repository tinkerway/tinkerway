# Tinkerway roadmap

Last updated: 19 Dec 2026. Owner: Rinas.

This file is the shared plan for Tinkerway. Rinas plans with Claude (Claude Duet) and builds with Amp Code. Both read this file, and the repo is the source of truth.

## The idea

Tinkerway is one private, encrypted node tree on your Mac for your thoughts, projects, and connected tools. Raw captures stay immutable in a stream and grow into a WorkFlowy-style tree you own. Each project node can connect to the tools behind it to show live views (such as a side project's database or live status) right inside the tree, and your Mac app acts as a deny-by-default Gatekeeper (local MCP server) so the AI agents you already use (Amp, Claude, Cursor) can read only the exact branch you grant, with a log.

The first goal is a version Rinas uses and enjoys every day. Other people come after that, and money after that.

## Principles

- **Nothing readable reaches Tinkerway.** Notes are encrypted on the device. Any server or cloud only ever holds encrypted data.
- **Captures are immutable.** A capture is sealed once saved. Nodes are the organized layer on top (title, place in the tree, links).
- **One Swift core.** A Swift package, `TinkerwayVault`, owns the vault format, encryption, notes and the tree, using CryptoKit. Keep that format and tree logic free of SwiftUI, iCloud and Keychain calls; key storage and file sync sit in a thin Apple layer beside it. Apps are thin shells over the package. The key never reaches UI code.
- **The format spec is the product.** `docs/vault-format.md` describes every file byte by byte, and a folder of test vectors (fixed inputs, exact expected bytes, and broken files that must fail) defines what correct means. Change the spec and vectors first, then the code. Any later core for Windows or Android, in Swift or Rust, must pass the same vectors.
- **The Rust crate and Tauri app are reference.** `crates/tinkerway-vault` and `apps/tinkerway-tauri` stay in the repo as the reference for format v1 until the Mac app replaces them. Removing them needs Rinas's yes.
- **Native Apple apps first.** SwiftUI on Mac, then iPhone. Other platforms come later.
- **Small, demoable slices.** Build in small slices Rinas can run and test before shipping to `main` (no formal PR ceremony required).
- **New dependencies need Rinas's yes.** Apple frameworks only by default. Ask before adding anything else.
- **License:** Rinas chose Apache-2.0 on 19 Dec, plus a trademark on the name, with paid parts such as a sync relay kept closed. The repo is still under O'Saasy until a lawyer checks the switch. Don't change LICENSE without Rinas.

## Already shipped

| Date | What | PR |
| --- | --- | --- |
| 11 Dec 2026 | Read every capture in the Stream, then jump to its node | #6 |
| 11 Dec 2026 | Capture a thought, nest it, read the original | #4 |
| Before 11 Dec | Capture a thought, then read it back (encrypted vault, Keychain key) | #1 |

Today's app is the Tauri desktop app on the Rust vault: capture, Stream (Queued and Organized), Convert (title cleanup), Tree (add under, indent, outdent) and the original text. It has no rename, delete, links, search, export, backup or quick capture.

## Build order

Status values: Not started, In progress, In review, Done. Amp updates the Status line and adds dated notes under each step.

### Step 1: Mac app on your vault

- **Goal:** a native SwiftUI Mac app Rinas can capture into every day, on a Swift core that opens the existing vault.
- **In scope:** `docs/vault-format.md` describing format v1 as it is today (envelope, note payload, tree, manifest, Keychain entry), with a section on its known gaps; test vectors made by the Rust crate with a fixed test key (never a real key); the `TinkerwayVault` Swift package that reads and writes v1 byte for byte and passes those vectors, taking the vault folder as a parameter so step 4 can point it at iCloud; the Mac app at `apps/tinkerway-mac` that opens the existing vault with the same Keychain entry; capture (Enter sends, Shift+Enter new line); Stream with Convert and the original text; Tree with collapse, add under, indent and outdent; a read-only detail view with title and captured text; quick capture from a global shortcut and a menu bar icon, without needing the Accessibility permission if possible; a small settings view for the shortcut.
- **Out of scope:** rename, delete, links, search, sync, export, AI, agents, editing capture text, format v2 (step 4), changing the Keychain entry, removing the Rust crate or the Tauri app, notarized releases.
- **Repo rules to update, with Rinas's yes in the PR:** `docs/architecture.md` (names Tauri as the shell and Rust crates as the home of domain logic), `docs/data-and-privacy.md` (lists approved Rust crates), CI (add a macOS job for the Swift tests), and `.gitleaks.toml` only if the test key trips it (ask first).
- **Done when:** the app opens Rinas's existing vault with nothing lost; a thought captured from any app shows up in the Stream as Queued; Convert, add under, indent and outdent persist after relaunch; the Tauri app still reads what the Mac app wrote; the Swift tests pass the test vectors on macOS CI and `cargo test -p tinkerway-vault` still passes on Linux CI; the key never reaches UI code.
- **Ask Rinas first:** the minimum macOS version and the default shortcut.
- **Status:** In progress
- **Notes:**
  - 19 Dec: PR #7, format v1 spec (`docs/vault-format.md`), Rust-generated test fixtures (`fixtures/vault-v1/`), `TinkerwayVault` Swift package, and macOS CI. Added Keychain existing-vault guard and Swift-to-Rust interop test (`aa38ec2`). Rinas picked **macOS 14+** and **`⌘⇧N`** as default quick-capture shortcut; shipped `apps/tinkerway-mac` (`25a4819`). Waiting on Rinas to test against their real vault before marking Step 1 Done.

### Step 2: Edit the tree and create project nodes

- **Goal:** keep the tree tidy without leaving the app, and create project or area branches directly.
- **In scope:** rename a node; delete a node; move a node to any parent with a picker; reorder siblings; create a node directly (for organizing projects and branches without needing a messy capture first); aim quick capture at a chosen node. Spec and vectors first, then the Swift package and its tests, then the Mac app.
- **Out of scope:** editing the captured text (open decision below), undo history, bulk edits.
- **Ask Rinas first:** what deleting a node does to its children (move them up, or delete the branch) and to its original capture (keep it in the Stream, or remove it).
- **Done when:** create, rename, delete, move and reorder work in the Mac app, survive relaunch, and are covered by package tests.
- **Status:** Not started
- **Notes:**

### Step 3: Single-branch local MCP gatekeeper (two-week validation)

- **Goal:** prove the core daily loop by letting Amp, Claude, or Cursor read one explicitly granted branch of Rinas's vault locally, deny by default, with a log.
- **In scope:** a local MCP server hosted inside `apps/tinkerway-mac`; explicit per-branch read-only grant controls (deny by default, revocable in one click); a local access log showing which client read which branch and when; the master key stays inside `TinkerwayVault` and never reaches MCP clients.
- **Out of scope:** remote or cloud MCP, agent write-back (wait until read-only proves useful), cross-app connectors, automatic crawling.
- **Done when:** Rinas can grant a single branch (node and descendants) to Amp or Claude, confirm non-granted branches are denied, inspect the access log, and run a two-week real-use test.
- **Kill criterion:** after two weeks of daily use with Amp or Claude reading a real project branch, if Rinas opens the tree unprompted most days, continue and adopt the post-MCP headline (`"Own your context. Grant it by the branch."`). Otherwise drop the agent-tree thesis and keep Tinkerway as a simple personal capture tool.
- **Status:** Not started
- **Notes:**
  - 19 Dec: Pulled ahead of iCloud sync, Markdown export, encrypted search, and iPhone after product positioning review; `docs/data-and-privacy.md` updated to allow explicit, deny-by-default, logged local MCP grants.

### Step 4: Never lose it

- **Goal:** the vault survives a lost or replaced Mac, and syncs through Rinas's own iCloud.
- **First, vault format v2** (spec and vectors before code): a format version and key id in every file header; the header, version and file id passed to AES-GCM as associated data, so a file can't be swapped, renamed or downgraded; a random vault key that encrypts the data, wrapped once by the key in iCloud Keychain and once by the recovery key; tree changes stored as small separate encrypted files (one per node, or an append-only change log) that two devices merge by replaying, with the merge rules and test cases in the spec; typed node fields designed in before freezing v2 (optional `sourceNoteID` for direct project nodes, plus link, status, and external tool/view connection references); a one-way migration from v1 that keeps a backup of the v1 vault.
- **Then sync and backup:** the encrypted vault in iCloud Drive, with every file access through `NSFileCoordinator` and iCloud's conflict versions merged and cleared; the vault key wrapped by a synced iCloud Keychain item, migrated from today's local Keychain entry; a recovery key shown once at setup (save as PDF, print, or put in a password manager), viewable or replaced later in settings, and a restore flow that uses it; a Markdown export to a folder the user picks.
- **Out of scope:** a Tinkerway relay, Windows or Android, live collaboration, plain Markdown as the storage format.
- **Done when:** Rinas's v1 vault migrates with nothing lost; a second Mac signed into the same iCloud opens the vault with no typing; a fresh install restores everything from the recovery key alone; a rename on one Mac and a move on another both survive; tampered or swapped files fail to open; the export writes one Markdown file per node in folders that mirror the tree; iCloud only ever holds encrypted files.
- **Status:** Not started
- **Notes:**

### Step 5: Connect the dots

- **Goal:** link any node to any other, and attach relevant external links or paths if validated in Steps 2 to 3.
- **In scope:** links stored as encrypted tree changes in format v2, added to the spec and vectors first; add a link from a node's detail view by picking another node by title; a "Linked from" list of backlinks; remove a link.
- **Out of scope:** the visual map, AI-suggested links.
- **Done when:** Rinas can link two nodes in a couple of clicks, see the link from both sides, and links survive sync and relaunch.
- **Status:** Not started
- **Notes:**

### Step 6: Find things

- **Goal:** find any node or capture fast.
- **In scope:** search across node titles and captured text, run on the device after unlock; jump from a result to its node or capture. Any index on disk must be encrypted.
- **Out of scope:** AI or semantic search, search across other apps.
- **Done when:** searching Rinas's real vault feels instant and finds titles and text, with no plaintext written to disk.
- **Status:** Not started
- **Notes:**

### Step 7: iPhone app

- **Goal:** capture and browse on the phone.
- **In scope:** a SwiftUI iPhone app on the same `TinkerwayVault` package; opens the vault through iCloud and iCloud Keychain from step 4; capture, Stream, Tree, the detail view and links.
- **Out of scope:** iPad layouts beyond what comes free, App Store release, agents.
- **Done when:** a thought captured on the iPhone shows up on the Mac, and the other way round, with nothing readable outside Rinas's devices.
- **Status:** Not started
- **Notes:**

## After a few weeks of daily use

These wait until Rinas has used the core Mac loop and validated Step 3, so the details come from real use.

- **Connected live views on nodes:** attach an external resource (such as a side project's database, metrics, or live status) to a node and render a live view right inside Tinkerway, keeping credentials out of the vault files and isolated to that node.
- **Smart organize:** Convert suggests a title and a place in the tree using Apple's on-device model. Your own API key is an opt-in, and Apple's Private Cloud Compute is a labeled opt-in. Falls back to today's title cleanup on unsupported Macs.
- **Visual map:** see nodes and their links as a picture.
- **Scoped agent write-back:** let granted agents propose updates or status notes back to their granted branch, reviewed by Rinas before sealing.

## Later

- Windows and Android, with a second core ported against the spec and test vectors (Rust is the likely choice, with Swift on those platforms as the other option), plus a sync relay that stores only encrypted data.
- Importers for Google Drive and the Grok bot's docs.
- Opt-in cloud agents.
- Sharing a branch with another person.

## Open decisions (Rinas's)

- Before step 2: can a node's captured text be edited, or does it stay as captured?
- Before step 2: what deleting a node does to its children and its capture.
- Before the license switch ships: lawyer check, and filing the trademark.
- Before Windows or Android: the language of the second core, and who runs the relay (Tinkerway, the user, or both).
- After Step 3 two-week test: confirm switching public copy to `"Own your context. Grant it by the branch."` or revert to simple capture positioning.

## Decisions made

| Date | Decision |
| --- | --- |
| 19 Dec 2026 | Build order updated: Mac app, edit & direct project nodes, single-branch local MCP gatekeeper (two-week validation), format v2 + iCloud sync & backup, links, search, iPhone |
| 19 Dec 2026 | Positioning: personal, local-first counterpart to Cloudflare OS's core idea in a WorkFlowy-style encrypted tree on Mac, where nodes hold private context, connect to live tool views (such as a project's database), and grant AI agents access branch by branch; public copy stays factual now (`"One encrypted tree for your thoughts, projects, and tools."`) until Step 3 validates `"Own your context. Grant it by the branch."` |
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
