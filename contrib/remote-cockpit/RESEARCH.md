# cockpit 调研：已有轮子、可借鉴 UX、tmux -CC 原生 pane

日期：2026-12-03。只读调研，没有改代码。下文的 GitHub star 数和 `pushed_at` 都是当天用 `gh api` 实时拉取的；标 ✅ 的链接已实际抓取（HTTP 200 或读过内容），标 📌 的只是线索，没有核实。

---

## 0. 结论（TL;DR）

1. **最重要的发现：你的 fork 里本来就有 "native panes backed by remote tmux"。** 上游 cmux 已经实现了 `cmux ssh-tmux`（Beta），走 `tmux -CC` control mode：remote session 对应 workspace，window 对应 tab，pane 对应原生 split。它支持 ET transport，多个 host 可以共享一条连接；断线时冻结画面，按指数退避自动重连；还通过 `@cmux_agent` pane option 订阅来显示 Claude/Codex 的 working/blocked/idle 状态，remote 的 OSC 777/9 通知也能收到。本仓库的 `Sources/` 下有 97 个 `RemoteTmux*.swift` 文件。
   - 建议：**不要自己再写一套 -CC**。slot 继续用 ssh+attach（简单、稳），先拿 `cmux ssh-tmux dev02 attach <session>` 做一次 A/B 体验。**它的 agent-status 管线可以直接复用到 cockpit 的 tree 上**（见 UX #1）。
2. **没有现成工具能整体替代 cockpit。** 你的组合是：macOS 原生、Ghostty 渲染、remote-only、80 个 session 的 folder tree、1-4 个固定 slot、低资源占用。现有工具分成三类：
   - tmux 内 TUI picker（sesh、sessionx、agent-deck 等），跑在 remote 上；
   - 本地 GUI orchestrator（Conductor、Crystal/Nimbalyst、vibe-kanban 等），都基于本地 worktree，不管理 remote tmux；
   - 终端 app（iTerm2、WezTerm、Wave 等），有原生 remote mux，但没有 folder tree，也没有 agent 状态。
3. **值得 adopt 或集成的：**
   - **ccusage**：已经在用，补上 `blocks` 和 5h 窗口数据即可。
   - **samleeney/tmux-agent-status** 的 hook 协议，或 cmux 自带的 `@cmux_agent` 协议：作为 agent 状态数据源。
   - **agent-deck** 的 remote 分组和状态 UX：只借鉴设计。
   - **Claude-Code-Usage-Monitor**：用它的 `--write-state` JSON 给状态栏提供配额预测。
   - 其余只借鉴 idea，或者忽略。

---

## 1. 现有工具对照表

结论一列含义：A = adopt/集成，B = 借鉴 idea，I = 忽略。

### 1.1 tmux session 管理 / picker（跑在 dev02 上）

| 工具 | 干什么 | 和 cockpit 的重叠 | 结论 | ⭐ / 最近 push | 链接 |
|---|---|---|---|---|---|
| sesh | zoxide 驱动的 session 创建和切换，内置 picker（也能接 fzf/gum/television），`sesh.toml` 支持按项目配置和 glob 通配配置 | 和"点击打开 session"、glob 分组有重叠 | B：用 glob 给 session 分组，并给每个 session 配 preview 命令 | 2948 / 2026-12-03 | ✅ https://github.com/joshmedeski/sesh |
| tmux-sessionx | fzf session 管理，带 preview，有 tree mode（session 和 window 分层显示），可以 rename/kill | quick switcher 和 tree | B：fuzzy 跳转加右侧 preview | 1413 / 2026-10-21 | ✅ https://github.com/omerxx/tmux-sessionx |
| tmux-fzf | 用 fzf 管 session/window/pane | 弱 | I | 1528 / 2026-11-21 | ✅ https://github.com/sainnhe/tmux-fzf |
| tmuxinator / tmuxp / smug | 用 YAML 声明 session 布局并一键起环境 | 不重叠：它们负责创建，cockpit 负责浏览和连接 | I；以后需要"新建 session 模板"时再看 | 13743 / 4605 / 911 | ✅ https://github.com/tmuxinator/tmuxinator · https://github.com/tmux-python/tmuxp · https://github.com/ivaaaan/smug |
| tmux-resurrect / continuum | 把 tmux 状态存盘，重启后恢复 | 互补：dev02 重启后 80 个 session 能回来 | A（装在 dev02 上），但两者从 2024-08 起没有更新 | 13161 / 4115 | ✅ https://github.com/tmux-plugins/tmux-resurrect |
| zellij | 自带 session manager 和 session resurrection 的 workspace | 只在想换掉 tmux 时才重叠 | I（会推翻 80 个现有 tmux session） | 36480 / 2026-12-03 | ✅ https://zellij.dev/documentation/session-resurrection.html |

