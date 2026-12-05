// cmux-cockpit left sidebar: the remote `tls` tmux tree, the cockpit's slots,
// and a compact workspace list. Data arrives from `cmux-cockpit` through
// `sidebar.feed.set` as feeds.cockpit; taps go back with `sidebar.feed.emit`
// (key "cockpit", value "<verb>:<arg>").
//
// Install: cmux-cockpit up copies this file to ~/.config/cmux/sidebars/.

const feed = () => (data.feeds() ?? {}).cockpit;
// Text size: a scale the feeder saves (fontScale), shown at once on change.
const [scaleLocal, setScaleLocal] = signal(null);
const scale = () => {
  const real = feed()?.fontScale ?? 1;
  if (scaleLocal() !== null && scaleLocal() === real) setScaleLocal(null);
  return scaleLocal() ?? real;
};
const fs = (n) => () => Math.round(n * scale());
const SIZES = [["Small", 1], ["Medium", 1.15], ["Large", 1.3], ["Extra large", 1.5]];
const THEMES = [
  ["Default", ""], ["Catppuccin", "catppuccin"], ["GitHub", "github"], ["Rosé Pine", "rosepine"],
  ["Gruvbox", "gruvbox"], ["Nord", "nord"], ["Solarized", "solarized"], ["Everforest", "everforest"],
];
function setScale(v) {
  setScaleLocal(v);
  send(`fontscale:${v}`);
}
function appearanceMenu() {
  const mark = (on) => (on ? "✓ " : "   ");
  return [
    Menu("Text size", SIZES.map(([label, v]) =>
      Button(() => `${mark(Math.abs(scale() - v) < 0.01)}${label}`, () => setScale(v)))),
    Menu("Appearance", [["System", "system"], ["Light", "light"], ["Dark", "dark"]].map(([label, v]) =>
      Button(() => `${mark((feed()?.appearance ?? "system") === v)}${label}`, () => send(`appearance:${v}`)))),
    Menu("Theme (light / dark pair)", THEMES.map(([label, v]) =>
      Button(() => `${mark((feed()?.theme ?? "") === v)}${label}`, () => send(`theme:${v || "default"}`)))),
  ];
}
function nextScale() {
  const i = SIZES.findIndex(([, v]) => Math.abs(scale() - v) < 0.01);
  setScale(SIZES[(i + 1) % SIZES.length][1]);
}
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
  const next = new Set(open ? (feed()?.rows ?? []).filter((r) => r.kind === "folder").map((r) => r.path) : []);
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
const folderOf = (r) => (r.anc ?? [])[(r.anc ?? []).length - 1];
// Tree tabs: Recent (by time), Hot (last 48h by topic, grouped by the tls
// agent), All (the tmux-groups.conf folders). Switching is local and instant.
const [tabLocal, setTabLocal] = signal(null);
const treeTab = () => tabLocal() ?? feed()?.treeView ?? "all";
const TAB_ROWS = { all: "rows", recent: "rowsRecent", hot: "rowsHot" };
const tabRows = pick(() => feed()?.[TAB_ROWS[treeTab()]] ?? feed()?.rows);
const allRows = computed(() => {
  let rows = tabRows() ?? [];
  if (treeTab() !== "all") return rows; // refiling by drag only makes sense in the folder tree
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
const matches = computed(() => {
  const q = query().trim();
  if (!q) return null;
  const seen = new Set();
  return allRows().filter((r) => {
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

function search() {
  return HStack({ spacing: 4 }, [
    Image("magnifyingglass").font(fs(10)).secondary(),
    TextField(() => query(), {
      placeholder: "Find session (Return opens the first)",
      autofocus: false,
      onEdit: (v) => setQuery(typeof v === "string" ? v : v?.text ?? ""),
      onSubmit: (v) => {
        const first = (matches() ?? [])[0];
        if (first) send(`put:${first.name}`);
        setQuery("");
      },
      onCancel: () => setQuery(""),
    }).font(fs(12)),
  ]).paddingHorizontal(8).paddingVertical(2);
}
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

function header() {
  return HStack({ spacing: 6 }, [
    Text(() => feed()?.host ?? "cockpit").font(fs(14)).lineLimit(1),
    Text(() => {
      const f = feed();
      if (!f) return "";
      if (!f.online) return "✕ offline";
      const lat = f.latency == null ? "" : ` · ${f.latency}ms`;
      const rc = f.reconnects ? ` · ↻${f.reconnects}` : "";
      return `● ${f.n}${lat}${rc}`;
    })
      .font(fs(11))
      .color(() => (feed()?.online ? "green" : "orange")),
    Spacer(),
    Image("textformat.size").font(fs(11)).secondary().cursor("pointer")
      .help("Click: next text size · Right-click: text size, light/dark, theme")
      .onTap(nextScale)
      .contextMenu(appearanceMenu()),
    Image("arrow.clockwise").font(fs(11)).secondary().cursor("pointer")
      .help("Refresh: reload the session tree now and re-sync the panes")
      .onTap(() => send("refresh")),
    Text(() => (feed() ? feed().sketch : ""))
      .font(fs(11))
      .monospaced()
      .secondary()
      .fixedSize()
      .layoutPriority(2)
      .padding(3)
      .hoverBackground("#8883")
      .cornerRadius(4)
      .cursor("pointer")
      .help("Panes are free: split and resize them in cmux. Click to arrange into a preset.")
      .onTap(() => send("layout:next"))
      .contextMenu([
        Button("single  1", () => send("layout:single")),
        Button("cols    1|2", () => send("layout:cols")),
        Button("stack   1|2/3", () => send("layout:stack")),
        Button("grid    2x2", () => send("layout:grid")),
        Button("rows    1/2", () => send("layout:rows")),
      ]),
  ]).paddingHorizontal(8);
}

// The panes of the current view, in layout order (left/top first). Click
// focuses one; right-click to empty, split or close it.
function slots() {
  return ForEach({ items: () => feedSlots() ?? [], key: (s) => s.leaf ?? String(s.i) }, (s) =>
    HStack({ spacing: 6 }, [
      Text(() => `${s().i + 1}`)
        .font(fs(11))
        .monospaced()
        .bold()
        .color(() => (activeSlot() === s().leaf ? "accent" : "secondary")),
      Text(() => s().name || "—").font(fs(11)).lineLimit(1),
      Spacer(),
    ])
      .paddingHorizontal(8)
      .paddingVertical(2)
      .background(() => (activeSlot() === s().leaf ? "#5A8DEE33" : null))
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
  );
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
  return HStack({ spacing: 4 }, [
    Text(() => {
      const row = r();
      const indent = "  ".repeat(row.level);
      if (row.kind === "more") return `${indent}  ${openSet().has(row.path) ? "▾" : "▸"} ${row.name}`;
      if (row.kind === "folder") {
        if (row.pinned) return `${indent}${row.path === RECENT ? "\u25f7" : "\u2605"} ${row.name}`;
        return `${indent}${openSet().has(row.path) ? "▾" : "▸"} ${row.name}/`;
      }
      return `${indent}  ${row.name}`;
    })
      .font(fs(12))
      .monospaced()
      .lineLimit(1)
      .weight(() => (r().kind === "folder" ? "semibold" : "regular"))
      .italic(() => r().kind === "more")
      .color(() => {
        const row = r();
        if (row.kind === "more") return "secondary";
        if (row.kind === "folder") return row.pinned ? (row.path === RECENT ? "#30B0C7" : "orange") : row.ungrouped ? "orange" : "blue";
        if (row.slot) return "primary";
        return row.idle ? "secondary" : "primary";
      }),
    Spacer(),
    Text(() => {
      const row = r();
      if (row.kind === "more") return "";
      if (row.kind === "folder") return row.waiting ? `\u25C6${row.waiting}` : row.working ? `\u25D0${row.working}` : "";
      return AGENT_GLYPH[row.agent] ?? "";
    })
      .font(fs(11))
      .fixedSize()
      .layoutPriority(2)
      .color(() => {
        const row = r();
        if (row.kind === "folder") return row.waiting ? "orange" : "#5A8DEE";
        return AGENT_COLOR[row.agent] ?? "secondary";
      }),
    Text(() => ((r().anc ?? [])[0] === PINNED || r().path === PINNED ? "\u2715" : ""))
      .font(fs(10))
      .secondary()
      .fixedSize()
      .padding(2)
      .hoverBackground("#8884")
      .cornerRadius(3)
      .help(() => (r().path === PINNED ? "Ignore all until something new needs you" : "Ignore until it needs you again"))
      .onTap(() => send(`dismiss:${r().path === PINNED ? "*" : r().name}`)),
    Text(() => {
      const row = r();
      if (row.kind === "folder") return `${row.count}`;
      if (row.kind === "more") return "";
      return `${row.slot ? "[" + row.slot + "]" : ""}${row.attached ? "●" : " "}${row.age}`;
    })
      .font(fs(11))
      .monospaced()
      .fixedSize()
      .layoutPriority(2)
      .color(() => (r().slot ? "green" : "secondary")),
  ])
    .paddingHorizontal(8)
    .paddingVertical(1)
    .background(() => (r().slot ? "#34C75922" : null))
    .cornerRadius(4)
    .hoverBackground("#8882")
    .cursor("pointer")
    .fixed(() => r().kind !== "session")
    .help(() => (previews() ?? {})[r().name] || "")
    .onTap(() => {
      const row = r();
      if (row.kind === "more") toggleFolder(row.path);
      else if (row.kind === "folder") {
        if (!row.pinned) toggleFolder(row.path);
      } else send(`put:${row.name}`);
    })
    .contextMenu(
      // Row keys encode the kind, so the menu shape can be fixed per row.
      r().kind === "folder"
        ? [Button("Expand all", () => setAllFolders(true)), Button("Collapse all", () => setAllFolders(false))]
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
    Text(() => v().shown).font(fs(12)).weight(() => (isCurrent() ? "semibold" : "regular")).lineLimit(1).fixedSize(),
    Text(() => v().sessions).font(fs(11)).secondary().lineLimit(1),
    Spacer(),
    Text(() => v().sketch).font(fs(10)).monospaced().secondary().fixedSize(),
  ])
    .paddingHorizontal(8)
    .paddingVertical(2)
    .cornerRadius(4)
    .background(() => (isCurrent() ? "#5A8DEE22" : null))
    .hoverBackground("#8882")
    .cursor("pointer")
    .help("Click to switch, double-click to rename")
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
    HStack({ spacing: 4 }, [
      Text("VIEWS").font(fs(10)).weight("semibold").secondary(),
      Spacer(),
      Image("plus").font(fs(11)).secondary().cursor("pointer").help("New empty view").onTap(() => send("newview")),
    ]).paddingHorizontal(8),
    ForEach({ items: () => viewItems(), key: (v) => v.key }, (v) => (v().editing ? viewEditor(v) : viewRow(v))),
  ]);
}

function tabs() {
  const tab = (id, label, hint) =>
    Text(label)
      .font(fs(11))
      .weight(() => (treeTab() === id ? "semibold" : "regular"))
      .color(() => (treeTab() === id ? "accent" : "secondary"))
      .paddingHorizontal(8)
      .paddingVertical(2)
      .background(() => (treeTab() === id ? "#5A8DEE26" : null))
      .cornerRadius(5)
      .cursor("pointer")
      .help(hint)
      .onTap(() => {
        setTabLocal(id);
        send(`treeview:${id}`);
      });
  return HStack({ spacing: 2 }, [
    tab("recent", "Recent", "Sessions you opened in the last 24h, most recent first"),
    tab("hot", "Hot", "Sessions opened in the last 48h, grouped by topic (the regroup button asks the tls agent)"),
    tab("all", "All", "All folders (tmux-groups.conf)"),
    Spacer(),
    Image("sparkles.rectangle.stack").font(fs(11)).secondary().cursor("pointer")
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

// Views | slots | tree as resizable sections (drag the dividers; heights are
// remembered). Older cmux builds without VSplit get the plain stacked column.
sidebar(() =>
  typeof VSplit === "function"
    ? VStack({ spacing: 4, fill: true }, [
        header(),
        startButton(),
        VSplit({ id: "cockpit", fractions: "0.14,0.14" }, [views(), slots(), VStack({ spacing: 2 }, [tabs(), search(), tree()])]),
      ])
    : VStack({ spacing: 4 }, [header(), startButton(), views(), Divider(), slots(), Divider(), tabs(), search(), tree()])
);
