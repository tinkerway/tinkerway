# tinkerway-tauri

Capture a thought, read the input stream, convert a queued item into a nested tree, and click a node to read the original words. Same encrypted vault (`tinkerway-vault`); the master key stays in Rust and never reaches the webview.

![Capture window](demo.png)

How to run:

```bash
mise install
cargo run -p tinkerway-tauri
```

If mise wraps Cargo with mbx and Tauri ACL permission files go missing, use the escape hatch: `MBX_DISABLE=1 cargo run -p tinkerway-tauri`.

- Window ~1200×800: brand header, **Stream** / **Tree** layers, growing compose + arrow Send.
- **Enter** sends; **Shift+Enter** newline. Draft stays off the board until Send.
- Send appends a raw capture to **Stream** (**Queued**). **Convert** turns it into a tree node (**Organized**). Click an organized row to jump to it in **Tree**. **+** on a tree row captures a child. **→** / **←** reparent. Click a node for the immutable original (**Esc** / close).
- Commands only; the webview never receives the master key.

Architecture: [`docs/architecture.md`](../../docs/architecture.md). Privacy: [`docs/data-and-privacy.md`](../../docs/data-and-privacy.md). Capture UX: [`docs/notes-ui.md`](../../docs/notes-ui.md).

## Run (macOS)

Keychain + vault under `ai.tinkerway.app` (`vault-master-key`, Application Support vault). You need a normal Mac desktop WebView stack.

```bash
mise install
cargo run -p tinkerway-tauri
```

Optional (hot reload / CLI helpers):

```bash
cargo install tauri-cli --version "^2" --locked
cargo tauri dev --config apps/tinkerway-tauri/tauri.conf.json
```

## Run (Linux / Cursor cloud VM)

Install WebKitGTK and related system deps, plus the same keystore story (`libsecret` / gnome-keyring or XDG `master-key` fallback):

```bash
sudo apt-get update
sudo apt-get install -y \
  libwebkit2gtk-4.1-dev libgtk-3-dev libayatana-appindicator3-dev \
  librsvg2-dev patchelf libdbus-1-dev libsecret-1-dev \
  pkg-config build-essential
```

Then:

```bash
mise install
cargo run -p tinkerway-tauri
```

CI on Ubuntu caches Cargo with `Swatinem/rust-cache`, runs `cargo test -p tinkerway-vault`, and `MBX_DISABLE=1 cargo check -p tinkerway-tauri` (WebKitGTK link deps; full GUI smoke is local / Mac).

## Demo path

1. Type in **What's new?** (**Shift+Enter** = newline; field grows). Draft stays off the board until Send.
2. **Enter** or the arrow — thought appears in **Stream** as **Queued**; field clears.
3. **Convert** — the stream row becomes **Organized**. **Show in tree** (or click the row) jumps to the derived node and highlights it.
4. Click a tree node → original text in a modal; **Esc** / × closes. **+** nests a child. **→** / **←** move a node.

## Workspace note

- Ship crate: `apps/tinkerway-tauri` (this package).
- Vault: `crates/tinkerway-vault` (no UI types).
