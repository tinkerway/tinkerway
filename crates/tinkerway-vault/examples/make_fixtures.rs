//! Regenerate the format v1 test vaults in `fixtures/vault-v1/`.
//!
//! TEST KEYS ONLY. The two keys below are fixed, public, and protect nothing.
//! Never point this at a real vault or a real key.
//!
//! ```text
//! rm -rf fixtures/vault-v1
//! cargo run -p tinkerway-vault --example make_fixtures -- fixtures/vault-v1
//! ```
//!
//! Every run picks new ids, nonces and timestamps, so all files change. Commit
//! the whole folder together.

use std::fmt::Write as _;
use std::fs;
use std::path::{Path, PathBuf};

use tinkerway_vault::{
    open_envelope, seal, DefaultNoteProcessor, MasterKey, Note, NoteId, NoteProcessor,
    ProcessOutput, StreamStatus, TreeNode, Vault, VaultError, title_from_body,
};

/// Bytes 0x00..=0x1f. Public test value; encrypts only the fixtures.
const TEST_KEY_HEX: &str = "000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f";
/// Bytes 0x20..=0x3f. Seals `broken/wrong-key`, which must not open with the test key.
const WRONG_KEY_HEX: &str = "202122232425262728292a2b2c2d2e2f303132333435363738393a3b3c3d3e3f";

type Res<T> = Result<T, Box<dyn std::error::Error>>;

fn main() -> Res<()> {
    let out = PathBuf::from(
        std::env::args()
            .nth(1)
            .ok_or("usage: make_fixtures <empty output dir>")?,
    );
    if out.exists() {
        return Err(format!("{} exists; remove it first", out.display()).into());
    }
    fs::create_dir_all(&out)?;
    fs::write(out.join("test-key.hex"), format!("{TEST_KEY_HEX}\n"))?;
    fs::write(out.join("wrong-test-key.hex"), format!("{WRONG_KEY_HEX}\n"))?;

    nested(&out.join("nested"))?;
    queued_only(&out.join("queued-only"))?;
    empty_tree(&out.join("empty-tree"))?;
    legacy_payload(&out.join("legacy-payload"))?;
    broken_tampered_note(&out.join("broken/tampered-note"))?;
    broken_tampered_tree(&out.join("broken/tampered-tree"))?;
    broken_wrong_key(&out.join("broken/wrong-key"))?;
    titles(&out.join("titles.json"))?;
    println!("wrote {}", out.display());
    Ok(())
}

fn test_key() -> MasterKey {
    MasterKey::from_hex(TEST_KEY_HEX).expect("test key")
}

fn wrong_key() -> MasterKey {
    MasterKey::from_hex(WRONG_KEY_HEX).expect("wrong key")
}

/// Keeps the first two trimmed lines, so the title itself has a new line.
/// The default processor never does this; the format allows it.
struct TwoLineTitle;

impl NoteProcessor for TwoLineTitle {
    fn process(&self, note: &Note) -> Result<ProcessOutput, VaultError> {
        let title = note
            .raw_text
            .lines()
            .take(2)
            .map(str::trim)
            .collect::<Vec<_>>()
            .join("\n");
        Ok(ProcessOutput { title })
    }
}

/// Several roots, three levels, reparenting, CRLF, Unicode, a two-line title,
/// and one capture left queued.
fn nested(dir: &Path) -> Res<()> {
    let mut v = Vault::open_with_key(dir, test_key())?;
    let p = DefaultNoteProcessor;

    let project = v.capture_note("  Plan   launch  2024-1-5  next\n\nbody text stays in the capture")?;
    let project_node = v.process_note(&project, &p)?;
    let first = v.add_subnode(&project_node, "first child", &p)?;
    v.add_subnode(&project_node, "second child", &p)?;
    v.add_subnode(&first, "Café ☕️ grandchild on 2024/3/9", &p)?;

    let groceries = v.capture_note("\r\n  Groceries\r\n- milk\r\n- eggs\r\n")?;
    let groceries_node = v.process_note(&groceries, &p)?;

    let two = v.capture_note("Two-line title\n  second line of the title  \nthird line stays in the capture")?;
    let two_node = v.process_note(&two, &TwoLineTitle)?;
    v.reparent_node(&two_node, Some(&groceries_node))?;

    let long = v.capture_note("one two three four five six seven eight nine ten")?;
    let long_node = v.process_note(&long, &p)?;
    v.reparent_node(&long_node, Some(&first))?;

    let moved = v.add_subnode(&groceries_node, "moved back to the top", &p)?;
    v.reparent_node(&moved, None)?;

    v.capture_note("still waiting in the stream")?;

    write_expected(dir, &v)
}

