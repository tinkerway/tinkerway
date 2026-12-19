# Test vaults

Format v1 vaults made by the Rust crate, for checking other readers (the Swift package) against it. Format: [`docs/vault-format.md`](../docs/vault-format.md).

**Test keys only.** `vault-v1/test-key.hex` is the bytes `00 01 … 1f`, and `vault-v1/wrong-test-key.hex` is `20 21 … 3f`. They are public, protect nothing here, and must never be used for a real vault. No real key or real note is in this folder.

| Folder | What it holds | Opens with the test key? |
| --- | --- | --- |
| `vault-v1/nested` | Three roots, three levels, reparented nodes, a title with a new line, CRLF and Unicode text, one capture still queued | Yes |
| `vault-v1/queued-only` | Two captures, no nodes, so no `tree.tw` | Yes |
| `vault-v1/empty-tree` | No captures, and a `tree.tw` holding an empty tree. No `notes/` folder (git keeps no empty folders); readers create it | Yes |
| `vault-v1/legacy-payload` | One note sealed with the older Demo v1 payload | Yes |
| `vault-v1/broken/tampered-note` | One byte of one note's ciphertext changed | The vault opens; that note fails, the other reads |
| `vault-v1/broken/tampered-tree` | One byte of `tree.tw` ciphertext changed | No |
| `vault-v1/broken/wrong-key` | Everything sealed with `wrong-test-key.hex` | No (opens with the wrong test key) |

Each good vault has an `expected.json`: the stream (oldest first) and every node (depth first, in child order), as listed by the Rust crate. `vault-v1/titles.json` holds title cases computed by the Rust `DefaultNoteProcessor` and `title_from_body`.

Tests copy a vault to a temporary folder before opening it, because opening may create `notes/`.

## Regenerate

Every run picks new ids, nonces and times, so every file changes. Commit the whole folder together.

```bash
rm -rf fixtures/vault-v1
cargo run -p tinkerway-vault --example make_fixtures -- fixtures/vault-v1
```

Then run `cargo test -p tinkerway-vault` and `swift test --package-path packages/TinkerwayVault`.
