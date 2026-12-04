// cmux-cockpit status bar: remote host metrics and today's Claude Code usage.
// Rendered along the window bottom via `sidebar.statusbar.set`; data comes
// from feeds.cockpit.stats, pushed by cmux-cockpit.

const st = () => ((data.feeds() ?? {}).cockpit ?? {}).stats;
const host = () => ((data.feeds() ?? {}).cockpit ?? {}).host ?? "";

function meter(label, frac, text) {
  return HStack({ spacing: 4 }, [
    Text(label).font(11).monospaced().secondary(),
    HStack({ spacing: 0 }, [
      Rectangle()
        .fill(() => {
          const f = frac() ?? 0;
          return f > 0.9 ? "red" : f > 0.75 ? "orange" : "green";
        })
        .frame(() => ({ width: Math.max(1, Math.round((frac() ?? 0) * 44)), height: 7 })),
      Rectangle()
        .fill("#8884")
        .frame(() => ({ width: Math.max(0, 44 - Math.round((frac() ?? 0) * 44)), height: 7 })),
    ]).cornerRadius(2),
    Text(text).font(11).monospaced(),
  ]).fixedSize();
}

sidebar(() =>
  VStack({ spacing: 2 }, [
    HStack({ spacing: 14 }, [
      HStack({ spacing: 4 }, [
        Text(() => host()).font(11).monospaced().bold(),
        Text(() => (st() ? (st().online ? "●" : "✕ offline") : "…"))
          .font(11)
          .color(() => (st()?.online ? "green" : "orange")),
      ]).fixedSize(),
      meter("CPU", () => st()?.cpu, () => st()?.cpuText ?? ""),
      meter("MEM", () => st()?.mem, () => st()?.memText ?? ""),
      meter("DISK", () => st()?.disk, () => st()?.diskText ?? ""),
      Spacer(),
      Text(() => st()?.clock ?? clockText()).font(11).monospaced().secondary(),
    ]),
    HStack({ spacing: 10 }, [
      Text("CC today").font(11).monospaced().bold(),
      Text(() => st()?.tokens ?? "—").font(11).monospaced().lineLimit(1),
      Text(() => st()?.cost ?? "").font(11).monospaced().bold(),
      Text(() => st()?.costNote ?? "").font(11).monospaced().secondary().lineLimit(1),
      Spacer(),
    ]),
  ]).paddingHorizontal(10).paddingVertical(4)
);

function clockText() {
  return data.clock()?.time ?? "";
}
