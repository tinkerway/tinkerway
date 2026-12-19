use std::fs;
use std::path::{Path, PathBuf};
use std::time::{SystemTime, UNIX_EPOCH};

use tinkerway_vault::{MasterKey, NoteId, StreamStatus, Vault, open_envelope};

const TEST_KEY_HEX: &str = "000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f";
const WRONG_KEY_HEX: &str = "ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff";

fn fixtures_root() -> PathBuf {
    PathBuf::from(env!("CARGO_MANIFEST_DIR"))
        .join("../..")
        .join("fixtures/vault-v1")
}

fn copy_dir_recursive(src: &Path, dst: &Path) {
    fs::create_dir_all(dst).unwrap();
    for entry in fs::read_dir(src).unwrap() {
        let entry = entry.unwrap();
        let src_path = entry.path();
        let dst_path = dst.join(entry.file_name());
        if src_path.is_dir() {
            copy_dir_recursive(&src_path, &dst_path);
        } else {
            fs::copy(&src_path, &dst_path).unwrap();
        }
    }
}

fn temp_copy(relative: &str) -> PathBuf {
    let nanos = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap()
        .as_nanos();
    let dst = std::env::temp_dir().join(format!(
        "tw-fixture-{}-{nanos}",
        relative.replace('/', "-")
    ));
    copy_dir_recursive(&fixtures_root().join(relative), &dst);
    dst
}

#[test]
fn reads_populated_vault_fixture() {
    let dir = temp_copy("populated-vault");
    let key = MasterKey::from_hex(TEST_KEY_HEX).unwrap();
    let vault = Vault::open_with_key(&dir, key).unwrap();

    let notes = vault.list_notes().unwrap();
    assert_eq!(notes.len(), 6);

    let legacy_id = NoteId::parse("102030405060708090a0b0c0d0e0f001").unwrap();
    let legacy = vault.read_note(&legacy_id).unwrap();
    assert_eq!(legacy.raw_text, "Legacy title\n\nOriginal Demo v1 body.");
    assert_eq!(legacy.captured_at, 1_700_000_001);

    let stream = vault.list_stream().unwrap();
    assert_eq!(stream.len(), 6);
    assert_eq!(stream[0].id, legacy_id);
    assert!(matches!(stream[0].status, StreamStatus::Queued));

    let queued_count = stream.iter().filter(|s| s.is_queued()).count();
    let organized_count = stream.iter().filter(|s| !s.is_queued()).count();
    assert_eq!(queued_count, 2);
    assert_eq!(organized_count, 4);

    let tree = vault.list_tree().unwrap();
    assert_eq!(tree.len(), 2);
    assert_eq!(tree[0].title, "Project kickoff 2024-01-05 notes");
    assert_eq!(tree[0].children.len(), 1);
    assert_eq!(
        tree[0].children[0].title,
        "Follow up with design team about the outline…"
    );
    assert_eq!(tree[0].children[0].children.len(), 1);
    assert_eq!(
        tree[0].children[0].children[0].title,
        "Nested item\nwith newline & café"
    );
    assert_eq!(tree[1].title, "Second root thought");

    let _ = fs::remove_dir_all(&dir);
}

#[test]
fn reads_empty_tree_vault_fixture() {
    let dir = temp_copy("empty-tree-vault");
    let key = MasterKey::from_hex(TEST_KEY_HEX).unwrap();
    let vault = Vault::open_with_key(&dir, key).unwrap();

    assert_eq!(vault.list_notes().unwrap().len(), 2);
    assert!(vault.list_tree().unwrap().is_empty());
    assert!(vault.list_stream().unwrap().iter().all(|i| i.is_queued()));

    let _ = fs::remove_dir_all(&dir);
}

#[test]
fn rejects_broken_fixtures_and_wrong_key() {
    let root = fixtures_root();
    let key = MasterKey::from_hex(TEST_KEY_HEX).unwrap();
    let wrong_key = MasterKey::from_hex(WRONG_KEY_HEX).unwrap();

    for name in [
        "broken/tampered-byte.tw",
        "broken/tampered-tag.tw",
        "broken/bad-magic.tw",
        "broken/truncated.tw",
    ] {
        let bytes = fs::read(root.join(name)).unwrap();
        assert!(
            open_envelope(&key, &bytes).is_err(),
            "expected {name} to fail open_envelope"
        );
    }

    // Opening populated-vault with wrong key fails on tree.tw decrypt.
    let pop_dir = temp_copy("populated-vault");
    assert!(Vault::open_with_key(&pop_dir, wrong_key.clone()).is_err());
    let _ = fs::remove_dir_all(&pop_dir);

    // Reading notes in empty-tree-vault with wrong key fails.
    let empty_dir = temp_copy("empty-tree-vault");
    let wrong_vault = Vault::open_with_key(&empty_dir, wrong_key).unwrap();
    let first_id = wrong_vault.list_notes().unwrap()[0].id.clone();
    assert!(wrong_vault.read_note(&first_id).is_err());
    let _ = fs::remove_dir_all(&empty_dir);

    // Broken vaults fail on open.
    for rel in [
        "broken/bad-manifest-vault",
        "broken/bad-tree-version-vault",
        "broken/corrupt-tree-vault",
    ] {
        let dir = temp_copy(rel);
        assert!(
            Vault::open_with_key(&dir, key.clone()).is_err(),
            "expected {rel} to fail open"
        );
        let _ = fs::remove_dir_all(&dir);
    }
}
