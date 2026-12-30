// cmux-cockpit left sidebar: the remote `tls` tmux tree, the cockpit's slots,
// and a compact workspace list. Data arrives from `cmux-cockpit` through
// `sidebar.feed.set` as feeds.cockpit; taps go back with `sidebar.feed.emit`
// (key "cockpit", value "<verb>:<arg>").
//
// Install: cmux-cockpit up copies this file to ~/.config/cmux/sidebars/.

const feed = () => (data.feeds() ?? {}).cockpit;
// The Docs tab's rows arrive in their own feed value (each value is size-capped).
const docsFeed = () => (data.feeds() ?? {})["cockpit-docs"];
// Text size follows cmux Settings > Sidebar > Sidebar Font Size (the feeder
// reads it); light/dark and the theme are Settings > Themes.
const scale = () => feed()?.fontScale ?? 1;
const fs = (n) => () => Math.round(n * scale() * 10) / 10;
// One field of the feed that only notifies when its content changes: the feeder
// pushes the whole feed every few seconds (CPU, ages, previews), and without
// this every push re-rendered every row, which made taps feel laggy.
const pick = (fn) => {
  const text = computed(() => JSON.stringify(fn() ?? null));
  return computed(() => JSON.parse(text()));
};
const previews = pick(() => feed()?.previews);
const feedSlots = pick(() => feed()?.slots);
const feedViews = pick(() => feed()?.views);
const send = (value) => cmux("sidebar.feed.emit", { key: "cockpit", value: value });

