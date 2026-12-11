const MODAL_MS = 240;

const el = {
  compose: document.getElementById("compose"),
  inbox: document.getElementById("inbox"),
  inboxSection: document.getElementById("inbox-section"),
  tree: document.getElementById("tree"),
  emptyHint: document.getElementById("empty-hint"),
  boardScroll: document.getElementById("board-scroll"),
  btnSend: document.getElementById("btn-send"),
  btnHome: document.getElementById("btn-home"),
  modal: document.getElementById("modal"),
  modalBackdrop: document.getElementById("modal-backdrop"),
  modalTitle: document.getElementById("modal-title"),
  modalBody: document.getElementById("modal-body"),
  btnModalClose: document.getElementById("btn-modal-close"),
};

/** @type {string | null} */
let attachParentId = null;
/** @type {string | null} */
let attachParentTitle = null;
/** @type {Set<string>} */
const collapsed = new Set();
let modalClosing = false;

function titleFromLine(firstLine) {
  if (!firstLine) return "Untitled";
  const words = firstLine.split(/\s+/).filter(Boolean);
  let title = words.slice(0, 8).join(" ");
  if ([...title].length > 60) {
    title = [...title].slice(0, 57).join("") + "…";
  }
  if (words.length > 8) title += "…";
  return title;
}

function normalizeDates(text) {
  return String(text).replace(/\b(\d{4})[-/](\d{1,2})[-/](\d{1,2})\b/g, (all, y, m, d) => {
    const month = Number(m);
    const day = Number(d);
    if (month < 1 || month > 12 || day < 1 || day > 31) return all;
    return `${y}-${String(month).padStart(2, "0")}-${String(day).padStart(2, "0")}`;
  });
}

function titleFromRaw(raw) {
  const lines = String(raw || "").split(/\r?\n/);
  let line = "";
  for (const l of lines) {
    if (l.trim()) {
      line = l.trim();
      break;
    }
  }
  const collapsed = line.split(/\s+/).filter(Boolean).join(" ");
  return titleFromLine(normalizeDates(collapsed));
}

const mockVault = (() => {
  /** @type {{ id: string, rawText: string, capturedAt: number }[]} */
  let notes = [];
  /** @type {Map<string, {
   *   id: string,
   *   title: string,
   *   parentId: string | null,
   *   childIds: string[],
   *   sourceNoteId: string,
   *   createdAt: number
   * }>} */
  const nodes = new Map();
  /** @type {string[]} */
  let rootIds = [];
  let seq = 0;

  function nextId() {
    seq += 1;
    return seq.toString(16).padStart(32, "0");
  }

  function toNote(n) {
    return { id: n.id, rawText: n.rawText, capturedAt: n.capturedAt };
  }

  function forestOf(ids) {
    return ids.map((id) => {
      const n = nodes.get(id);
      return {
        id: n.id,
        title: n.title,
        parentId: n.parentId,
        childIds: [...n.childIds],
        sourceNoteId: n.sourceNoteId,
        createdAt: n.createdAt,
        children: forestOf(n.childIds),
      };
    });
  }

  function isAncestor(ancestorId, nodeId) {
    let cur = nodeId;
    while (cur) {
      if (cur === ancestorId) return true;
      cur = nodes.get(cur)?.parentId;
    }
    return false;
  }

  return {
    async capture_note({ rawText }) {
      if (!String(rawText || "").trim()) throw new Error("note body is empty");
      const id = nextId();
      notes.push({
        id,
        rawText,
        capturedAt: Math.floor(Date.now() / 1000),
      });
      return id;
    },
    async process_note({ noteId }) {
      const existing = [...nodes.values()].find((n) => n.sourceNoteId === noteId);
      if (existing) return existing.id;
      const note = notes.find((n) => n.id === noteId);
      if (!note) throw new Error("note not found");
      const id = nextId();
      nodes.set(id, {
        id,
        title: titleFromRaw(note.rawText),
        parentId: null,
        childIds: [],
        sourceNoteId: noteId,
        createdAt: Math.floor(Date.now() / 1000),
      });
      rootIds.push(id);
      return id;
    },
    async list_unprocessed() {
      return notes
        .filter((n) => ![...nodes.values()].some((node) => node.sourceNoteId === n.id))
        .sort((a, b) => b.capturedAt - a.capturedAt || a.id.localeCompare(b.id))
        .map(toNote);
    },
    async list_tree() {
      return forestOf(rootIds);
    },
    async add_subnode({ parentId, rawText }) {
      const parent = nodes.get(parentId);
      if (!parent) throw new Error("node not found");
      const noteId = await this.capture_note({ rawText });
      const id = nextId();
      nodes.set(id, {
        id,
        title: titleFromRaw(rawText),
        parentId,
        childIds: [],
        sourceNoteId: noteId,
        createdAt: Math.floor(Date.now() / 1000),
      });
      parent.childIds.push(id);
      return id;
    },
    async reparent_node({ nodeId, parentId }) {
      const node = nodes.get(nodeId);
      if (!node) throw new Error("node not found");
      const nextParent = parentId || null;
      if (nextParent === nodeId) throw new Error("reparent would create a cycle");
      if (nextParent && !nodes.has(nextParent)) throw new Error("node not found");
      if (nextParent && isAncestor(nodeId, nextParent)) {
        throw new Error("reparent would create a cycle");
      }
      if (node.parentId === nextParent) return;
      if (node.parentId) {
        const old = nodes.get(node.parentId);
        if (old) old.childIds = old.childIds.filter((c) => c !== nodeId);
      } else {
        rootIds = rootIds.filter((id) => id !== nodeId);
      }
      node.parentId = nextParent;
      if (nextParent) nodes.get(nextParent).childIds.push(nodeId);
      else rootIds.push(nodeId);
    },
    async get_source({ nodeId }) {
      const node = nodes.get(nodeId);
      if (!node) throw new Error("node not found");
      const note = notes.find((n) => n.id === node.sourceNoteId);
      if (!note) throw new Error("note not found");
      return toNote(note);
    },
  };
})();