/// Captures only: no node yet, so there is no `tree.tw` at all.
fn queued_only(dir: &Path) -> Res<()> {
    let mut v = Vault::open_with_key(dir, test_key())?;
    v.capture_note("  keep  spaces\nand trailing\n")?;
    v.capture_note("second queued capture")?;
    assert!(!dir.join("tree.tw").exists());
    write_expected(dir, &v)
}

/// No captures, and a `tree.tw` that holds an empty tree.
fn empty_tree(dir: &Path) -> Res<()> {
    let v = Vault::open_with_key(dir, test_key())?;
    drop(v);
    // This is exactly what the crate renders for a tree with no nodes.
    fs::write(dir.join("tree.tw"), seal(&test_key(), b"TWTREE 1\nR\n")?)?;
    let v = Vault::open_with_key(dir, test_key())?;
    write_expected(dir, &v)
}

/// A note sealed with the pre-NTE1 Demo v1 payload (`title_len | title | body`).
/// Readers must still accept it; `captured_at` then comes from the manifest.
fn legacy_payload(dir: &Path) -> Res<()> {
    let mut v = Vault::open_with_key(dir, test_key())?;
    let id = v.capture_note("placeholder")?;
    let title = "Legacy title";
    let body = "Legacy title\n\nwritten by Demo v1";
    let mut payload = Vec::new();
    payload.extend_from_slice(&(title.len() as u32).to_be_bytes());
    payload.extend_from_slice(title.as_bytes());
    payload.extend_from_slice(body.as_bytes());
    fs::write(note_path(dir, &id), seal(&test_key(), &payload)?)?;
    drop(v);
    let v = Vault::open_with_key(dir, test_key())?;
    assert_eq!(v.read_note(&id)?.raw_text, body);
    write_expected(dir, &v)
}

/// One byte of a note's ciphertext flipped. The vault opens; that note does not.
fn broken_tampered_note(dir: &Path) -> Res<()> {
    let mut v = Vault::open_with_key(dir, test_key())?;
    let id = v.capture_note("this note gets one byte changed")?;
    v.capture_note("this note is untouched")?;
    let path = note_path(dir, &id);
    flip_byte(&path)?;
    assert!(open_envelope(&test_key(), &fs::read(&path)?).is_err());
    assert!(v.read_note(&id).is_err());
    Ok(())
}

/// One byte of `tree.tw` ciphertext flipped. The vault must not open.
fn broken_tampered_tree(dir: &Path) -> Res<()> {
    let mut v = Vault::open_with_key(dir, test_key())?;
    let id = v.capture_note("organized before the tree was damaged")?;
    v.process_note(&id, &DefaultNoteProcessor)?;
    drop(v);
    flip_byte(&dir.join("tree.tw"))?;
    assert!(Vault::open_with_key(dir, test_key()).is_err());
    Ok(())
}

/// A whole vault sealed with the other key. Opening it with the test key fails.
fn broken_wrong_key(dir: &Path) -> Res<()> {
    let mut v = Vault::open_with_key(dir, wrong_key())?;
    let id = v.capture_note("sealed with the wrong test key")?;
    v.process_note(&id, &DefaultNoteProcessor)?;
    drop(v);
    assert!(Vault::open_with_key(dir, test_key()).is_err());
    assert!(open_envelope(&test_key(), &fs::read(note_path(dir, &id))?).is_err());
    Ok(())
}

/// Title rules of `DefaultNoteProcessor` and `title_from_body`, as computed by Rust.
fn titles(path: &Path) -> Res<()> {
    let inputs = [
        "one two three",
        "a b c d e f g h i j",
        "a b c d e f g h",
        "   \n",
        "",
        "  Plan   launch  2024-1-5  next\n\nbody",
        "\n\n   Hello    world  \nmore",
        "Ship 2024/3/9 build",
        "Version 1.2.3 stays",
        "Meet on 2024-1-5, then 2025/12/31.",
        "2024/3/9",
        "2024-13-1 bad month",
        "2024-0-1 zero month",
        "2024-1-32 bad day",
        "2024-1-31 last day",
        "12024-1-5 digit before",
        "2024-1-51 digit after",
        "2024-1/5 mixed separators",
        "x2024-01-05y letters around",
        "2024-001-05 three digit month",
        "Café ☕️ au lait 2024-2-30",
        "e\u{301} combining accent",
        "🙂🙂🙂 emoji first",
        "tab\tseparated\twords",
        "windows\r\nline",
        "only\rcarriage return",
        "\u{a0}no-break space lead",
        "\u{3000}ideographic\u{3000}space",
        "line\u{2028}separator",
        "zero\u{200b}width space stays",
        "next\u{85}line char",
        "Supercalifragilisticexpialidocious antidisestablishmentarianism pneumonoultramicroscopicsilicovolcanoconiosis",
        "a b c d e f g hhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhh i",
        "ääääääääääääääääääääääääääääääääääääääääääääääääääääääääääää",
        "äääääääääääääääääääääääääääääääääääääääääääääääääääääääääääää",
        "\n\nfirst line blank for title_from_body",
        "  \u{2003}em space then text\u{2003} ",
    ];
    let mut out = String::from("{\n  \"cases\": [\n");
    for (i, input) in inputs.iter().enumerate() {
        let note = Note {
            id: NoteId::parse("00000000000000000000000000000000")?,
            raw_text: (*input).to_string(),
            captured_at: 0,
        };
        let title = DefaultNoteProcessor.process(&note)?.title;
        let body_title = title_from_body(input);
        let _ = write!(
            out,
            "    {{\"input\": {}, \"processorTitle\": {}, \"titleFromBody\": {}}}{}\n",
            json_str(input),
            json_str(&title),
            json_str(&body_title),
            if i + 1 == inputs.len() { "" } else { "," }
        );
    }
    out.push_str("  ]\n}\n");
    fs::write(path, out)?;
    Ok(())
}