// Folding and slot targeting are local and instant; the feeder only persists
// them. The feed carries every row with its ancestor folders (`anc`).
const [openLocal, setOpenLocal] = signal(null); // Set of open folder paths, once touched
const openSet = () => openLocal() ?? new Set(feed()?.open ?? []);
function toggleFolder(path) {
  const next = new Set(openSet());
  if (next.has(path)) next.delete(path);
  else next.add(path);
  setOpenLocal(next);
  send("setopen:" + JSON.stringify(Array.from(next)));
}
function setAllFolders(open) {
  // Only the showing tab's folders: the Docs tab's fold state is kept apart.
  const here = (tabRows() ?? []).filter((r) => (r.kind === "folder" && !r.pinned) || (!open && r.kind === "more")).map((r) => r.path);
  const next = new Set(openSet());
  for (const p of here) open ? next.add(p) : next.delete(p);
  setOpenLocal(next);
  send("setopen:" + JSON.stringify(Array.from(next)));
}
// Drag a session onto a folder (or among its sessions) to refile it. The move
// shows at once; the feeder rewrites tmux-groups.conf and the next tree push
// confirms it (a pending move is dropped once the feed agrees).
const [pendingMoves, setPendingMoves] = signal({}); // session name -> folder path
const PINNED = "\u2605"; // the "Needs you" folder: always open, not a drop target
const RECENT = "\u25f7"; // "Recent": sessions opened in the last 24h; always open, not a drop target
const AGENT_GLYPH = { working: "\u25D0", waiting: "\u25C6", done: "\u2713" };
const AGENT_COLOR = { working: "#5A8DEE", waiting: "orange", done: "green" };
const DOC_COLOR = { E: "#5A8DEE", S: "#30B0C7", H: "orange", P: "#AF52DE" };
const docHelp = (row) => {
  const full = docById().get(row.id) ?? row; // tab lists leave the summary to the All tree
  return [row.name, full.summary, full.tags && `# ${full.tags}`, row.tmux && `from tmux ${row.tmux}`, row.url].filter(Boolean).join("\n");
};
const folderOf = (r) => (r.anc ?? [])[(r.anc ?? []).length - 1];
// Tree tabs: Recent (by time), Hot (last 48h by topic, grouped by the tls
// agent), All (the tmux-groups.conf folders). Switching is local and instant.
const [tabLocal, setTabLocal] = signal(null);
const treeTab = () => {
  const t = tabLocal() ?? feed()?.treeView ?? "all";
  return t === "docs" ? "all" : t; // Docs used to be a tab; it is its own mode now
};
// Two modes: tmux sessions, or Docs (what agents published). The header's
// buttons switch, and so does a cmux.json shortcut that emits "mode:toggle";
// the feeder keeps the mode, a click shows at once.
const [modeOverride, setModeOverride] = signal(null);
const sidebarMode = () => {
  const real = feed()?.mode ?? "sessions";
  if (modeOverride() !== null && modeOverride() === real) setModeOverride(null); // caught up
  return modeOverride() ?? real;
};
function setMode(m) {
  setModeOverride(m);
  send("mode:" + m);
}
const TAB_ROWS = { all: "rows", recent: "rowsRecent", hot: "rowsHot" };
const onDocs = () => sidebarMode() === "docs";
// The docs list is large: keep the same array until the feeder's revision
// changes (signals skip writes of the same value), so feed pushes and
// keystrokes don't rebuild it.
let docsCache = { rev: undefined, lists: null };
const docLists = computed(() => {
  const f = docsFeed();
  if (!f) return null;
  if (f.rev !== docsCache.rev || !f.rev) {
    docsCache = { rev: f.rev, lists: { all: f.rows ?? [], recent: f.recent ?? [], new: f.new ?? [], popular: f.popular ?? [] } };
  }
  return docsCache.lists;
});
const docRows = () => docLists()?.all ?? null; // the All tree
// Docs tabs: Recent (pages you opened, last first), New (created), Popular
// (opened 2+ times in 30 days), All (project / topic tree). Open history comes
// from the host's als (your Chrome visits and sidebar clicks).
const [docTabLocal, setDocTabLocal] = signal(null);
// Until you pick one: Recent, or All when the host has no open history yet.
const docTab = () => docTabLocal() ?? feed()?.docTab ?? (docLists()?.recent?.length ? "recent" : "all");
const sessionTabRows = pick(() => feed()?.[TAB_ROWS[treeTab()]] ?? feed()?.rows);
const tabRows = computed(() => (onDocs() ? docLists()?.[docTab()] ?? null : sessionTabRows()));
const allRows = computed(() => {
  let rows = tabRows() ?? [];
  if (onDocs() || treeTab() !== "all") return rows; // refiling by drag only makes sense in the folder tree
  const moves = pendingMoves();
  const names = Object.keys(moves);
  if (!names.length) return rows;
  for (const name of names) {
    const cur = rows.find((r) => r.kind === "session" && r.name === name);
    const dest = rows.find((r) => r.kind === "folder" && r.path === moves[name]);
    if (!cur || !dest || folderOf(cur) === dest.path) continue;
    rows = rows.filter((r) => r !== cur);
    const at = rows.indexOf(dest) + 1;
    const moved = { ...cur, level: dest.level + 1, anc: [...(dest.anc ?? []), dest.path] };
    rows = [...rows.slice(0, at), moved, ...rows.slice(at)];
  }
  return rows;
});
// Fuzzy find: typed letters must appear in order in the session name.
const [query, setQuery] = signal("");
const fuzzy = (q, name) => {
  let i = 0;
  const n = name.toLowerCase();
  for (const ch of q.toLowerCase()) {
    i = n.indexOf(ch, i);
    if (i < 0) return false;
    i += 1;
  }
  return true;
};
// Search covers every session (the All tab's rows), whichever tab is showing;
// in Docs mode it covers the docs instead. A query naming the tmux (agent)
// session that published a page ranks that session's pages first, newest
// first; otherwise every word must appear in the title, summary, tags, link,
// project or topic (title hits first), newest first within each rank.
const everyRow = pick(() => feed()?.rows);
const DOC_RESULTS_MAX = 80;
// Every doc any Docs tab carries, once: the All tree's rows (with summary and
// tags) first, then pages only a tab list has (older but opened).
const docUniverse = computed(() => {
  const l = docLists();
  if (!l) return [];
  const out = l.all.filter((r) => r.kind === "doc");
  const seen = new Set(out.map((r) => r.id));
  for (const r of [...l.recent, ...l.popular, ...l.new]) if (!seen.has(r.id)) { seen.add(r.id); out.push(r); }
  return out;
});
const docIndex = computed(() => {
  const names = new Map((docRows() ?? []).filter((r) => r.kind === "folder").map((r) => [r.path, r.name]));
  return docUniverse()
    .map((r) => {
      const tmux = (r.tmux ?? "").toLowerCase();
      return {
        r,
        tmux,
        tmuxBase: tmux.split("/")[0],
        title: (r.name ?? "").toLowerCase(),
        hay: [r.name, r.summary, r.tags, r.url, r.tmux, ...(r.anc ?? []).map((a) => names.get(a))].join(" ").toLowerCase(),
      };
    });
});
function docScore(d, q, words) {
  if (d.tmux && (d.tmux === q || d.tmuxBase === q)) return 6;
  if (d.tmux && d.tmux.startsWith(q)) return 5;
  if (d.tmux && words.every((w) => d.tmux.includes(w))) return 4;
  if (words.every((w) => d.title.includes(w))) return 3;
  if (words.every((w) => d.hay.includes(w))) return 2;
  return fuzzy(q, d.title) ? 1 : 0;
}
const docMatches = (raw) => {
  const q = raw.toLowerCase();
  const words = q.split(/\s+/).filter(Boolean);
  const hits = [];
  for (const d of docIndex()) {
    const score = docScore(d, q, words);
    if (score) hits.push({ d, score });
  }
  hits.sort((a, b) => b.score - a.score || (b.d.r.ts ?? 0) - (a.d.r.ts ?? 0));
  return hits.slice(0, DOC_RESULTS_MAX).map(({ d }) => ({ ...d.r, level: 0, anc: [], sub: d.r.tmux || "" }));
};
const matches = computed(() => {
  const q = query().trim();
  if (!q) return null;
  if (onDocs()) return docMatches(q);
  const seen = new Set();
  return (everyRow() ?? []).filter((r) => {
    if (r.kind !== "session" || seen.has(r.name) || !fuzzy(q, r.name)) return false;
    seen.add(r.name);
    return true;
  }).map((r) => ({ ...r, level: 0, anc: [] }));
});
const visibleRows = computed(() => {
  const found = matches();
  if (found) return found;
  const open = openSet();
  return allRows().filter((r) => (r.anc ?? []).every((a) => a === PINNED || a === RECENT || open.has(a)));
});

