//! Tauri shell for the input stream and nested node tree.
//! Vault IO stays in `tinkerway-vault`. Commands return DTOs only — never the master key.

use std::sync::Mutex;

use serde::Serialize;
use tauri::State;
use tinkerway_vault::{
    migrate_legacy_workspace, DefaultNoteProcessor, NodeId, Note, NoteId, StreamItem, StreamStatus,
    TreeNode, Vault, VaultError,
};

struct VaultState {
    vault: Mutex<Vault>,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct NoteDto {
    id: String,
    raw_text: String,
    captured_at: u64,
}

#[derive(Serialize)]
#[serde(tag = "kind", rename_all = "camelCase")]
enum StreamStatusDto {
    Queued,
    #[serde(rename_all = "camelCase")]
    Organized { node_id: String, title: String },
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct StreamItemDto {
    id: String,
    raw_text: String,
    captured_at: u64,
    status: StreamStatusDto,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct TreeNodeDto {
    id: String,
    title: String,
    parent_id: Option<String>,
    child_ids: Vec<String>,
    source_note_id: String,
    created_at: u64,
    children: Vec<TreeNodeDto>,
}

impl From<Note> for NoteDto {
    fn from(n: Note) -> Self {
        Self {
            id: n.id.to_string(),
            raw_text: n.raw_text,
            captured_at: n.captured_at,
        }
    }
}

impl From<StreamStatus> for StreamStatusDto {
    fn from(status: StreamStatus) -> Self {
        match status {
            StreamStatus::Queued => Self::Queued,
            StreamStatus::Organized { node_id, title } => Self::Organized {
                node_id: node_id.to_string(),
                title,
            },
        }
    }
}

impl From<StreamItem> for StreamItemDto {
    fn from(item: StreamItem) -> Self {
        Self {
            id: item.id.to_string(),
            raw_text: item.raw_text,
            captured_at: item.captured_at,
            status: StreamStatusDto::from(item.status),
        }
    }
}

impl From<TreeNode> for TreeNodeDto {
    fn from(n: TreeNode) -> Self {
        Self {
            id: n.id.to_string(),
            title: n.title,
            parent_id: n.parent_id.map(|id| id.to_string()),
            child_ids: n.child_ids.iter().map(|id| id.to_string()).collect(),
            source_note_id: n.source_note_id.to_string(),
            created_at: n.created_at,
            children: n.children.into_iter().map(TreeNodeDto::from).collect(),
        }
    }
}

fn map_err(err: VaultError) -> String {
    err.to_string()
}

fn with_vault<R>(
    state: &State<'_, VaultState>,
    f: impl FnOnce(&Vault) -> Result<R, VaultError>,
) -> Result<R, String> {
    let vault = state
        .vault
        .lock()
        .map_err(|_| "vault lock poisoned".to_string())?;
    f(&vault).map_err(map_err)
}

fn with_vault_mut<R>(
    state: &State<'_, VaultState>,
    f: impl FnOnce(&mut Vault) -> Result<R, VaultError>,
) -> Result<R, String> {
    let mut vault = state
        .vault
        .lock()
        .map_err(|_| "vault lock poisoned".to_string())?;
    f(&mut vault).map_err(map_err)
}

fn processor() -> DefaultNoteProcessor {
    DefaultNoteProcessor
}

#[tauri::command]
fn capture_note(state: State<'_, VaultState>, raw_text: String) -> Result<String, String> {
    with_vault_mut(&state, |vault| {
        vault.capture_note(&raw_text).map(|id| id.to_string())
    })
}

#[tauri::command]
fn process_note(state: State<'_, VaultState>, note_id: String) -> Result<String, String> {
    let id = NoteId::parse(&note_id).map_err(map_err)?;
    with_vault_mut(&state, |vault| {
        vault.process_note(&id, &processor()).map(|id| id.to_string())
    })
}

#[tauri::command]
fn list_unprocessed(state: State<'_, VaultState>) -> Result<Vec<NoteDto>, String> {
    with_vault(&state, |vault| {
        Ok(vault
            .list_unprocessed()?
            .into_iter()
            .map(NoteDto::from)
            .collect())
    })
}

#[tauri::command]
fn list_stream(state: State<'_, VaultState>) -> Result<Vec<StreamItemDto>, String> {
    with_vault(&state, |vault| {
        Ok(vault
            .list_stream()?
            .into_iter()
            .map(StreamItemDto::from)
            .collect())
    })
}

#[tauri::command]
fn list_tree(state: State<'_, VaultState>) -> Result<Vec<TreeNodeDto>, String> {
    with_vault(&state, |vault| {
        Ok(vault.list_tree()?.into_iter().map(TreeNodeDto::from).collect())
    })
}

#[tauri::command]
fn add_subnode(
    state: State<'_, VaultState>,
    parent_id: String,
    raw_text: String,
) -> Result<String, String> {
    let parent = NodeId::parse(&parent_id).map_err(map_err)?;
    with_vault_mut(&state, |vault| {
        vault
            .add_subnode(&parent, &raw_text, &processor())
            .map(|id| id.to_string())
    })
}

#[tauri::command]
fn reparent_node(
    state: State<'_, VaultState>,
    node_id: String,
    parent_id: Option<String>,
) -> Result<(), String> {
    let id = NodeId::parse(&node_id).map_err(map_err)?;
    let parent = match parent_id.as_deref() {
        None | Some("") => None,
        Some(s) => Some(NodeId::parse(s).map_err(map_err)?),
    };
    with_vault_mut(&state, |vault| {
        vault.reparent_node(&id, parent.as_ref())
    })
}

#[tauri::command]
fn get_source(state: State<'_, VaultState>, node_id: String) -> Result<NoteDto, String> {
    let id = NodeId::parse(&node_id).map_err(map_err)?;
    with_vault(&state, |vault| vault.get_source(&id).map(NoteDto::from))
}

#[cfg_attr(mobile, tauri::mobile_entry_point)]
pub fn run() {
    let mut vault = match Vault::unlock_default() {
        Ok(v) => v,
        Err(err) => {
            eprintln!("tinkerway-tauri: could not unlock vault: {err}");
            eprintln!(
                "tinkerway-tauri: need OS keystore for ai.tinkerway.app / vault-master-key \
                 (macOS Keychain; Linux Secret Service or XDG file fallback)"
            );
            std::process::exit(1);
        }
    };

    if let Err(err) = migrate_legacy_workspace(&mut vault, None) {
        eprintln!("tinkerway-tauri: legacy migrate skipped/failed: {err}");
    }

    tauri::Builder::default()
        .manage(VaultState {
            vault: Mutex::new(vault),
        })
        .invoke_handler(tauri::generate_handler![
            capture_note,
            process_note,
            list_unprocessed,
            list_stream,
            list_tree,
            add_subnode,
            reparent_node,
            get_source
        ])
        .run(tauri::generate_context!())
        .expect("error while running tinkerway-tauri");
}