### 1.2 Coding agent fleet 管理

| 工具 | 干什么 | 和 cockpit 的重叠 | 结论 | ⭐ / 最近 push | 链接 |
|---|---|---|---|---|---|
| **agent-deck** | Go/Bubble Tea TUI，基于 tmux。显示每个 agent 是 working、waiting 还是 done。支持嵌套 group（在 config.toml 里声明）、`/` 搜索、**remote SSH 实例**（`agent-deck remote add dev user@dev-box`，remote 分组可折叠，poll 失败时显示 auth failed/timeout/host down）、成本面板（`agent-deck usage`），还有 web UI | **重叠最高**：分组、remote、状态、成本都有 | B 为主：照抄它的 group 语义、remote 健康标记和状态字形。不建议直接 adopt，因为它要接管 session 的创建（`agent-deck launch`），你现有的 80 个手工 session 不在它的模型里 | 1350 / 2026-12-03 | ✅ https://github.com/asheshgoplani/agent-deck · ✅ [remote 文档](https://github.com/asheshgoplani/agent-deck/blob/main/docs/guide/remote-and-web.md) |
| **tmux-agent-status** (samleeney) | 每个 tmux session 有一个常驻 sidebar；分层 fzf switcher；**通过 hook 跟踪 Claude/Codex**（UserPromptSubmit/PreToolUse/Stop/Notification）；有 wait/park 模式和**未读完成 inbox**；支持 remote tmux | 状态数据源和 inbox 概念 | **A（数据源）+ B（inbox）** | 294 / 2026-09-28 | ✅ https://github.com/samleeney/tmux-agent-status · 截图 ✅ [demo/full.png](https://github.com/samleeney/tmux-agent-status/blob/main/demo/full.png) |
| claude-squad | tmux 加 git worktree 管多个 agent，TUI 有 preview 和 diff 两个 tab | 弱：偏 worktree 流程 | B：在 tree 中选中项时显示 preview 或 diff | 8920 / 2026-11-13 | ✅ https://github.com/smtg-ai/claude-squad |
| ccmanager | 不依赖 tmux 的多 agent session 管理，显示 busy/waiting/idle，状态变化时触发 hook | 只有状态检测重叠 | B：可配置的状态检测策略 | 1282 / 2026-12-03 | ✅ https://github.com/kbwo/ccmanager |
| dot-agent-deck | agent 仪表盘（TUI 和桌面 app），daemon 可以跑在 ssh remote 上 | 中等 | B | 142 / 2026-12-04 | ✅ https://github.com/vfarcic/dot-agent-deck |
| claude_code_agent_farm | 同时跑 20 个以上 agent，用 tmux 监控 | 弱 | I | 924 / 2026-09-21 | ✅ https://github.com/Dicklesworthstone/claude_code_agent_farm |
| claude-tmux (nielsgroen) | tmux popup 里管理 Claude session、worktree 和 PR | 弱 | I | 212 / 2026-04-17 | ✅ https://github.com/nielsgroen/claude-tmux |
| uzi | 并行 agent 加 worktree | 弱，已停更（2025-06） | I | 582 | ✅ https://github.com/devflowinc/uzi |
| vibe-kanban | 用看板管理 agent 任务（本地 web） | 不同范式 | B：看板视图可以做成可选的 sidebar 模式；cmux 已有 "Agents Board" 模板 | 28910 / 2026-12-01 | ✅ https://github.com/BloopAI/vibe-kanban |
| Crystal（已更名 Nimbalyst） | 桌面 app，本地 worktree 并行跑 Claude/Codex | 不覆盖 remote tmux | I | 3129 / 2026-02 | ✅ https://github.com/stravu/crystal |
| Conductor | macOS app，在隔离的 workspace 里并行跑 Claude/Codex/Cursor agent，能"一眼看到"状态 | 本地、闭源，不覆盖 remote tmux | I | — | ✅ https://www.conductor.build/ |
| coder/agentapi | 给 agent 套一层 HTTP API | — | I（已 archived） | 1491 | ✅ https://github.com/coder/agentapi |