// Keyboard: Focus Sidebar (bind it, e.g. cmd+shift+space) lands in the search
// field. Up/Down move a highlight: with a query over Claude's matches, then the
// name matches; without one over the visible tree. Return opens a session or
// folds a folder, Tab asks Claude, Escape clears. The highlight follows a row
// key, so folding keeps it in place.
const [selKey, setSelKey] = signal(null);
const [navActive, setNavActive] = signal(false);
const rawFindFeed = pick(() => feed()?.find);
// Claude's answer for the mode showing (sessions or docs) only.
const findFeed = () => {
  const f = rawFindFeed();
  return f && (f.kind ?? "sessions") === (onDocs() ? "docs" : "sessions") ? f : null;
};
const docById = computed(() => new Map(docUniverse().map((r) => [r.id, r])));
const navItems = computed(() => {
  if (!query().trim()) {
    return visibleRows().map((r) => ({ key: "l:" + r.id, row: r }));
  }
  if (onDocs()) {
    const byId = docById();
    const items = (findFeed()?.matches ?? [])
      .map((m) => byId.get("doc:" + m.session))
      .filter(Boolean)
      .map((r) => ({ key: "c:" + r.id, row: r }));
    const seen = new Set(items.map((i) => i.row.id));
    for (const r of visibleRows()) if (!seen.has(r.id)) items.push({ key: "l:" + r.id, row: r });
    return items;
  }
  const items = (findFeed()?.matches ?? []).map((m) => ({ key: "c:" + m.session, row: { kind: "session", name: m.session } }));
  const seen = new Set(items.map((i) => i.row.name));
  for (const r of matches() ?? []) {
    if (!seen.has(r.name)) items.push({ key: "l:" + r.id, row: r });
    seen.add(r.name);
  }
  return items;
});
const selIndex = () => {
  const items = navItems();
  const i = items.findIndex((it) => it.key === selKey());
  return i >= 0 ? i : 0;
};
const selectedKey = () => {
  if (!navActive() && !query().trim()) return null;
  const items = navItems();
  return items.length ? items[selIndex()].key : null;
};
function resetNav() {
  setSelKey(null);
  setNavActive(false);
}
function activate(row) {
  if (row.kind === "doc") {
    send(`openext:${row.url}`);
    return true;
  }
  if (row.kind === "session") {
    send(`put:${row.name}`);
    return true;
  }
  if (row.kind === "more" || (row.kind === "folder" && !row.pinned)) toggleFolder(row.path);
  return false;
}
function search() {
  return HStack({ spacing: 4 }, [
    Image("magnifyingglass").font(fs(10)).secondary(),
    TextField(() => query(), {
      placeholder: "Find (Tab: ask Claude)",
      autofocus: false,
      focusTarget: true,
      onEdit: (v) => {
        setQuery(typeof v === "string" ? v : v?.text ?? "");
        resetNav();
      },
      onKey: (k) => {
        const items = navItems();
        if (k === "tab") {
          if (query().trim()) send(askVerb() + query().trim());
          return;
        }
        if (!items.length) return;
        const from = navActive() || query().trim() ? selIndex() : k === "down" ? -1 : items.length;
        const to = Math.max(0, Math.min(items.length - 1, from + (k === "down" ? 1 : -1)));
        setSelKey(items[to].key);
        setNavActive(true);
      },
      onSubmit: (v, info) => {
        if (info?.reason === "blur") return; // clicking a row or elsewhere keeps the query
        const items = navItems();
        const item = (navActive() || query().trim()) && items.length ? items[selIndex()] : null;
        if (!item) {
          if (query().trim()) send(askVerb() + query().trim());
          return;
        }
        if (activate(item.row)) {
          setQuery("");
          resetNav();
        }
      },
      onCancel: () => {
        setQuery("");
        resetNav();
      },
    }).font(fs(12)),
  ]).paddingHorizontal(8).paddingVertical(2);
}
// Ask Claude: the query goes to a Claude session on the host, which ranks
// sessions by what they are about (cwd and recent output), not only by name.
// In Docs mode it ranks the published pages instead (finddoc:).
const askVerb = () => (onDocs() ? "finddoc:" : "find:");
const askItems = computed(() => {
  const q = query().trim();
  const f = findFeed();
  const docs = onDocs();
  const items = [];
  if (q && !(f?.running && f.query === q)) items.push({ key: "ask", kind: "ask", q, docs });
  if (f) {
    items.push({ key: "status", kind: "status", text: f.text, running: f.running });
    const byId = docById();
    (f.matches ?? []).forEach((m, i) => {
      if (!docs) {
        items.push({ key: "m\u0001" + m.session, kind: "match", rank: i + 1, name: m.session, why: m.why, sel: "c:" + m.session });
        return;
      }
      const r = byId.get("doc:" + m.session);
      if (r) items.push({ key: "d\u0001" + m.session, kind: "match", rank: i + 1, name: r.name, why: m.why, url: r.url, sel: "c:" + r.id });
    });
  }
  return items;
});
function askRow(it) {
  const k = it().kind;
  if (k === "ask")
    return HStack({ spacing: 5 }, [
      Image("sparkles").font(fs(10)).color("accent"),
      Text(() => `Ask Claude${it().docs ? " (docs)" : ""}: \u201c${it().q}\u201d`).font(fs(11.5)).color("accent").lineLimit(1),
      Spacer(),
    ])
      .paddingHorizontal(8)
      .paddingVertical(2)
      .cornerRadius(4)
      .hoverBackground("#8882")
      .cursor("pointer")
      .help(() => it().docs
        ? "Send this to the bmux-find Claude session on the host; it ranks the published pages by what they are about"
        : "Send this to the bmux-find Claude session on the host; it ranks sessions by what they are about")
      .onTap(() => send((it().docs ? "finddoc:" : "find:") + it().q));
  if (k === "status")
    return HStack({ spacing: 5 }, [
      Image(() => (it().running ? "hourglass" : "sparkles")).font(fs(10)).secondary(),
      Text(() => it().text).font(fs(10.5)).secondary().lineLimit(1),
      Spacer(),
      Image("xmark.circle.fill").font(fs(10)).secondary().cursor("pointer").help("Clear").onTap(() => send("findclear")),
    ]).paddingHorizontal(8);
  const h = HStack({ spacing: 5 }, [
    Text(() => `${it().rank}`).font(fs(10)).monospaced().secondary().frame(() => ({ width: Math.round(12 * scale()) })),
    Text(() => it().name).font(fs(12)).lineLimit(1).layoutPriority(1),
    Text(() => it().why).font(fs(10)).secondary().lineLimit(1),
    Spacer(),
  ])
    .paddingHorizontal(8)
    .paddingVertical(1)
    .cornerRadius(4)
    .hoverBackground("#8882")
    .cursor("pointer")
    .background(() => (selectedKey() === it().sel ? "#5A8DEE33" : null))
    .help(() => it().why)
    .onTap(() => send(it().url ? `openext:${it().url}` : `put:${it().name}`));
  return it().url ? h : draggable(h, JSON.stringify({ session: it().name }));
}
const ask = () => ForEach({ items: () => askItems(), key: (it) => it.key }, askRow);