fn note_path(dir: &Path, id: &NoteId) -> PathBuf {
    dir.join("notes").join(format!("{}.tw", id.as_str()))
}

/// Flip the low bit of a byte inside the ciphertext (past magic and nonce).
fn flip_byte(path: &Path) -> Res<()> {
    let mut bytes = fs::read(path)?;
    let at = 4 + 12 + 2;
    assert!(bytes.len() > at + 16);
    bytes[at] ^= 0x01;
    fs::write(path, bytes)?;
    Ok(())
}

fn write_expected(dir: &Path, v: &Vault) -> Res<()> {
    let stream = v.list_stream()?;
    let forest = v.list_tree()?;
    let mut out = String::from("{\n  \"formatVersion\": 1,\n  \"stream\": [");
    for (i, item) in stream.iter().enumerate() {
        out.push_str(if i == 0 { "\n" } else { ",\n" });
        let (node_id, title) = match &item.status {
            StreamStatus::Queued => ("null".to_string(), "null".to_string()),
            StreamStatus::Organized { node_id, title } => {
                (json_str(node_id.as_str()), json_str(title))
            }
        };
        let _ = write!(
            out,
            "    {{\"id\": {}, \"capturedAt\": {}, \"rawText\": {}, \"nodeId\": {}, \"title\": {}}}",
            json_str(item.id.as_str()),
            item.captured_at,
            json_str(&item.raw_text),
            node_id,
            title
        );
    }
    out.push_str(if stream.is_empty() { "],\n" } else { "\n  ],\n" });
    out.push_str("  \"roots\": [");
    out.push_str(
        &forest
            .iter()
            .map(|n| json_str(n.id.as_str()))
            .collect::<Vec<_>>()
            .join(", "),
    );
    out.push_str("],\n  \"nodes\": [");
    let mut flat = Vec::new();
    flatten(&forest, &mut flat);
    for (i, n) in flat.iter().enumerate() {
        out.push_str(if i == 0 { "\n" } else { ",\n" });
        let parent = n
            .parent_id
            .as_ref()
            .map(|p| json_str(p.as_str()))
            .unwrap_or_else(|| "null".into());
        let children = n
            .child_ids
            .iter()
            .map(|c| json_str(c.as_str()))
            .collect::<Vec<_>>()
            .join(", ");
        let _ = write!(
            out,
            "    {{\"id\": {}, \"title\": {}, \"parentId\": {}, \"childIds\": [{}], \"sourceNoteId\": {}, \"createdAt\": {}}}",
            json_str(n.id.as_str()),
            json_str(&n.title),
            parent,
            children,
            json_str(n.source_note_id.as_str()),
            n.created_at
        );
    }
    out.push_str(if flat.is_empty() { "]\n}\n" } else { "\n  ]\n}\n" });
    fs::write(dir.join("expected.json"), out)?;
    Ok(())
}

/// Depth-first, in child order.
fn flatten<'a>(nodes: &'a [TreeNode], out: &mut Vec<&'a TreeNode>) {
    for n in nodes {
        out.push(n);
        flatten(&n.children, out);
    }
}

fn json_str(s: &str) -> String {
    let mut out = String::with_capacity(s.len() + 2);
    out.push('"');
    for c in s.chars() {
        match c {
            '"' => out.push_str("\\\""),
            '\\' => out.push_str("\\\\"),
            '\n' => out.push_str("\\n"),
            '\r' => out.push_str("\\r"),
            '\t' => out.push_str("\\t"),
            c if (c as u32) < 0x20 || c == '\u{85}' || c == '\u{2028}' || c == '\u{2029}' => {
                let _ = write!(out, "\\u{:04x}", c as u32);
            }
            c => out.push(c),
        }
    }
    out.push('"');
    out
}
