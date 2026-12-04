// cmux-cockpit left sidebar: the remote `tls` tmux tree, the cockpit's slots,
// and a compact workspace list. Data arrives from `cmux-cockpit` through
// `sidebar.feed.set` as feeds.cockpit; taps go back with `sidebar.feed.emit`
// (key "cockpit", value "<verb>:<arg>").
//
// Install: cmux-cockpit up copies this file to ~/.config/cmux/sidebars/.

const feed = () => (data.feeds() ?? {}).cockpit;
const send = (value) => cmux("sidebar.feed.emit", { key: "cockpit", value: value });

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
      return f.online ? `● ${f.n}` : "✕ offline";
    })
      .font("caption")
      .color(() => (feed()?.online ? "green" : "orange")),
    Spacer(),
    Text(() => (feed() ? `${feed().layout} ${feed().sketch}` : ""))
      .font("caption")
      .monospaced()
      .secondary()
      .fixedSize()
      .layoutPriority(2)
      .padding(3)
      .hoverBackground("#8883")
      .cornerRadius(4)
      .cursor("pointer")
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

function slots() {
  return ForEach({ items: () => feed()?.slots ?? [], key: (s) => String(s.i) }, (s) =>
    HStack({ spacing: 6 }, [
      Text(() => `${s().i + 1}`)
        .font("caption")
        .monospaced()
        .bold()
        .color(() => (s().active ? "accent" : "secondary")),
      Text(() => s().name || "—").font("caption").lineLimit(1),
      Spacer(),
    ])
      .paddingHorizontal(8)
      .paddingVertical(2)
      .background(() => (s().active ? "#5A8DEE33" : null))
      .cornerRadius(5)
      .hoverBackground("#8882")
      .onTap(() => send(`slot:${s().i}`))
      .contextMenu([Button("Empty this slot", () => send(`clear:${s().i}`))])
  );
}

function treeRow(r) {
  return HStack({ spacing: 4 }, [
    Text(() => {
      const row = r();
      const indent = "  ".repeat(row.level);
      if (row.kind === "folder") return `${indent}${row.open ? "▾" : "▸"} ${row.name}/`;
      return `${indent}  ${row.name}`;
    })
      .font(12)
      .monospaced()
      .lineLimit(1)
      .weight(() => (r().kind === "folder" ? "semibold" : "regular"))
      .color(() => {
        const row = r();
        if (row.kind === "folder") return row.ungrouped ? "orange" : "blue";
        if (row.slot) return "primary";
        return row.idle ? "secondary" : "primary";
      }),
    Spacer(),
    Text(() => {
      const row = r();
      if (row.kind === "folder") return `${row.count}`;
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
    .onTap(() => {
      const row = r();
      send(row.kind === "folder" ? `toggle:${row.path}` : `put:${row.name}`);
    })
    .contextMenu(
      // Row keys encode the kind, so the menu shape can be fixed per row.
      r().kind === "folder"
        ? [Button("Expand all", () => send("expand:all")), Button("Collapse all", () => send("collapse:all"))]
        : [1, 2, 3, 4].map((i) => Button(`Open in slot ${i}`, () => send(`putin:${i - 1}:${r().name}`)))
    );
}

function workspaces() {
  return ForEach({ items: () => data.workspaces() ?? [], key: (w) => w.id }, (w) =>
    HStack({ spacing: 6 }, [
      Circle({ size: 6 }).fill(() => (w().selected ? "accent" : "#8886")),
      Text(() => w().title).font("caption").lineLimit(1),
      Spacer(),
    ])
      .paddingHorizontal(8)
      .paddingVertical(2)
      .hoverBackground("#8882")
      .cornerRadius(4)
      .onTap(() => cmux("workspace.select", { workspace_id: w().id }))
  );
}

sidebar(() =>
  VStack({ spacing: 4 }, [
    header(),
    startButton(),
    slots(),
    Divider(),
    LazyVStack({ spacing: 0 }, [ForEach({ items: () => feed()?.rows ?? [], key: (r) => r.id }, treeRow)]),
    Divider(),
    Text("Workspaces").font("caption").secondary().paddingHorizontal(8),
    workspaces(),
  ])
);
