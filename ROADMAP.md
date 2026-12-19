# Tinkerway roadmap

Last updated: 19 Dec 2026. Owner: Rinas.

This file is the shared plan for Tinkerway. Rinas plans with Claude (Claude Duet) and builds with Amp Code. Both read this file, and the repo is the source of truth.

## The idea

Tinkerway connects the dots in what you save. Your thoughts, experiments and notes become nodes in one private, encrypted tree, linked to each other. Later, the apps and agents you choose can read only the nodes you grant them.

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
- **In scope:** `docs/vault-format.md` describing format v1 as it is today (envelope, note payload, tree, manifest, Keychain entry), with a section on its known gaps; test vectors made by the Rust crate with a fixed test key (never a real key); the `TinkerwayVault` Swift package that reads and writes v1 byte for byte and passes those vectors, taking the vault folder as a parameter so step 3 can point it at iCloud; the Mac app at `apps/tinkerway-mac` that opens the existing vault with the same Keychain entry; capture (Enter sends, Shift+Enter new line); Stream with Convert and the original text; Tree with collapse, add under, indent and outdent; a read-only detail view with title and captured text; quick capture from a global shortcut and a menu bar icon, without needing the Accessibility permission if possible; a small settings view for the shortcut.
- **Out of scope:** rename, delete, links, search, sync, export, AI, agents, editing capture text, format v2 (step 3), changing the Keychain entry, removing the Rust crate or the Tauri app, notarized releases.
- **Repo rules to update, with Rinas's yes in the PR:** `docs/architecture.md` (names Tauri as the shell and Rust crates as the home of domain logic), `docs/data-and-privacy.md` (lists approved Rust crates), CI (add a macOS job for the Swift tests), and `.gitleaks.toml` only if the test key trips it (ask first).
- **Done when:** the app opens Rinas's existing vault with nothing lost; a thought captured from any app shows up in the Stream as Queued; Convert, add under, indent and outdent persist after relaunch; the Tauri app still reads what the Mac app wrote; the Swift tests pass the test vectors on macOS CI and `cargo test -p tinkerway-vault` still passes on Linux CI; the key never reaches UI code.
- **Ask Rinas first:** the minimum macOS version and the default shortcut.
- **Status:** In progress
- **Notes:**
  - 19 Dec: PR #7, format v1 spec (`docs/vault-format.md`), Rust-generated test fixtures (`fixtures/vault-v1/`), `TinkerwayVault` Swift package, and macOS CI. Added Keychain existing-vault guard and Swift-to-Rust interop test (`aa38ec2`). Rinas picked **macOS 14+** and **`⌘⇧N`** as default quick-capture shortcut; building `apps/tinkerway-mac`.

### Step 2: Edit the tree

- **Goal:** keep the tree tidy without leaving the app.
- **In scope:** rename a node; delete a node; move a node to any parent with a picker; reorder siblings. Spec and vectors first, then the Swift package and its tests, then the Mac app.
- **Out of scope:** editing the captured text (open decision below), undo history, bulk edits.
- **Ask Rinas first:** what deleting a node does to its children (move them up, or delete the branch) and to its original capture (keep it in the Stream, or remove it).
- **Done when:** rename, delete, move and reorder work in the Mac app, survive relaunch, and are covered by package tests.
- **Status:** Not started
- **Notes:**

### Step 3: Never lose it

- **Goal:** the vault survives a lost or replaced Mac, and syncs through Rinas's own iCloud.
- **First, vault format v2** (spec and vectors before code): a format version and key id in every file header; the header, version and file id passed to AES-GCM as associated data, so a file can't be swapped, renamed or downgraded; a random vault key that encrypts the data, wrapped once by the key in iCloud Keychain and once by the recovery key; tree changes stored as small separate encrypted files (one per node, or an append-only change log) that two devices merge by replaying, with the merge rules and test cases in the spec; a one-way migration from v1 that keeps a backup of the v1 vault.
- **Then sync and backup:** the encrypted vault in iCloud Drive, with every file access through `NSFileCoordinator` and iCloud's conflict versions merged and cleared; the vault key wrapped by a synced iCloud Keychain item, migrated from today's local Keychain entry; a recovery key shown once at setup (save as PDF, print, or put in a password manager), viewable or replaced later in settings, and a restore flow that uses it; a Markdown export to a folder the user picks.
- **Out of scope:** a Tinkerway relay, Windows or Android, live collaboration, plain Markdown as the storage format.
- **Done when:** Rinas's v1 vault migrates with nothing lost; a second Mac signed into the same iCloud opens the vault with no typing; a fresh install restores everything from the recovery key alone; a rename on one Mac and a move on another both survive; tampered or swapped files fail to open; the export writes one Markdown file per node in folders that mirror the tree; iCloud only ever holds encrypted files.
- **Status:** Not started
- **Notes:**

