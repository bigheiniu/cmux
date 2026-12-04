// cmux-cockpit status bar: one quiet line along the window bottom.
//   ● dev02 │ cpu ▬▬ 17%  load 22/128 │ mem ▬▬ 15% 146/987 GB │ disk ▬▬ 52% 7.1 TB free     ✦ 1.42B tok · out 3.3M · opus-5-5 95%   $756.20 4m ago
// Data: feeds.cockpit.stats, pushed by cmux-cockpit's feeder.

const cockpit = () => (data.feeds() ?? {}).cockpit ?? {};
const st = () => cockpit().stats ?? {};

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

function metric(icon, frac, value, detail) {
  return HStack({ spacing: 5 }, [
    Image(icon).font(10).secondary(),
    meter(frac),
    Text(value).font(11).monospaced().weight("medium"),
    Text(detail).font(11).secondary(),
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
    Spacer(),
    HStack({ spacing: 6 }, [
      Image("sparkles").font(10).color("#BF5AF2"),
      Text(() => (st().tokShort ? `${st().tokShort} tok` : st().tokens ?? "–")).font(11).monospaced().weight("medium"),
      Text(() => (st().outShort ? `out ${st().outShort}` : "")).font(11).secondary(),
      Text(() => st().topModel ?? "").font(11).secondary(),
    ]).fixedSize(),
    sep(),
    HStack({ spacing: 4 }, [
      Text(() => st().cost ?? "").font(11).monospaced().weight("semibold"),
      Text(() => st().costNote ?? "").font(10).secondary(),
    ]).fixedSize(),
  ])
    .paddingHorizontal(12)
    .frame({ maxWidth: 100000, maxHeight: 100000 })
);