function onTreeMove(id, index) {
  const rows = visibleRows();
  const dragged = rows.find((r) => r.id === id);
  if (!dragged || dragged.kind !== "session") return;
  const rest = rows.filter((r) => r.id !== id);
  const above = rest[index - 1];
  if (!above) return;
  const dest = above.kind === "folder" ? above.path : folderOf(above);
  if (!dest || dest === PINNED || dest === RECENT || dest === folderOf(dragged)) return;
  const destRow = rest.find((r) => r.kind === "folder" && r.path === dest);
  setPendingMoves({ ...pendingMoves(), [dragged.name]: dest });
  if (!openSet().has(dest)) toggleFolder(dest);
  send("move:" + JSON.stringify({ name: dragged.name, to: destRow?.ungrouped ? "" : dest }));
}

let activeOverride = null;
const [activeTick, setActiveTick] = signal(0);
function activeSlot() {
  activeTick();
  const real = feed()?.active ?? null; // the focused pane's leaf id
  if (activeOverride !== null && activeOverride === real) activeOverride = null; // caught up
  return activeOverride ?? real;
}
function targetSlot(i, surface) {
  activeOverride = i;
  setActiveTick(activeTick() + 1);
  // Focus right here, without the feeder round trip; the feeder only records it.
  if (surface) cmux("surface.focus", { surface_id: surface });
  send(`slot:${i}`);
}

