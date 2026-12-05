// cmux-cockpit status bar: one quiet line along the window bottom.
//   ● dev02 │ cpu ▬▬ 17% load 22/128 │ mem ▬▬ 15% 146/987 GB │ disk ▬▬ 52% 7.1 TB free │ Today 1.53B tok $836 │ Month 9.8B tok $5,120      ✦ opus-5-5 95% 4m ago
// Data: feeds.cockpit.stats, pushed by cmux-cockpit's feeder.

const cockpit = () => (data.feeds() ?? {}).cockpit ?? {};
// Re-render only when the stats change, not on every tree push.
const statsText = computed(() => JSON.stringify(cockpit().stats ?? {}));
const statsObj = computed(() => JSON.parse(statsText()));
const st = () => statsObj();

const TRACK = "#80808030";
const level = (f) => (f > 0.9 ? "#FF453A" : f > 0.75 ? "#FF9F0A" : "#30D158");
const W = 36;

function meter(frac) {
  const px = () => Math.round(Math.max(0, Math.min(1, frac() ?? 0)) * W);
  return HStack({ spacing: 0 }, [
    Rectangle().fill(() => level(frac() ?? 0)).frame(() => ({ width: Math.max(2, px()), height: 4 })),
    Rectangle().fill(TRACK).frame(() => ({ width: Math.max(0, W - Math.max(2, px())), height: 4 })),
  ])
    .cornerRadius(2)
    .fixedSize();
}

// Like meter(), but for time left: full and green when fresh, red when nearly out.
function timeMeter(frac) {
  const f = () => Math.max(0, Math.min(1, frac() ?? 0));
  const px = () => Math.round(f() * W);
  const color = () => (f() < 0.1 ? "#FF453A" : f() < 0.25 ? "#FF9F0A" : "#30D158");
  return HStack({ spacing: 0 }, [
    Rectangle().fill(color).frame(() => ({ width: Math.max(2, px()), height: 4 })),
    Rectangle().fill(TRACK).frame(() => ({ width: Math.max(0, W - Math.max(2, px())), height: 4 })),
  ])
    .cornerRadius(2)
    .fixedSize();
}

function metric(icon, frac, value, detail) {
  return HStack({ spacing: 5 }, [
    Image(icon).font(10).secondary(),
    meter(frac),
    Text(value).font(11).monospaced().weight("medium"),
    Text(detail).font(11).secondary(),
  ]).fixedSize();
}

// "Today 1.53B tok $836"; the $ comes from ccusage (refreshed every 30 min).
function usage(label, tok, cost) {
  return HStack({ spacing: 5 }, [
    Text(label).font(11).secondary(),
    Text(() => (tok() ? `${tok()} tok` : "–")).font(11).monospaced().weight("medium"),
    Text(() => cost() ?? "").font(11).monospaced().weight("semibold").color("#30D158"),
  ]).fixedSize();
}

const sep = () => Rectangle().fill(TRACK).frame({ width: 1, height: 12 });

sidebar(() =>
  HStack({ spacing: 12 }, [
    HStack({ spacing: 5 }, [
      Circle({ size: 7 }).fill(() => (st().online ? "#30D158" : "#FF9F0A")),
      Text(() => cockpit().host ?? "cockpit").font(11).weight("semibold"),
      Text(() => (st().online ? "" : "offline")).font(11).color("#FF9F0A"),
    ]).fixedSize(),
    sep(),
    metric("cpu", () => st().cpu, () => st().cpuText ?? "–", () => st().loadText ?? ""),
    metric("memorychip", () => st().mem, () => st().memText ?? "–", () => st().memDetail ?? ""),
    metric("internaldrive", () => st().disk, () => st().diskText ?? "–", () => st().diskDetail ?? ""),
    sep(),
    usage("Today", () => st().tokShort, () => st().cost),
    sep(),
    usage("Month", () => st().monthTok, () => st().monthCost),
    sep(),
    // The 5-hour usage block: spend so far, burn rate, time until it resets.
    HStack({ spacing: 5 }, [
      Image("timer").font(10).secondary(),
      meter(() => st().blockFrac),
      Text(() => st().blockCost ?? "–").font(11).monospaced().weight("semibold"),
      Text(() => st().blockRate ?? "").font(11).secondary(),
    ]).fixedSize(),
    sep(),
    // Foundry p6 GPU nodes: mine, free, total.
    HStack({ spacing: 5 }, [
      Image("square.stack.3d.up").font(10).secondary(),
      meter(() => st().gpuFrac),
      Text(() => st().gpuText ?? "–").font(11).monospaced(),
    ])
      .fixedSize()
      .help(() => st().gpuDetail ?? "Foundry GPU nodes"),
    sep(),
    // Time left on dev02's Midway session (mwinit), like Claude Code's status line.
    HStack({ spacing: 5 }, [
      Image("key.fill").font(10).secondary(),
      Text("Midway").font(11).secondary(),
      timeMeter(() => st().midwayFrac),
      Text(() => st().midway ?? "–")
        .font(11)
        .monospaced()
        .weight("medium")
        .color(() => (st().midwayLow ? "orange" : "primary")),
    ])
      .fixedSize()
      .help(() => st().midwayDetail ?? "Midway session on the remote host"),
    Spacer(),
    HStack({ spacing: 6 }, [
      Image("sparkles").font(10).color("#BF5AF2"),
      Text(() => st().topModel ?? "").font(11).secondary(),
      Text(() => st().costNote ?? "").font(10).secondary(),
    ]).fixedSize(),
  ])
    .paddingHorizontal(12)
    .frame({ maxWidth: 100000, maxHeight: 100000 })
);