function invoke(cmd, args = {}) {
  const core = window.__TAURI__?.core;
  if (core?.invoke) return core.invoke(cmd, args);
  if (typeof mockVault[cmd] !== "function") {
    return Promise.reject(new Error(`unknown command: ${cmd}`));
  }
  return mockVault[cmd](args);
}

function whenLabel(unix) {
  const now = Math.floor(Date.now() / 1000);
  const age = Math.max(0, now - (unix || now));
  if (age < 120) return "Now";
  if (age < 18 * 3600) return "Today";
  if (age < 42 * 3600) return "Yesterday";
  const days = [
    "Thursday",
    "Friday",
    "Saturday",
    "Sunday",
    "Monday",
    "Tuesday",
    "Wednesday",
  ];
  return days[Math.floor((unix || 0) / 86400) % 7];
}

function updateSendEnabled() {
  el.btnSend.disabled = el.compose.value.trim().length === 0;
}

function resizeCompose() {
  const node = el.compose;
  node.style.height = "auto";
  const maxPx = parseFloat(getComputedStyle(node).maxHeight) || 152;
  node.style.height = `${Math.min(node.scrollHeight, maxPx)}px`;
}

function setAttachParent(id, title) {
  attachParentId = id;
  attachParentTitle = title || null;
  if (id) {
    el.compose.placeholder = `Add under ${title || "this note"}…`;
  } else {
    el.compose.placeholder = "What's new?";
  }
  document
    .querySelectorAll(".tree-row.is-attach")
    .forEach((n) => n.classList.remove("is-attach"));
  if (id) {
    const row = el.tree.querySelector(`.tree-row[data-id="${id}"]`);
    if (row) row.classList.add("is-attach");
  }
  el.compose.focus();
}

function isModalOpen() {
  return el.modal.classList.contains("is-open") && !el.modal.classList.contains("hidden");
}

function openModal(body, unix, heading) {
  modalClosing = false;
  el.modalTitle.textContent = heading || whenLabel(unix);
  el.modalBody.textContent = body || "";
  el.modal.classList.remove("hidden", "is-closing");
  el.modal.removeAttribute("hidden");
  requestAnimationFrame(() => {
    el.modal.classList.add("is-open");
  });
  el.btnModalClose.focus();
}

function closeModal() {
  if (!isModalOpen() || modalClosing) return;
  modalClosing = true;
  el.modal.classList.add("is-closing");
  el.modal.classList.remove("is-open");
  window.setTimeout(() => {
    el.modal.classList.add("hidden");
    el.modal.classList.remove("is-closing");
    el.modal.setAttribute("hidden", "");
    el.modalTitle.textContent = "";
    el.modalBody.textContent = "";
    modalClosing = false;
    el.compose.focus();
  }, MODAL_MS);
}