// Shown until the first feed arrives: one tap starts the cockpit through the
// "cockpit-start" automation rule (cmux-cockpit install-automation).
function startButton() {
  return HStack({ spacing: 6 }, [
    Image("play.circle.fill").color("accent"),
    Text(() => (feed() ? "" : "Start cockpit (cockpit up)")).font(fs(11)).lineLimit(1),
    Spacer(),
  ])
    .opacity(() => (feed() ? 0 : 1))
    .frame(() => ({ height: feed() ? 0 : 24 }))
    .paddingHorizontal(8)
    .hoverBackground("#8882")
    .cornerRadius(5)
    .cursor("pointer")
    .onTap(() => send("start"));
}

const ARRANGE = [
  Button("single  1", () => send("layout:single")),
  Button("cols    1|2", () => send("layout:cols")),
  Button("stack   1|2/3", () => send("layout:stack")),
  Button("grid    2x2", () => send("layout:grid")),
  Button("rows    1/2", () => send("layout:rows")),
];

function modeButton(m, icon, hint) {
  return Image(icon)
    .font(fs(11))
    .color(() => (sidebarMode() === m ? "accent" : "secondary"))
    .padding(3)
    .background(() => (sidebarMode() === m ? "#5A8DEE26" : null))
    .cornerRadius(4)
    .cursor("pointer")
    .fixedSize()
    .help(hint)
    .onTap(() => setMode(m));
}

function header() {
  return HStack({ spacing: 6 }, [
    Circle({ size: 7 }).fill(() => (feed()?.online ? "#30D158" : "orange")),
    Text(() => feed()?.host ?? "cockpit").font(fs(13)).weight("semibold").lineLimit(1),
    Spacer(),
    modeButton("sessions", "terminal", "tmux sessions"),
    modeButton("docs", "doc.text", "Docs: pages your agents published"),
    Image("text.bubble")
      .font(fs(11))
      .color(() => (feed()?.convo ? "accent" : "secondary"))
      .padding(3)
      .background(() => (feed()?.convo ? "#5A8DEE26" : null))
      .cornerRadius(4)
      .cursor("pointer")
      .fixedSize()
      .help("Conversation view for every pane (again: back to the terminals)")
      .onTap(() => send("convo:all")),
    Image("arrow.clockwise").font(fs(11)).secondary().cursor("pointer").fixedSize()
      .help("Refresh: reload the session tree now and re-sync the panes")
      .onTap(() => send("refresh")),
  ])
    .paddingHorizontal(10)
    .paddingVertical(2)
    .help(() => {
      const f = feed();
      if (!f) return "";
      if (!f.online) return `offline: ${f.error || "reconnecting"}`;
      const lat = f.latency == null ? "" : ` · ${f.latency} ms`;
      const rc = f.reconnects ? ` · ${f.reconnects} reconnects` : "";
      return `${f.n} sessions${lat}${rc}`;
    });
}

function sectionTitle(title, extra) {
  return HStack({ spacing: 4 }, [
    Text(title).font(fs(10)).weight("semibold").secondary().fixedSize(),
    Spacer(),
    ...(extra ?? []),
  ]).paddingHorizontal(10).paddingTop(4);
}

// The panes of the current view, in layout order (left/top first). Click
// focuses one; right-click to empty, split or close it.
function slots() {
  return VStack({ spacing: 1 }, [
    sectionTitle("PANES"),
    ForEach({ items: () => feedSlots() ?? [], key: (s) => s.leaf ?? String(s.i) }, (s) =>
    HStack({ spacing: 8 }, [
      Text(() => `${s().i + 1}`)
        .font(fs(10))
        .monospaced()
        .fixedSize()
        .color(() => (activeSlot() === s().leaf ? "accent" : "secondary")),
      Text(() => s().name || "empty")
        .font(fs(12))
        .lineLimit(1)
        .color(() => (s().name ? "primary" : "secondary")),
      Spacer(),
    ])
      .paddingHorizontal(10)
      .paddingVertical(2)
      .background(() => (activeSlot() === s().leaf ? "#5A8DEE26" : null))
      .cornerRadius(5)
      .hoverBackground("#8882")
      .onTap(() => targetSlot(s().leaf, s().surface))
      .contextMenu([
        Button("Split right", () => send(`split:${s().leaf}:right`)),
        Button("Split down", () => send(`split:${s().leaf}:down`)),
        Button("Zoom / unzoom", () => send(`zoom:${s().leaf}`)),
        Button("Empty this pane", () => send(`clear:${s().leaf}`)),
        Button("Close pane", () => send(`close:${s().leaf}`)).destructive(),
      ])
    ),
  ]);
}

// Session rows can be dragged onto a pane (center adds a tab, edges split) on
// cmux builds whose sidebar runtime has .dragPayload.
const draggable = (h, payload) => (typeof h.dragPayload === "function" ? h.dragPayload(payload) : h);

