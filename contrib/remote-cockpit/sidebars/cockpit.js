// cmux-cockpit left sidebar: the remote `tls` tmux tree, the cockpit's slots,
// and a compact workspace list. Data arrives from `cmux-cockpit` through
// `sidebar.feed.set` as feeds.cockpit; taps go back with `sidebar.feed.emit`
// (key "cockpit", value "<verb>:<arg>").
//
// Install: cmux-cockpit up copies this file to ~/.config/cmux/sidebars/.

const feed = () => (data.feeds() ?? {}).cockpit;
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
const RECENT = "\u25f7"; // "最新": sessions opened today; always open, not a drop target
const AGENT_GLYPH = { working: "\u25D0", waiting: "\u25C6", done: "\u2713" };
const AGENT_COLOR = { working: "#5A8DEE", waiting: "orange", done: "green" };
const folderOf = (r) => (r.anc ?? [])[(r.anc ?? []).length - 1];
const allRows = computed(() => {
  let rows = feed()?.rows ?? [];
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
    Image("magnifyingglass").font(10).secondary(),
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
    }).font(12),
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
    Text(() => (feed() ? "" : "Start cockpit (cockpit up)")).font("caption").lineLimit(1),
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
    Text(() => feed()?.host ?? "cockpit").font("headline").lineLimit(1),
    Text(() => {
      const f = feed();
      if (!f) return "";
      if (!f.online) return "✕ offline";
      const lat = f.latency == null ? "" : ` · ${f.latency}ms`;
      const rc = f.reconnects ? ` · ↻${f.reconnects}` : "";
      return `● ${f.n}${lat}${rc}`;
    })
      .font("caption")
      .color(() => (feed()?.online ? "green" : "orange")),
    Spacer(),
    Image("arrow.clockwise").font(11).secondary().cursor("pointer")
      .help("Refresh: reload the session tree now and re-sync the panes")
      .onTap(() => send("refresh")),
    Image("rectangle.3.group").font(11).secondary().cursor("pointer")
      .help(() => feed()?.regroup || "Regroup: file new sessions into folders now (tmux-groups-headless.sh on the host)")
      .onTap(() => send("regroup")),
    Text(() => (feed() ? feed().sketch : ""))
      .font("caption")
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
  return ForEach({ items: () => feed()?.slots ?? [], key: (s) => s.leaf ?? String(s.i) }, (s) =>
    HStack({ spacing: 6 }, [
      Text(() => `${s().i + 1}`)
        .font("caption")
        .monospaced()
        .bold()
        .color(() => (activeSlot() === s().leaf ? "accent" : "secondary")),
      Text(() => s().name || "—").font("caption").lineLimit(1),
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

// Session rows can be dragged onto a pane (center replaces, edges split) on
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
      .font(12)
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
      .font(11)
      .fixedSize()
      .layoutPriority(2)
      .color(() => {
        const row = r();
        if (row.kind === "folder") return row.waiting ? "orange" : "#5A8DEE";
        return AGENT_COLOR[row.agent] ?? "secondary";
      }),
    Text(() => ((r().anc ?? [])[0] === PINNED || r().path === PINNED ? "\u2715" : ""))
      .font(10)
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
      .font(11)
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
    .help(() => r().preview || "")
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
function views() {
  return VStack({ spacing: 1 }, [
    HStack({ spacing: 4 }, [
      Text("VIEWS").font(10).weight("semibold").secondary(),
      Spacer(),
      Image("plus").font(11).secondary().cursor("pointer").help("New empty view").onTap(() => send("newview")),
    ]).paddingHorizontal(8),
    ForEach({ items: () => feed()?.views ?? [], key: (v) => v.name }, (v) =>
      HStack({ spacing: 6 }, [
        Circle({ size: 6 }).fill(() => (currentView() === v().name ? "accent" : "#8886")),
        Text(() => v().name).font(12).weight(() => (currentView() === v().name ? "semibold" : "regular")).lineLimit(1).fixedSize(),
        Text(() => v().sessions).font(11).secondary().lineLimit(1),
        Spacer(),
        Text(() => v().sketch).font(10).monospaced().secondary().fixedSize(),
      ])
        .paddingHorizontal(8)
        .paddingVertical(2)
        .cornerRadius(4)
        .background(() => (currentView() === v().name ? "#5A8DEE22" : null))
        .hoverBackground("#8882")
        .cursor("pointer")
        .onTap(() => {
          setViewOverride(v().name);
          send("view:" + v().name);
        })
        .contextMenu([Button("Delete view", () => send("delview:" + v().name)).destructive()])
    ),
  ]);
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
        VSplit({ id: "cockpit", fractions: "0.14,0.14" }, [views(), slots(), VStack({ spacing: 2 }, [search(), tree()])]),
      ])
    : VStack({ spacing: 4 }, [header(), startButton(), views(), Divider(), slots(), Divider(), search(), tree()])
);
