> **Early alpha.** Not ready for use.

# Tinkerway

One encrypted tree for your thoughts, projects, and tools.

Capture fast on Mac, organize into one private node tree you own, view live data from the tools behind each project, and grant AI agents access only to the branch a task needs. Everything stays encrypted in local `.tw` files with the key in your Apple Keychain.

## App

Native SwiftUI macOS 14+ app under [`apps/tinkerway-mac`](apps/tinkerway-mac/) built on [`packages/TinkerwayVault`](packages/TinkerwayVault/) (Apple frameworks only: SwiftUI, AppKit, CryptoKit, Security, Carbon). Hit `⌘⇧N` anywhere on your Mac to seal a thought into an immutable Stream, convert captures into one nested Tree, and click any node to read the original words. Raw captures stay sealed and unchanged in encrypted `.tw` files, and the master key never reaches UI code. Plan: [`ROADMAP.md`](ROADMAP.md). Norms: [`docs/`](docs/).

```bash
swift run --package-path apps/tinkerway-mac
```

The Rust vault crate ([`crates/tinkerway-vault`](crates/tinkerway-vault/)) and Tauri shell ([`apps/tinkerway-tauri`](apps/tinkerway-tauri/)) stay in the repo as the format v1 reference (`cargo run -p tinkerway-tauri`; use `MBX_DISABLE=1` if Tauri ACL files go missing under mbx). Run notes: [`apps/tinkerway-mac/README.md`](apps/tinkerway-mac/README.md) and [`apps/tinkerway-tauri/README.md`](apps/tinkerway-tauri/README.md).

## Housekeeping

Secrets tooling (mise / hk / betterleaks): [`docs/dev-setup.md`](docs/dev-setup.md).

The app demands the source be public because it is more personal with all the notes, context, and everything.

So it can't be a black box people trust blindly.

That said,

1. This is very much an experimental software where I tinker with my curiosity so things may change rapidly but making sure data is always yours backed up securely to whatver source you choose.

2. Future version might become closed source if it gets out of my hand to manage (security or any other problem that I can't manage and affect living peacefully)

3. Very opinionated so I may not merge PRs randomly. I still hope many talented people than me contribute so I won't randomly discard randomly as well. All this to say please don't have high hopes when you contribute. I know I know, it doesn't feel exciting but hey, I gotta do it for my own sanity.

4. This is a running list of disclaimers, to protect against increased work load and to keep some sanity for myself while managing a project that is out there in the public.