### 1.3 终端 app

| 工具 | 和 cockpit 相关的能力 | 结论 | ⭐ | 链接 |
|---|---|---|---|---|
| **cmux 上游（你的 base）** | 垂直 tab sidebar（显示分支/PR/cwd/端口/最新通知）；**notification rings**；通知面板加"跳到最新未读"；workspace groups（可折叠、可 pin、可拖拽）；**custom sidebars**（解释执行的 SwiftUI，自带 Agents Board 和 btop Agents 模板）；`cmux ssh`（mosh/ET）；**`cmux ssh-tmux`（tmux -CC 镜像）** | **A：尽量用上游原语，不要自造** | 29082 / 2026-12-04 | ✅ https://github.com/manaflow-ai/cmux · ✅ https://cmux.com/docs/remote-tmux |
| iTerm2 | `tmux -CC` 集成最成熟，有 tmux Dashboard | 见 §3 | 18357 | ✅ https://iterm2.com/documentation-tmux-integration.html |
| WezTerm | SSH/unix domain multiplexing，remote 上需要装 wezterm mux server；文档只承诺 TLS domain 能自动重连 | I：要求 remote 换 mux，而你已经有 80 个 tmux session | 29798 | ✅ https://wezterm.org/multiplexing.html |
| Ghostty | tmux control mode 还在做（issue #1935，open，500+ 👍）。parser 已完成，但"没有子进程的 surface"仍是主要难点 | 关注即可；cmux 已经抢先做了 | 64816 | ✅ https://github.com/ghostty-org/ghostty/issues/1935 |
| Wave Terminal | 有 block 布局，remote connection 需要在 remote 装 wsh | I | 22785 | ✅ https://docs.waveterm.dev/connections |
| Tabby / Warp | Tabby 有 SSH profile；Warp 是 agentic terminal | I：都没有 remote tmux 树和 agent 状态 | 75699 / 66215 | ✅ https://github.com/Eugeny/tabby · ✅ https://github.com/warpdotdev/warp |
| Zed terminal | 没有 session sidebar 能力 | I | — | 没有专门查 |

### 1.4 Claude 用量监控

| 工具 | 能力 | 结论 | ⭐ / 最近 push | 链接 |
|---|---|---|---|---|
| **ccusage** | 按 daily/weekly/session 出报表，**`blocks` 给出 5 小时计费窗口**，有 `statusline`，支持 `--json` | **A（已在用）**：可以再加 `ccusage blocks --active --json`，在状态栏显示当前 5h 窗口的进度和剩余时间 | 19727 / 2026-12-04 | ✅ https://github.com/ccusage/ccusage |
| Claude-Code-Usage-Monitor | Rich 实时监控，有 burn-rate 和配额预测，能读官方 statusline 的 `rate_limits`；**README 明确建议 GUI/状态栏去读它的 `--write-state` 或 `--once --output json`** | A（可选）：代替自己算"何时打满配额" | 8827 / 2026-07-05 | ✅ https://github.com/Maciek-roboblog/Claude-Code-Usage-Monitor |
| ccstatusline | Claude Code 自己的 statusline 组件（model、context、git、cost），支持 powerline | B：它是 agent 内的状态行，不是 cockpit 状态栏；可以借鉴组件化和顺序配置的做法 | 13730 / 2026-11-30 | ✅ https://github.com/sirmalloc/ccstatusline · 截图 ✅ [demo.gif](https://raw.githubusercontent.com/sirmalloc/ccstatusline/main/screenshots/demo.gif) |

---

## 2. 值得抄的 UX 模式（附可以直接看的界面）

- **按状态排序和标色**：agent-deck 用不同字形区分 working/waiting/done/error。它的 remote 行规则是：running 或 waiting 的 session 标题加粗，error 加下划线，remote 头部显示 poll 失败原因。
  - 看 README 里的视频：https://github.com/asheshgoplani/agent-deck
- **未读完成 inbox，与实时状态分开**：tmux-agent-status 区分"正在跑或在等你"和"已完成但你还没看"。另外有 wait/park 模式：把某个 agent 标成"稍后再说"，它就退出注意力队列。
  - 截图：https://github.com/samleeney/tmux-agent-status/blob/main/demo/full.png
