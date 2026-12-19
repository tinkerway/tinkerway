//! Print a vault's decrypted notes, stream, and tree as JSON for cross-core verification.
//!
//! Usage: cargo run --quiet -p tinkerway-vault --example inspect_vault -- <vault_dir> <key_hex>

use std::env;
use std::process;

use tinkerway_vault::{MasterKey, StreamStatus, TreeNode, Vault};

fn json_escape(s: &str) -> String {
    let mut out = String::with_capacity(s.len() + 2);
    out.push('"');
    for ch in s.chars() {
        match ch {
            '"' => out.push_str("\\\""),
            '\\' => out.push_str("\\\\"),
            '\n' => out.push_str("\\n"),
            '\r' => out.push_str("\\r"),
            '\t' => out.push_str("\\t"),
            c if (c as u32) < 0x20 => {
                out.push_str(&format!("\\u{:04x}", c as u32));
            }
            c => out.push(c),
        }
    }
    out.push('"');
    out
}

fn render_tree_node(node: &TreeNode) -> String {
    let parent = match &node.parent_id {
        Some(id) => json_escape(id.as_str()),
        None => "null".to_string(),
    };
    let child_ids: Vec<String> = node
        .child_ids
        .iter()
        .map(|id| json_escape(id.as_str()))
        .collect();
    let children: Vec<String> = node.children.iter().map(render_tree_node).collect();
    format!(
        "{{\"id\":{},\"title\":{},\"parentId\":{},\"childIds\":[{}],\"sourceNoteId\":{},\"createdAt\":{},\"children\":[{}]}}",
        json_escape(node.id.as_str()),
        json_escape(&node.title),
        parent,
        child_ids.join(","),
        json_escape(node.source_note_id.as_str()),
        node.created_at,
        children.join(",")
    )
}

fn main() {
    let args: Vec<String> = env::args().collect();
    if args.len() != 3 {
        eprintln!("usage: inspect_vault <vault_dir> <key_hex>");
        process::exit(2);
    }
    let key = MasterKey::from_hex(&args[2]).unwrap_or_else(|e| {
        eprintln!("invalid key: {e}");
        process::exit(1);
    });
    let vault = Vault::open_with_key(&args[1], key).unwrap_or_else(|e| {
        eprintln!("open vault failed: {e}");
        process::exit(1);
    });

    let notes = vault.list_notes().unwrap_or_else(|e| {
        eprintln!("list_notes failed: {e}");
        process::exit(1);
    });
    let stream = vault.list_stream().unwrap_or_else(|e| {
        eprintln!("list_stream failed: {e}");
        process::exit(1);
    });
    let tree = vault.list_tree().unwrap_or_else(|e| {
        eprintln!("list_tree failed: {e}");
        process::exit(1);
    });

    let notes_json: Vec<String> = notes
        .iter()
        .map(|n| {
            format!(
                "{{\"id\":{},\"capturedAt\":{},\"rawText\":{}}}",
                json_escape(n.id.as_str()),
                n.captured_at,
                json_escape(&n.raw_text)
            )
        })
        .collect();

    let stream_json: Vec<String> = stream
        .iter()
        .map(|item| match &item.status {
            StreamStatus::Queued => format!(
                "{{\"id\":{},\"capturedAt\":{},\"rawText\":{},\"status\":\"queued\"}}",
                json_escape(item.id.as_str()),
                item.captured_at,
                json_escape(&item.raw_text)
            ),
            StreamStatus::Organized { node_id, title } => format!(
                "{{\"id\":{},\"capturedAt\":{},\"rawText\":{},\"status\":\"organized\",\"nodeId\":{},\"title\":{}}}",
                json_escape(item.id.as_str()),
                item.captured_at,
                json_escape(&item.raw_text),
                json_escape(node_id.as_str()),
                json_escape(title)
            ),
        })
        .collect();

    let tree_json: Vec<String> = tree.iter().map(render_tree_node).collect();

    println!(
        "{{\"notes\":[{}],\"stream\":[{}],\"tree\":[{}]}}",
        notes_json.join(","),
        stream_json.join(","),
        tree_json.join(",")
    );
}