function pulseSend() {
  el.btnSend.classList.remove("is-sending");
  void el.btnSend.offsetWidth;
  el.btnSend.classList.add("is-sending");
  window.setTimeout(() => el.btnSend.classList.remove("is-sending"), 340);
}

function iconChevron() {
  const svg = document.createElementNS("http://www.w3.org/2000/svg", "svg");
  svg.setAttribute("viewBox", "0 0 16 16");
  svg.setAttribute("width", "12");
  svg.setAttribute("height", "12");
  svg.setAttribute("aria-hidden", "true");
  svg.innerHTML =
    '<path d="M6 3.5 11 8 6 12.5" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round"/>';
  return svg;
}

function makeAction(label, title, onClick) {
  const btn = document.createElement("button");
  btn.type = "button";
  btn.className = "tree-action";
  btn.textContent = label;
  btn.title = title;
  btn.setAttribute("aria-label", title);
  btn.addEventListener("click", (e) => {
    e.stopPropagation();
    onClick();
  });
  return btn;
}

function findInForest(nodes, id, parent = null, prev = null, index = -1) {
  for (let i = 0; i < nodes.length; i += 1) {
    const node = nodes[i];
    const siblingPrev = i > 0 ? nodes[i - 1] : null;
    if (node.id === id) {
      return { node, parent, prev: siblingPrev, index: i, siblings: nodes };
    }
    const nested = findInForest(node.children, id, node, siblingPrev, i);
    if (nested) return nested;
  }
  return null;
}

function makeInboxRow(note) {
  const li = document.createElement("li");
  const btn = document.createElement("button");
  btn.type = "button";
  btn.className = "inbox-row";
  btn.setAttribute("aria-label", "Open capture");

  const preview = document.createElement("p");
  preview.className = "feed-preview";
  preview.textContent = note.rawText || "";

  const meta = document.createElement("div");
  meta.className = "row-meta";
  const when = document.createElement("span");
  when.textContent = whenLabel(note.capturedAt);
  const convert = document.createElement("button");
  convert.type = "button";
  convert.className = "text-action";
  convert.textContent = "Convert";
  convert.addEventListener("click", (e) => {
    e.stopPropagation();
    convertNote(note.id).catch(console.error);
  });
  meta.append(when, convert);

  btn.append(preview, meta);
  btn.addEventListener("click", () => {
    openModal(note.rawText || "", note.capturedAt, "Original");
  });
  li.append(btn);
  return li;
}

function makeTreeItem(node, forest, depth) {
  const li = document.createElement("li");
  li.className = "tree-item";
  li.setAttribute("role", "treeitem");
  if (node.children.length) {
    li.setAttribute("aria-expanded", collapsed.has(node.id) ? "false" : "true");
  }

  const row = document.createElement("div");
  row.className = "tree-row" + (attachParentId === node.id ? " is-attach" : "");
  row.dataset.id = node.id;
  row.style.setProperty("--depth", String(depth));

  const twist = document.createElement("button");
  twist.type = "button";
  twist.className = "twist" + (node.children.length ? "" : " is-leaf");
  twist.disabled = node.children.length === 0;
  twist.setAttribute("aria-label", collapsed.has(node.id) ? "Expand" : "Collapse");
  twist.append(iconChevron());
  if (collapsed.has(node.id)) twist.classList.add("is-collapsed");
  twist.addEventListener("click", (e) => {
    e.stopPropagation();
    if (!node.children.length) return;
    if (collapsed.has(node.id)) collapsed.delete(node.id);
    else collapsed.add(node.id);
    refresh().catch(console.error);
  });

  const body = document.createElement("button");
  body.type = "button";
  body.className = "tree-main";
  body.setAttribute("aria-label", `Open original for ${node.title}`);
  const title = document.createElement("p");
  title.className = "tree-title";
  title.textContent = node.title || "Untitled";
  const when = document.createElement("span");
  when.className = "feed-meta";
  when.textContent = whenLabel(node.createdAt);
  body.append(title, when);
  body.addEventListener("click", () => openSource(node.id).catch(console.error));

  const actions = document.createElement("div");
  actions.className = "tree-actions";
  const loc = findInForest(forest, node.id);
  const canIndent = Boolean(loc?.prev);
  const canOutdent = Boolean(node.parentId);
  actions.append(
    makeAction("←", "Outdent", () => {
      if (!canOutdent) return;
      const grandparent = loc?.parent?.parentId || null;
      reparent(node.id, grandparent).catch(console.error);
    }),
    makeAction("→", "Indent", () => {
      if (!canIndent) return;
      collapsed.delete(loc.prev.id);
      reparent(node.id, loc.prev.id).catch(console.error);
    }),
    makeAction("+", "Add a nested note", () => {
      collapsed.delete(node.id);
      setAttachParent(node.id, node.title);
    }),
  );
  if (!canOutdent) actions.children[0].disabled = true;
  if (!canIndent) actions.children[1].disabled = true;

  row.append(twist, body, actions);
  li.append(row);

  if (node.children.length && !collapsed.has(node.id)) {
    const group = document.createElement("ul");
    group.className = "tree";
    group.setAttribute("role", "group");
    for (const child of node.children) {
      group.append(makeTreeItem(child, forest, depth + 1));
    }
    li.append(group);
  }
  return li;
}