function treeRow(r) {
  const row0 = r();
  const h = treeRowBody(r);
  return row0.kind === "session" ? draggable(h, JSON.stringify({ session: row0.name })) : h;
}

function treeRowBody(r) {
  const isFolder = () => r().kind === "folder";
  return HStack({ spacing: 5 }, [
    // Chevron (folders), star/clock (pinned) or nothing (sessions): fixed width keeps names aligned.
    Text(() => {
      const row = r();
      if (row.kind === "folder" && row.pinned) return row.path === RECENT ? "\u25f7" : "\u2605";
      if (row.kind === "folder" || row.kind === "more") return openSet().has(row.path) ? "\u25be" : "\u25b8";
      if (row.kind === "doc") return row.glyph ?? "";
      return "";
    })
      .font(fs(9))
      .frame(() => ({ width: Math.round(10 * scale()) }))
      .color(() => {
        const row = r();
        if (row.pinned) return row.path === RECENT ? "#30B0C7" : "orange";
        if (row.kind === "doc") return DOC_COLOR[row.glyph] ?? "secondary";
        return "secondary";
      }),
    Text(() => r().name)
      .font(() => (isFolder() ? fs(12)() : fs(12.5)()))
      .lineLimit(1)
      .weight(() => (isFolder() ? "semibold" : "regular"))
      .italic(() => r().kind === "more" || !!r().ungrouped)
      .color(() => {
        const row = r();
        if (row.kind === "more") return "secondary";
        if (row.kind === "folder") return row.pinned ? (row.path === RECENT ? "#30B0C7" : "orange") : row.ungrouped ? "secondary" : "primary";
        return row.idle && !row.slot ? "secondary" : "primary";
      }),
    // Search results in Docs mode: the tmux session that published the page.
    Text(() => r().sub ?? "").font(fs(10)).secondary().lineLimit(1).layoutPriority(-1),
    Spacer(),
    Text(() => {
      const row = r();
      if (row.kind === "more") return "";
      if (row.kind === "folder") return row.waiting ? `\u25C6${row.waiting}` : row.working ? `\u25D0${row.working}` : "";
      return AGENT_GLYPH[row.agent] ?? "";
    })
      .font(fs(10.5))
      .fixedSize()
      .layoutPriority(2)
      .color(() => {
        const row = r();
        if (row.kind === "folder") return row.waiting ? "orange" : "#5A8DEE";
        return AGENT_COLOR[row.agent] ?? "secondary";
      }),
    Text(() => ((r().anc ?? [])[0] === PINNED || r().path === PINNED ? "\u2715" : ""))
      .font(fs(9.5))
      .secondary()
      .fixedSize()
      .padding(2)
      .hoverBackground("#8884")
      .cornerRadius(3)
      .help(() => (r().path === PINNED ? "Ignore all until something new needs you" : "Ignore until it needs you again"))
      .onTap(() => send(`dismiss:${r().path === PINNED ? "*" : r().name}`)),
    // Shown in a pane: a numbered pane badge (so it can't be read as a count
    // like the folders'); otherwise how long since it was used.
    Image(() => (r().slot && r().kind !== "folder" ? `${r().slot}.square.fill` : ""))
      .font(fs(13))
      .color("accent")
      .fixedSize()
      .help(() => (r().slot ? `Open in pane ${r().slot}` : "")),
    // Folder size as a small rounded badge, so it can't be read as an age.
    Text(() => (r().kind === "folder" ? `${r().count}` : ""))
      .font(fs(9.5))
      .fixedSize()
      .secondary()
      .paddingHorizontal(() => (r().kind === "folder" ? 5 : 0))
      .background(() => (r().kind === "folder" ? "#8883" : null))
      .cornerRadius(7),
    Text(() => {
      const row = r();
      if (row.kind === "folder" || row.kind === "more" || row.slot) return "";
      return row.age;
    })
      .font(fs(10.5))
      .monospaced()
      .fixedSize()
      .layoutPriority(2)
      .secondary(),
  ])
    .paddingLeading(() => 6 + Math.round(12 * scale()) * (r().level ?? 0))
    .paddingTrailing(8)
    .paddingVertical(() => (isFolder() ? 2 : 1))
    .background(() => (selectedKey() === "l:" + r().id ? "#5A8DEE33" : r().slot ? "#5A8DEE1F" : null))
    .cornerRadius(4)
    .hoverBackground("#8882")
    .cursor("pointer")
    .fixed(() => r().kind !== "session")
    .help(() => (r().kind === "doc" ? docHelp(r()) : (previews() ?? {})[r().name] || ""))
    .onTap(() => {
      const row = r();
      if (row.kind === "doc") send(`openext:${row.url}`);
      else if (row.kind === "more") toggleFolder(row.path);
      else if (row.kind === "folder") {
        if (!row.pinned) toggleFolder(row.path);
      } else send(`put:${row.name}`);
    })
    .contextMenu(
      // Row keys encode the kind, so the menu shape can be fixed per row.
      r().kind === "folder"
        ? [Button("Expand all", () => setAllFolders(true)), Button("Collapse all", () => setAllFolders(false))]
        : r().kind === "doc"
        ? [
            Button("Open in default browser", () => send(`openext:${r().url}`)),
            Button("Open in a bmux tab", () => send(`opendoc:${r().url}`)),
            Button("Copy link", () => clipboard.write(r().url)),
            ...(r().tmux ? [Divider(), Button(`Go to tmux session ${r().tmux}`, () => send(`put:${r().tmux}`))] : []),
          ]
        : [
            Button("Split right with it", () => send(`splitwith:right:${r().name}`)),
            Button("Split down with it", () => send(`splitwith:down:${r().name}`)),
            ...[1, 2, 3, 4].map((i) => Button(`Open in pane ${i}`, () => send(`putin:#${i}:${r().name}`))),
          ]
    );
}