- **notification ring 和跳到最新未读**：cmux 上游的做法是 pane 亮蓝圈、tab 高亮，用 `⌘⇧U` 跳到最新未读，`⌘I` 打开通知面板。
  - 截图：https://github.com/manaflow-ai/cmux/blob/main/docs/assets/notification-rings.png
- **fuzzy 跳转加 preview**：sesh 的 picker 和 tmux-sessionx 的右侧 preview（可以看 session 最后 N 行输出）。
  - 动图：https://github.com/joshmedeski/sesh/blob/main/sesh-demo.gif
- **声明式 group 和 glob 通配**：sesh 的 wildcard config，agent-deck 的 `[groups."projects/devops"]`。agent-deck 文档里有一条值得照搬的原则："group 只表达有策略差异的分组，主题信息放进标题。"
- **remote 健康状态内联显示**：agent-deck 在 remote 行旁边显示 `auth failed / timeout / host down`，和 `last_poll_ms`。
- **状态栏从配额出发，而不只是显示花了多少钱**：ccusage 的 5h block 和 Usage-Monitor 的 burn-rate 加预测。
- **看板视图**：vibe-kanban，以及 cmux 的 Agents Board 自定义 sidebar 模板（`cmux sidebar try agents-board`）。

---

## 3. iTerm2 `tmux -CC` 和 cmux `ssh-tmux`，对比每个 slot 一条 ssh+attach

### iTerm2 tmux -CC（✅ 官方文档）

**优点：**
- tmux window 显示成原生 window/tab，pane 是原生 split。
- 不需要 prefix 键，scrollback、搜索、复制都是原生的。
- iTerm2 退出或 ssh 断开后，`tmux -CC attach` 能恢复到原样。
- 3.7 起可以在后台开新窗口，不抢焦点。

**缺点：**
- 一个 tab 里不能混放 tmux pane 和普通 pane。
- 窗口尺寸遵循"不大于最小的已 attach client"，你在别处 attach 同一个 session 时会互相限制。
- 分屏 tab 可能出现灰色空区。
- 它不是 Ghostty，你会丢掉 cmux 的全部 sidebar、通知和 socket API。

**结论**：作为参照系很好，但不该迁移过去。

### cmux `ssh-tmux`（✅ 本仓库 docs 和 `Sources/RemoteTmux*`，以及 https://cmux.com/docs/remote-tmux）

**优点：**
- 原生 scrollback 和复制。
- 用 `refresh-client -C` 按真实格子数设置 remote 尺寸。
- split、close、swap-window 都会回写到 tmux。
- 粘贴走 `paste-buffer -p`，所以 agent 收到的是真正的 bracketed paste，拖进来的图片显示为 `[Image #N]`。
- 共享 ControlMaster，也可以走 ET（MFA host 只需认证一次）。
- 断线时冻结画面并指数退避重连。
- agent 状态和 OSC 通知能透传到 sidebar。
- **一条控制流可以承载多个 pane**，对应的是一个 ssh 子进程，而不是每个 slot 一个。

**缺点：**
- 还是 Beta，需要在 Settings → Beta Features 打开。
- 要求 remote 的 tmux ≥ 3.2。
- **mirror 不参与 session restore**：cmux 重启后要重新执行 `ssh-tmux`，而你的 cockpit 现在能从 json 自动重建。
- 多行粘贴会退化成逐键输入。
- 主屏 scrollback 在尺寸变化后不会重新折行。
- 不能走 mosh，因为 control mode 需要无损字节流。
- 映射模型和 cockpit 不一致：它是 session 对应 workspace，而 cockpit 是一个 workspace 里 4 个 slot、每个 slot 一个 session。默认的 whole-server mirror 会把 80 个 session 都变成 workspace，**所以必须用 `attach <session>`**。

**建议：**
1. slot 保持 ssh+attach。它最简单，约 20MB 一个 pane，而且已经能自动重连和从状态文件重建。
2. 加一个实验开关 `cockpit put --native N <session>`，改成调用 `cmux ssh-tmux dev02 attach <session>`，对比渲染延迟、scrollback 和复制体验。
3. **不管 slot 用哪种方式，agent 状态都直接复用 `@cmux_agent` 协议**，这是收益最大的一步。

### Ghostty 原生 control mode

还没有完成（issue #1935 open），短期内不要等它。

---

## 4. 给 cockpit 的 UX 改进，按价值/成本排序