async function refresh() {
  const [inbox, forest] = await Promise.all([
    invoke("list_unprocessed"),
    invoke("list_tree"),
  ]);
  el.inbox.replaceChildren();
  for (const note of inbox) {
    el.inbox.append(makeInboxRow(note));
  }
  el.inboxSection.hidden = inbox.length === 0;

  el.tree.replaceChildren();
  for (const node of forest) {
    el.tree.append(makeTreeItem(node, forest, 0));
  }
  const empty = inbox.length === 0 && forest.length === 0;
  el.emptyHint.hidden = !empty;
  if (attachParentId) {
    const row = el.tree.querySelector(`.tree-row[data-id="${attachParentId}"]`);
    if (row) row.classList.add("is-attach");
    else setAttachParent(null, null);
  }
}

async function convertNote(noteId) {
  await invoke("process_note", { noteId });
  await refresh();
}

async function openSource(nodeId) {
  const note = await invoke("get_source", { nodeId });
  openModal(note.rawText || "", note.capturedAt, "Original");
}

async function reparent(nodeId, parentId) {
  await invoke("reparent_node", {
    nodeId,
    parentId: parentId || null,
  });
  await refresh();
}

async function send() {
  const rawText = el.compose.value;
  if (!rawText.trim()) return;
  pulseSend();
  if (attachParentId) {
    await invoke("add_subnode", {
      parentId: attachParentId,
      rawText,
    });
    collapsed.delete(attachParentId);
  } else {
    await invoke("capture_note", { rawText });
  }
  el.compose.value = "";
  resizeCompose();
  updateSendEnabled();
  await refresh();
  el.compose.focus();
}

function onComposeInput() {
  updateSendEnabled();
  resizeCompose();
}

function onComposeKeyDown(e) {
  if (e.key !== "Enter") return;
  if (e.shiftKey) return;
  if (e.isComposing || e.keyCode === 229) return;
  e.preventDefault();
  if (!el.btnSend.disabled) send().catch(console.error);
}

function onKeyDown(e) {
  if (e.key === "Escape") {
    if (isModalOpen()) {
      e.preventDefault();
      closeModal();
      return;
    }
    if (attachParentId) {
      e.preventDefault();
      setAttachParent(null, null);
      return;
    }
    if (document.activeElement === el.compose) {
      e.preventDefault();
      el.compose.blur();
    }
  }
}

function goHome() {
  if (isModalOpen()) closeModal();
  setAttachParent(null, null);
  el.compose.focus();
}

el.compose.addEventListener("input", onComposeInput);
el.compose.addEventListener("keydown", onComposeKeyDown);
el.btnSend.addEventListener("click", () => {
  if (!el.btnSend.disabled) send().catch(console.error);
});
el.btnHome.addEventListener("click", goHome);
el.btnModalClose.addEventListener("click", closeModal);
el.modalBackdrop.addEventListener("click", closeModal);
window.addEventListener("keydown", onKeyDown);

updateSendEnabled();
resizeCompose();
refresh()
  .then(() => el.compose.focus())
  .catch((err) => {
    console.error(err);
    el.compose.focus();
  });