### Step 4: Connect the dots

- **Goal:** link any node to any other, which is the core idea.
- **In scope:** links stored as encrypted tree changes in format v2, added to the spec and vectors first; add a link from a node's detail view by picking another node by title; a "Linked from" list of backlinks; remove a link.
- **Out of scope:** the visual map, AI-suggested links, links to things outside Tinkerway.
- **Done when:** Rinas can link two nodes in a couple of clicks, see the link from both sides, and links survive sync and relaunch.
- **Status:** Not started
- **Notes:**

### Step 5: Find things

- **Goal:** find any node or capture fast.
- **In scope:** search across node titles and captured text, run on the device after unlock; jump from a result to its node or capture. Any index on disk must be encrypted.
- **Out of scope:** AI or semantic search, search across other apps.
- **Done when:** searching Rinas's real vault feels instant and finds titles and text, with no plaintext written to disk.
- **Status:** Not started
- **Notes:**

### Step 6: iPhone app

- **Goal:** capture and browse on the phone.
- **In scope:** a SwiftUI iPhone app on the same `TinkerwayVault` package; opens the vault through iCloud and iCloud Keychain from step 3; capture, Stream, Tree, the detail view and links.
- **Out of scope:** iPad layouts beyond what comes free, App Store release, agents.
- **Done when:** a thought captured on the iPhone shows up on the Mac, and the other way round, with nothing readable outside Rinas's devices.
- **Status:** Not started
- **Notes:**

## After a few weeks of daily use

These wait until Rinas has used steps 1 to 6, so the details come from real use.

- **Smart organize:** Convert suggests a title and a place in the tree using Apple's on-device model. Your own API key is an opt-in, and Apple's Private Cloud Compute is a labeled opt-in. Falls back to today's title cleanup on unsupported Macs.
- **Visual map:** see nodes and their links as a picture.
- **Grants and the agent gateway:** a local MCP server inside the Mac app; each agent gets only the nodes Rinas grants, deny by default, with a log. Needs Rinas's yes to change the "integrations are outbound only" rule in `docs/data-and-privacy.md`.

## Later

- Windows and Android, with a second core ported against the spec and test vectors (Rust is the likely choice, with Swift on those platforms as the other option), plus a sync relay that stores only encrypted data.
- Importers for Google Drive and the Grok bot's docs.
- Opt-in cloud agents.
- Sharing a branch with another person.

## Open decisions (Rinas's)

- Before step 2: can a node's captured text be edited, or does it stay as captured?
- Before step 2: what deleting a node does to its children and its capture.
- Before the license switch ships: lawyer check, and filing the trademark.
- Before the agent gateway: change the outbound-only rule.
- Before Windows or Android: the language of the second core, and who runs the relay (Tinkerway, the user, or both).
- Anytime: a tagline.

## Decisions made

| Date | Decision |
| --- | --- |
| 19 Dec 2026 | Build order as above: Mac app, edit, iCloud sync and backup, links, search, iPhone |
| 19 Dec 2026 | iCloud sync first, before any relay |
| 19 Dec 2026 | Native SwiftUI Mac app replaces the Tauri shell |
| 19 Dec 2026 | All Swift core plus a written format spec and test vectors. The Rust vault is about 1,650 lines of code and its format has to change before sync anyway, so a bridge isn't worth its daily cost yet. Trade-off: Windows or Android later needs a second core, checked against the vectors |
| 19 Dec 2026 | Vault format v2 before sync: authenticated header, a vault key wrapped by separate keys, a tree two devices can merge |
| 19 Dec 2026 | Storage stays encrypted, with a Markdown export |
| 19 Dec 2026 | License: Apache-2.0 plus trademark, paid parts closed (not yet applied) |
| 19 Dec 2026 | Ship small, demoable slices directly to `main` (no formal PR ceremony); remove `.cursor/rules/pr-feature-first.mdc` |
| 19 Dec 2026 | Step 1 Mac app targets macOS 14+ with `⌘⇧N` as the default quick-capture shortcut |

## How to keep this file

- Amp updates a step's Status when work starts, when a slice is ready for review, and when it ships, and adds a dated line under Notes for anything learned or changed.
- Move finished work into Already shipped with its PR or commit reference.
- Don't change the order, scope or decisions without Rinas's yes. Put a proposed change under Notes as a question instead.
- Add new decisions to Decisions made with the date.