| # | 改动 | 价值 | 成本 | 做法 |
|---|---|---|---|---|
| 1 | **tree 里每个 session 显示 agent 状态字形**：● working / ◆ needs input / ○ idle / ✓ done-unread；folder 显示聚合计数（例如 `3◆ 5●`） | 极高：80 个 session 里找"谁在等我" | 低 | 两种做法：remote 装 cmux 的 `@cmux_agent` hook（`Sources/RemoteTmuxAgentHookInstaller.swift`），或者装 tmux-agent-status 的 hook。之后 `tmux-tree.py` 只需运行一条 `tmux list-panes -a -F '#{session_name} #{@cmux_agent}'`，没有额外轮询成本 |
| 2 | **"Needs you" 虚拟 folder 置顶，加跳到下一个等待中 session 的快捷键**（类似 `⌘⇧U`） | 极高 | 低 | 依赖 #1；可以直接接 cmux 已有的通知和未读机制 |
| 3 | **done-unread inbox**：agent 从 working 变成 idle 时标为未读，放进 slot 看过之后清除；可以把某个 session "park" 掉，不进队列 | 高 | 中 | 借鉴 tmux-agent-status 的 inbox 和 park 模式 |
| 4 | **fuzzy 快速跳转**：`⌘K` 输入 session 名，回车放进当前 slot，`⌘1-4` 指定放到哪个 slot | 高 | 低 | 直接用 cmux command palette，或做一个 feed action |
| 5 | **状态栏显示 5h 配额窗口**：`5h ▓▓▓░ 62% · resets 1h12m`，附今日 $ 和 CPU/MEM 的 sparkline（最近 30 个采样） | 中高 | 低 | `ccusage blocks --active --json`，或 Usage-Monitor 的 `--write-state` |
| 6 | **悬停或选中时 preview**：tree 选中项旁显示该 session 最后 5 行输出（`capture-pane -p -S -5`），不占用 slot | 中高 | 中 | 只在悬停时按需抓取，不常驻轮询 |
| 7 | **按最近活跃排序或分组**（在 folder 内切换）：最近有输出的排前面，超过 24h 未 attach 的变灰并折叠成 "stale" | 中 | 低 | tree 已经有 idle age 数据 |
| 8 | **remote 健康徽标**：状态栏显示 `dev02 ● 38ms` 或 `reconnecting (3)`，poll 失败时显示原因 | 中 | 低 | 照 agent-deck 的 `last_poll_status` 做 |
| 9 | **slot 布局快照**：把 layout 加 slot→session 存成命名预设（例如 "eval"、"train"），一键切换 | 中 | 低 | cmux 上游已有 `cmux layout save/open`，可以对接 |
| 10 | **拖拽分组写回 config 时用 glob 建议**：拖进 folder 后，如果名字能匹配，提示 "也把 `eval-*` 都归进来？" | 低中 | 中 | 借鉴 sesh 的 wildcard |

---

## 5. 搜索清单（manifest）

- **实际执行的查询**：
  - `gh api repos/*`：拉取约 40 个候选 repo 的 star、pushed_at 和描述。不存在的 repo（`kodu-ai/claude-squad`、`sudosubin/zellij-session-manager` 等）已剔除，没有写进报告。
  - `gh search repos`，按 star 排序：claude tmux、tmux agent status、agent deck、tmux session sidebar 等。
  - WebFetch：iTerm2 tmux 文档、Ghostty #1935、WezTerm multiplexing、conductor.build。
  - 本地 cmux 文档：`docs/cli-contract.md`、`docs/remote-tmux-*.md`、`docs/investigations/remote-agent-status-sidebar.md`、`docs/workspace-groups.md`、`docs/custom-sidebars.md`、`web/messages/en.json` 中的 remoteTmux 段落、`CHANGELOG.md`。
- **README 抓取存档**：`/tmp/cockpit-research/*.md`（13 份）。
- **没有覆盖的部分**：
  - 没有搜 HN、Reddit、X 上的讨论。
  - Zed terminal、Tabby、Warp 只看了首页或 repo，没有深读。
  - WezTerm 自身是否支持 tmux -CC 没有核实（Ghostty issue 里有人提到，只算 📌）。
  - Conductor 是闭源的，只读了官网。
  - zellij session-manager 插件的文档链接返回 404，所以只引用了 resurrection 页面。
- **停止原因**：每个角度都至少有 2 个以上已核实的来源，而且最后几轮搜索（agent-deck、tmux-agent-status 等变体）没有再出现新的高相关项目。