// Views: named sets of sessions in a layout. Switching detaches the old
// view's tmux clients and attaches the new one's.
const [viewOverride, setViewOverride] = signal(null);
const currentView = () => {
  const real = feed()?.view;
  if (viewOverride() !== null && viewOverride() === real) setViewOverride(null);
  return viewOverride() ?? real;
};
// Double-click a view (or its Rename menu item) to edit its name in place;
// Return commits, Escape cancels. The edit key remounts the row as an editor.
const [editingView, setEditingView] = signal(null);
// Optimistic names: feed name -> {to, at}. Dropped once the feed no longer has
// the old name (applied) or after a few seconds (the feeder refused it).
const viewRenames = new Map();
const [renameTick, setRenameTick] = signal(0);
const viewItems = computed(() => {
  renameTick();
  const editing = editingView();
  const list = feedViews() ?? [];
  const live = new Set(list.map((v) => v.name));
  for (const [from, r] of [...viewRenames]) {
    if (!live.has(from) || Date.now() - r.at > 8000) viewRenames.delete(from);
  }
  return list.map((v) => ({
    ...v,
    shown: viewRenames.get(v.name)?.to ?? v.name,
    // "\u0001" can't occur in a view name (the feeder strips control characters)
    key: (editing === v.name ? "edit\u0001" : "view\u0001") + v.name,
    editing: editing === v.name,
  }));
});
function renameView(feedName, to) {
  setEditingView(null);
  const chars = Array.from((to ?? "").replace(/[\u0000-\u001f\u007f]/g, "").trim().split(/\s+/).join(" "));
  const name = chars.slice(0, 40).join(""); // by code point, so an emoji is never cut in half
  const shown = (viewItems() ?? []).map((v) => v.shown);
  const from = viewRenames.get(feedName)?.to ?? feedName; // the feeder applies renames in order
  if (!name || name === from || shown.includes(name)) return;
  viewRenames.set(feedName, { to: name, at: Date.now() });
  setRenameTick(renameTick() + 1);
  send("renameview:" + JSON.stringify({ from, to: name }));
}
function viewEditor(v) {
  return HStack({ spacing: 6 }, [
    Circle({ size: 6 }).fill(() => (currentView() === v().name ? "accent" : "#8886")),
    TextField(() => v().shown, {
      placeholder: "View name",
      onSubmit: (t) => renameView(v().name, typeof t === "string" ? t : t?.text ?? ""),
      onCancel: () => setEditingView(null),
    }).font(fs(12)),
  ])
    .paddingHorizontal(8)
    .paddingVertical(2);
}
function viewRow(v) {
  const isCurrent = () => currentView() === v().name;
  return HStack({ spacing: 6 }, [
    Circle({ size: 6 }).fill(() => (isCurrent() ? "accent" : "#8886")),
    Text(() => v().shown).font(fs(12)).weight(() => (isCurrent() ? "semibold" : "regular")).lineLimit(1),
    Spacer(),
    Text(() => v().sketch).font(fs(10)).secondary().fixedSize(),
  ])
    .paddingHorizontal(10)
    .paddingVertical(2)
    .cornerRadius(4)
    .background(() => (isCurrent() ? "#5A8DEE22" : null))
    .hoverBackground("#8882")
    .cursor("pointer")
    .help(() => `${v().sessions}\nClick to switch, double-click to rename`)
    .onTap(() => {
      setViewOverride(v().name);
      send("view:" + v().name);
    })
    .onDoubleTap(() => setEditingView(v().name))
    .contextMenu([
      Button("Rename view", () => setEditingView(v().name)),
      Button("Delete view", () => send("delview:" + v().name)).destructive(),
    ]);
}
function views() {
  return VStack({ spacing: 1 }, [
    sectionTitle("VIEWS", [
      Image("plus").font(fs(10)).secondary().cursor("pointer").fixedSize().help("New empty view").onTap(() => send("newview")),
    ]).contextMenu([Button("New view", () => send("newview")), Divider(), ...ARRANGE]),
    ForEach({ items: () => viewItems(), key: (v) => v.key }, (v) => (v().editing ? viewEditor(v) : viewRow(v))),
  ]);
}

function tabs() {
  const current = () => (onDocs() ? docTab() : treeTab());
  const tab = (id, label, hint) =>
    Text(label)
      .font(fs(11))
      .lineLimit(1)
      .fixedSize()
      .weight(() => (current() === id ? "semibold" : "regular"))
      .color(() => (current() === id ? "accent" : "secondary"))
      .paddingHorizontal(8)
      .paddingVertical(2)
      .background(() => (current() === id ? "#5A8DEE26" : null))
      .cornerRadius(5)
      .cursor("pointer")
      .help(hint)
      .onTap(() => {
        if (onDocs()) {
          setDocTabLocal(id);
          send(`doctab:${id}`);
        } else {
          setTabLocal(id);
          send(`treeview:${id}`);
        }
      });
  const TABS = [
    { id: "recent", label: "Recent", hint: "Sessions you opened in the last 24h, most recent first" },
    { id: "hot", label: "Hot", hint: "Sessions opened in the last 48h, grouped by topic (the regroup button asks the tls agent)" },
    { id: "all", label: "All", hint: "All folders (tmux-groups.conf)" },
  ];
  const DOC_TABS = [
    { id: "recent", label: "Recent", hint: "Pages you opened (Chrome or this sidebar), last opened first" },
    { id: "new", label: "New", hint: "Pages your agents published, newest first" },
    { id: "popular", label: "Popular", hint: "Pages you opened 2+ times in the last 30 days, most opened first" },
    { id: "all", label: "All", hint: "Every page by project and topic (the newest few hundred)" },
  ];
  return HStack({ spacing: 2 }, [
    // Keys differ per mode: a reused row would keep the other mode's tooltip.
    ForEach({ items: () => (onDocs() ? DOC_TABS : TABS), key: (t) => (DOC_TABS.includes(t) ? "d:" : "s:") + t.id }, (t) => tab(t().id, t().label, t().hint)),
    Text(() => {
      if (!onDocs()) return "";
      const d = docsFeed();
      if (!d) return "";
      if (!d.has) return "no als index on the host";
      const n = (tabRows() ?? []).filter((r) => r.kind === "doc").length;
      return docTab() === "all" && d.dropped ? `${n} (+${d.dropped})` : `${n}`;
    })
      .font(fs(10))
      .weight("semibold")
      .secondary()
      .lineLimit(1)
      .paddingHorizontal(2)
      .help("Pages your agents published (Ephy / Pippin / HTMLBin), by project and topic, from the host's als index"),
    Spacer(),
    Image(() => (onDocs() ? "" : "sparkles.rectangle.stack")).font(fs(11)).secondary().cursor("pointer")
      .help(() => feed()?.regroup || "Regroup Hot: ask the tls agent to group the last 48h by topic")
      .onTap(() => {
        setTabLocal("hot");
        send("treeview:hot");
        send("regroup");
      }),
  ]).paddingHorizontal(8);
}

const tree = () =>
  Reorderable({ items: () => visibleRows(), key: (r) => r.id, spacing: 0, onMove: onTreeMove }, treeRow);

// Panes | tree as resizable sections (drag the divider; heights are remembered
// under the VSplit id; drag a section nearly shut and it folds to its header). Older cmux builds without VSplit get one column. The
// VIEWS section (several named session sets) is off: set SHOW_VIEWS to bring it back.
const SHOW_VIEWS = false;
sidebar(() =>
  typeof VSplit === "function"
    ? VStack({ spacing: 4, fill: true }, [
        header(),
        startButton(),
        SHOW_VIEWS
          ? VSplit({ id: "cockpit-v3", fractions: "0.07,0.16" }, [
              views(),
              slots(),
              VStack({ spacing: 2 }, [tabs(), search(), ask(), tree()]),
            ])
          : VSplit({ id: "cockpit-v4", fractions: "0.18", headers: true }, [
              slots(),
              VStack({ spacing: 2 }, [tabs(), search(), ask(), tree()]),
            ]),
      ])
    : VStack({ spacing: 4 }, [header(), startButton(), ...(SHOW_VIEWS ? [views()] : []), slots(), Divider(), tabs(), search(), ask(), tree()])
);
