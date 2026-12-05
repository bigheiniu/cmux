# cmux-like products and tmux agent cockpits: landscape survey

Date: 2026-12-04. Read-only research. No GitHub writes (no stars, forks or comments).

**How to read this.** Star counts and dates come from `gh api repos/<o>/<r>` on 2026-12-04. The date is `pushed_at`, the last push, not `updated_at`. Stars are approximate, and a single trending spike can inflate them. Feature claims come from each repo's README, fetched raw from `raw.githubusercontent.com/<o>/<r>/HEAD/README.md` the same day, or from the docs pages named in the text.

**Markers.**
- ✅ means I fetched the page and read its content.
- 📌 means a search-result pointer that I did not fetch and verify.

**Related file.** `../RESEARCH.md` (2026-12-03, Chinese) already covers sesh, tmux-sessionx, tmux-resurrect, agent-deck, tmux-agent-status, claude-squad, ccmanager, vibe-kanban, Crystal, Conductor and cmux `ssh-tmux`. This report widens that list to about 55 projects. It focuses on what is new: herdr, tuios, Rex, Ghosthub, agenmux, the shared state protocols, Codex hooks, and the Ghostty-based terminal wave.

## Plan (stated here instead of a plan-first checkpoint, per the lead's instruction)

```
SEARCH PLAN: cmux-like terminals and tmux-backed agent cockpits
Angles:      (1) Ghostty/libghostty-based terminals for agents; (2) agent-aware terminal multiplexers;
             (3) tmux plugins/TUIs that manage agent sessions; (4) parallel-agent orchestrators (worktrees);
             (5) web/mobile/remote dashboards; (6) how each detects agent state, Codex included
Channels:    GitHub (authenticated gh search/repositories + repo metadata + raw READMEs + selected docs),
             HN Algolia (stories), DuckDuckGo HTML (walled), Bing (headless), WebFetch of product docs
Hardness:    standard to hard (breadth first, then mechanism deep dives on about 10 projects)
External DR: none
Stop rule:   ≥20 verified candidates across ≥5 categories, and new GitHub queries returning only repeats
Output:      this report (no other dumps in the repo; raw JSON/README dumps are in /tmp/cmuxr/)
```

---

## 1. TL;DR

1. **The field has changed since cmux shipped (Feb 2026).** There are now three serious families:
   - **Agent-aware multiplexers that run on the server**: herdr (~54k★), tuios, and Rex, the terminal from the Ghostty team. They own the PTYs, survive SSH drops, and expose a CLI and socket API.
   - **Native macOS libghostty terminals that copy cmux**: Calyx, zentty, termio, omux, kooky, Mux0, mori, Ghosthub.
   - **tmux plugins and sidebars that add agent state to plain tmux**: tmux-agent-sidebar, opensessions, agenmux, tmux-agent-status, tmux-agent-indicator, multiplexer-sidebar.
2. **The cockpit's architecture is mainstream.** That architecture is a remote box with tmux owning the processes, a thin native client, a session tree, and agent state. **Ghosthub** (macOS, libghostty, a remote tmux/herdr/Rex/Zellij sidebar over SSH) is the closest existing product. **mori** (each worktree is a tmux session, libghostty, local and SSH) is next.
3. **Agent state detection has settled on a layered model.** In order of trust:
   1. The agent reports for itself, through hooks or a protocol.
   2. A program escape sequence (OSC 7501).
   3. Screen rules matched against the pane's bottom lines.
   4. Silence or stall timers.
   5. Process detection.

   tuios writes this down as an explicit precedence table. herdr ships screen-detection "manifests" that can be updated remotely and explained with `herdr agent explain`.
4. **Codex now has lifecycle hooks.** Séance, zj-radar, tmux-agent-sidebar, tmux-agent-status and tmux-agent-indicator all wire Codex through hooks. Codex asks you to trust them once via `/hooks`. So Codex state no longer needs screen scraping. Screen rules remain the fallback, and they are still the only way to see the "usage limit reached" line.
5. **Two open state protocols are emerging. Follow them rather than inventing a third.**
   - **OSC 7501 Program Status Protocol**, from Superlogical/Rex. libghostty-vt parses it since ghostty#14560 (merged 2026-10-06), and tuios reads it.
   - **herdr's pane-state protocol**: `HERDR_ENV`, `HERDR_PANE_ID`, a socket, and `herdr pane report-agent`. Several agents emit it natively, and tuios emulates it.

---

## 2. Comparison table

Columns:
- **Stack**: N-mac means a native macOS Swift/AppKit app; TUI means it runs inside any terminal.
- **State src**: how agent state is obtained. H = hooks, S = screen rules or scraping, P = process detection, O = an OSC or protocol report.
- **Remote**: whether it can show or attach sessions on another machine.

### 2.1 Ghostty / libghostty-based terminals

| Project | ★ / last push | Stack | What it is | State src (Codex?) | Remote | Notable vs cmux |
|---|---|---|---|---|---|---|
| ✅ [manaflow-ai/cmux](https://github.com/manaflow-ai/cmux) (baseline) | 29.1k / 2026-12-05 | N-mac, libghostty | Vertical tabs, notification rings, socket/CLI, browser pane, `cmux ssh`, `claude-teams` | H (Claude, Codex) | `cmux ssh`, `ssh-tmux` (Beta) | n/a |
| ✅ [kenn-io/ghosthub](https://github.com/kenn-io/ghosthub) | 111 / 2026-12-04 | N-mac, libghostty 1.4.0 | **A hub for local and remote multiplexers.** Its sidebar lists tmux, herdr, Rex and Zellij sessions on the Mac and on SSH hosts, and attaching never opens a local shell | Approval / Input / Done / Working; waiting sessions sort to the top | **SSH-first**: auto-reconnect, restores tmux sessions after a host reboot and resumes Claude, Codex and agy | **Closest analogue to the cockpit**: multiplexer-agnostic, sidebar previews of tmux sessions, Cmd-V image paste into remote tmux, Cmd-click on remote file paths opens Quick Look without scp |
| ✅ [vaayne/mori](https://github.com/vaayne/mori) | 306 / 2026-08-05 | N-mac, libghostty + tmux | Project, then worktree (a tmux session), then window (a tab), then pane (a split) | n/a | Local and SSH; MoriRemote iOS app | Maps the sidebar tree onto the tmux hierarchy, the same idea as the cockpit; `mori` CLI over a Unix socket |
| ✅ [yuuichieguchi/Calyx](https://github.com/yuuichieguchi/Calyx) | 367 / 2026-11-30 | N-mac, Swift 6.4, libghostty | Supervise agents in parallel | H via "AI Agent IPC" (Claude, Codex, OpenCode, ...); working/blocked/idle/done with subagent rows | Persistent sessions, including on SSH hosts | **Approval Inbox** that gathers permission prompts from every pane; a **command log** that agents can read; per-line diff review sent to an agent |
| ✅ [dedene/zentty](https://github.com/dedene/zentty) | 333 / 2026-11-29 | N-mac, Ghostty | Agent-driven-dev terminal | H for about 18 agents; working/waiting/approval/**compacting** | Drop a file on an ssh pane to upload it and paste its remote path | **Menu-bar agent status**; subagent and team badges; OSC 9;4 progress from any program; 1Password and ssh-agent prompts point to the pane that triggered them |
| ✅ [termio-sh/termio](https://github.com/termio-sh/termio) | 726 / 2026-11-30 | N-mac + `termiod` daemon | "A tmux alternative": the shell lives in a daemon | H, installed on first launch; menu-bar tray rings when an agent is blocked | **Remote ADE**: copies one binary to `~/.local/bin` over SSH, starts the daemon and installs hooks there | `termio session list` and `termio session watch` give scriptable status streams |
| ✅ [onurozcan/omux](https://github.com/onurozcan/omux) | 195 / 2026-11-29 | N-mac Swift | A fleet of Claude Code and Codex sessions | Claude permissions and **Codex approvals get Allow/Deny buttons in the sidebar** | Projects on SSH machines keep running when the Mac sleeps | Dock badge counts sessions waiting; project tile colours; PR checks next to a worktree session |
| ✅ [iAmCorey/kooky](https://github.com/iAmCorey/kooky) | 657 / 2026-11-28 | N-mac | Sidebar workspaces and splits | Running / waiting (amber) / idle; tool pill | SSH workspaces in which agent tabs start their agent on the remote | **Keep-awake while an agent works**; prompt composer (⌘L); confirmation before pasting multi-line text that could run commands |
| ✅ [10xChengTu/Mux0](https://github.com/10xChengTu/Mux0) | 342 / 2026-07-07 | N-mac | Tabs, splits, agent status | H (Claude, OpenCode, Codex), configured automatically; each turn tagged success or failed | n/a | Hovering a status icon shows the current tool ("Edit Foo.swift") plus a one-line summary of the last reply |
| ✅ [maddada/Ghostex](https://github.com/maddada/Ghostex) | 1.8k / 2026-12-05 | Rust + GPUI + Ghostty | Agent workspace (chat or CLI) plus mobile | Inbox; credits cmux for its hook and notification patterns | Easy Connect or SSH | A coordinator chat collects reports from worker threads |
| ✅ [no1msd/seance](https://github.com/no1msd/seance) | 139 / 2026-09-11 | GTK4 (Linux), libghostty | Scrolling multiplexer that tracks agents | H; **Codex hooks need a one-time trust via `/hooks`**; agy through its status-line callback | n/a | Shows how to inject Codex hooks per invocation without touching the user's Codex home |
| ✅ [coder/boo](https://github.com/coder/boo) | 798 / 2026-07-05 | Zig, libghostty-vt | screen-style multiplexer | n/a | n/a | `boo wait --text`, `boo wait --idle` (2 s of quiet); state redrawn from libghostty instead of tmux's own grid |
| ✅ [xuzhougeng/wispterm](https://github.com/xuzhougeng/wispterm) | 471 / 2026-12-04 | Zig, libghostty-vt, cross-platform | Remote-dev workspace | n/a | SSH file explorer, port-forward manager | Browses Codex and Claude history on local and SSH machines and resumes sessions; prompt queue sent when the agent goes idle |
| ✅ [mizorewww/Rayon](https://github.com/mizorewww/Rayon) | 2.4k / 2026-12-02 | N-mac, Ghostty | SSH terminal + SFTP + server monitor | none | Yes | **Agentless server monitor** (CPU, memory, disk, network, GPU) with a menu-bar version |
| ✅ [Superlogical Rex](https://www.superlogical.com/rex) (license not stated on the page) | n/a | Native Mac/iOS/Windows; Linux server | "Make any machine feel like localhost", from the Ghostty team, built on libghostty | Programs report working / waiting / done | Custom protocol plus native Tailscale and SSH | `rex run/wait/capture/send/events`, Lua `rex do`; programs register a resume command for automatic restart. It has an ecosystem of third-party clients (rex-rune, rexpocket, rex-gpui) |

### 2.2 Agent-aware terminal multiplexers (server-side, run in any terminal)

| Project | ★ / last push | Stack | State src | Remote | Notable |
|---|---|---|---|---|---|
| ✅ [herdrdev/herdr](https://github.com/herdrdev/herdr) | 54.3k / 2026-12-01 (also [herdr-app](https://github.com/herdrdev/herdr-app) desktop app, 3.9k) | Rust single binary, Apache-2.0 | P + S through **detection manifests** (bundled, remotely hot-updated, local override at `~/.config/herdr/agent-detection/<agent>.toml`); agent self-reports override the screen. Codex is screen-detected, and the integration adds resume after a restart | **Machines**: `herdr machine add workbox` uses plain OpenSSH ControlMaster (`ControlPersist 600`). Each host runs its own server, and the client shows one combined agent list. Only the selected machine streams screens; the others send state and notifications only. Backoff up to 2 min; dimmed cached state while disconnected | `herdr agent explain` names the matched rule and its source; `agent wait`; and the docs warn that "idle status is not authorization to approve an action". The ecosystem includes iOS clients (Remux, Heeler) and a Telegram bridge (ccgram). YC-backed per HN (📌) |
| ✅ [Gaurav-Gosain/tuios](https://github.com/Gaurav-Gosain/tuios) | 6.9k / 2026-12-05 | Go (Bubble Tea v2); an optional libghostty-vt build | **Explicit source precedence**: report > program (OSC 7501) > osc > screen > stall > detect. States are none/working/needs_input/idle/done/errored/unknown/**limit_reached**, plus `blocked_by` = approval/question/auth | `tuios hosts add` keeps an ssh link; remote agents show in one rail and Inbox; answering prompts remotely is **off by default** | **Emulates herdr's socket protocol**, so herdr-aware agents report to it; a tmux shim for Claude agent teams; "event-driven rendering for near-zero idle CPU" |
| ✅ [wainmann/agent-manager](https://github.com/wainmann/agent-manager) | 721 / 2026-12-04 | Go TUI over tmux | S for 14 agents | n/a | **A private tmux server (`tmux -L agentmgr`)** so agent sessions never mix with the user's own; answer an agent without attaching |
| ✅ [Sma1lboy/rove](https://github.com/Sma1lboy/rove) | 192 / 2026-12-05 | Bun TUI + web | Inbox | Register a second machine over SSH | **Hands a task to another engine when quota runs out** (Claude to Codex) |
| ✅ [leapmux/leapmux](https://github.com/leapmux/leapmux) | 124 / 2026-12-05 | Go + SolidJS / Tauri | n/a | A hub relays an encrypted (Noise_NK) link to workers | Worker/hub split for remote boxes |
| ✅ [vfarcic/dot-agent-deck](https://github.com/vfarcic/dot-agent-deck) | 141 / 2026-12-05 | Rust daemon with TUI and desktop clients | H (`hooks install`) | `connect` over ssh; the desktop app shows remote and local agents together | Cron-scheduled prompts run by the daemon; OpenTelemetry for every agent run |

### 2.3 tmux agent managers, sidebars and plugins

| Project | ★ / last push | Stack | State src (Codex?) | Notable for the cockpit |
|---|---|---|---|---|
| ✅ [asheshgoplani/agent-deck](https://github.com/asheshgoplani/agent-deck) | 1.4k / 2026-12-04 | Go TUI over tmux | Working / waiting / done; `session annotate --hint status=needs-input` | `remote add dev user@dev-box` installs itself on the remote; each remote shows its poll status (`auth failed`/`timeout`/`host down`); `remote drain` pulls finished reports into a local inbox; web mode; a "fleet board" kanban driven by annotations |
| ✅ [agent-of-empires/agent-of-empires](https://github.com/agent-of-empires/agent-of-empires) | 5.3k / 2026-12-05 | Rust TUI + web (`aoe serve`) | Status detection | Plain tmux sessions you can `tmux attach`; HTTP API; Docker sandboxes; inspired by agent-deck |
| ✅ [smtg-ai/claude-squad](https://github.com/smtg-ai/claude-squad) | 8.9k / 2026-11-13 | Go TUI, tmux + worktrees | Screen-based | The original "tmux + worktree" manager; AGPL |
| ✅ [hiroppy/tmux-agent-sidebar](https://github.com/hiroppy/tmux-agent-sidebar) | 584 / 2026-12-02 | Rust TPM plugin | H (Claude, **Codex**, OpenCode plugin bridge) | One sidebar across all sessions and windows: prompts, tool calls, response previews, **background shell state, wait reasons, subagent trees**, desktop notifications; spawns and tears down a worktree plus agent with one key |
| ✅ [Ataraxy-Labs/opensessions](https://github.com/Ataraxy-Labs/opensessions) | 1.2k / 2026-06-23 | Rust/ratatui TPM plugin | Amp, Claude, Codex, OpenCode | **Per-thread unseen markers** for done/error/interrupted; detected localhost ports; **HTTP push API** (`POST 127.0.0.1:7391/set-status`, `/set-progress`, `/log`) for scripts |
| ✅ [snirt/agenmux](https://github.com/snirt/agenmux) | 73 / 2026-11-26 | Rust, tmux + Rex | **S with no hooks**: per-agent `.conf` files with `BLOCKED_SCREEN`, `WORKING_SCREEN`, `CHECK_ORDER`, `SCREEN_LINES=20`; title rules | The simplest declarative screen-rule format to copy; `agenmux detect <conf> <screen-file>` tests a rule offline; restores recently closed layouts |
| ✅ [samleeney/tmux-agent-status](https://github.com/samleeney/tmux-agent-status) | 294 / 2026-09-28 | Shell TPM plugin | H for Claude **and Codex** (`codex-hook.sh`) | **An unread-completion inbox kept separate from live status**; hierarchical fzf switcher; works with remote tmux |
| ✅ [accessd/tmux-agent-indicator](https://github.com/accessd/tmux-agent-indicator) | 105 / 2026-10-26 | Shell | H (Claude/Codex: prompt submit, permission request, stop) + process fallback | Pane borders and colours; **"deferred reset": colours stay until the pane gets focus** |
| ✅ [milanglacier/multiplexer-sidebar](https://github.com/milanglacier/multiplexer-sidebar) | 24 / 2026-11-30 | Python | Agents across tmux, zellij and herdr | **Run it bare right after you ssh in** to see every multiplexer's sessions; you can copy it onto any server |
| ✅ [marktoda/zj-radar](https://github.com/marktoda/zj-radar) | 76 / 2026-11-19 | Rust wasm (Zellij) | H; `zj-radar setup codex` | Versioned JSON hook payload (`zj_radar.status.v1`); `attention-next` key binding |
| ✅ [raine/workmux](https://github.com/raine/workmux) | 3.1k / 2026-12-01 | Rust | Sidebar of agents | Worktree + tmux window lifecycle (`add`/merge/cleanup) |
| ✅ [Dicklesworthstone/ntm](https://github.com/Dicklesworthstone/ntm) | 472 / 2026-12-04 | Go | n/a | Treats tmux as a control plane: `--robot-*` output, REST/SSE/WebSocket/OpenAPI, checkpoints |
| ✅ [gavraz/recon](https://github.com/gavraz/recon) | 269 / 2026-07-17 | Rust TUI | Claude: Input/Idle/Working, **model, context (45k/1M)**, last active | Table columns worth copying; a "rooms" view for a side monitor |
| ✅ [wavyrai/tmux-ide](https://github.com/wavyrai/tmux-ide) | 578 / 2026-12-04 | TS app + bundled tmux 3.7c | Agent status | tmux owns the processes, so closing the app never stops an agent |
| ✅ [jarredkenny/jmux](https://github.com/jarredkenny/jmux) | 85 / 2026-08-29 | TS, tmux | Who's working or finished | Tracker stages become sidebar tabs; "Parked (n)" collapses handed-off sessions |
| ✅ [lout33/termcanvas](https://github.com/lout33/termcanvas) | 27 / 2026-08-02 | macOS app over tmux | Heuristic | A **live agent spawn-lineage tree** in the sidebar; working/idle/done/**stale**/failed/waiting summary |
| ✅ [nielsgroen/claude-tmux](https://github.com/nielsgroen/claude-tmux) | 212 / 2026-04-17 | Rust tmux popup | Claude | Runs as a `display-popup` picker |
| ✅ [timvw/tmux-assistant-resurrect](https://github.com/timvw/tmux-assistant-resurrect) | 109 / 2026-11-28 | Shell, tmux-resurrect hook | P (binary name) + session IDs | **Restores Claude, Codex and others into their conversations after a reboot** (also 📌 andrewboldi/tmux-restore) |
| ✅ [kbwo/ccmanager](https://github.com/kbwo/ccmanager) | 1.3k / 2026-12-03 | TS, no tmux | Configurable detection strategy per CLI | Status-change hooks |

### 2.4 Parallel-agent orchestrators (worktree-centric, mostly local)

| Project | ★ / last push | Stack | Remote | Note |
|---|---|---|---|---|
| ✅ [BloopAI/vibe-kanban](https://github.com/BloopAI/vibe-kanban) | 28.9k / 2026-12-01 | Rust + web | Remote deployment plus editor-over-SSH | Kanban paradigm |
| ✅ [ParadevAI/Paradev](https://github.com/ParadevAI/Paradev) (formerly Superset; `superset-sh/superset` redirects here) | 17.2k / 2026-12-05 | TS desktop | Remote/cloud (Pro), mobile | Chime and dock badge; automations triggered by events |
| ✅ [generalaction/emdash](https://github.com/generalaction/emdash) | 6.3k / 2026-12-05 | TS desktop | **SSH/SFTP remote projects** | Adds marked hook entries to each agent's config |
| ✅ [nimbalyst/nimbalyst](https://github.com/nimbalyst/nimbalyst) (formerly stravu/crystal) | 2.1k / 2026-12-04 | TS desktop + iOS | n/a | Embedded Ghostty terminal; iOS push |
| ✅ [johannesjo/parallel-code](https://github.com/johannesjo/parallel-code) | 1.1k / 2026-12-04 | TS desktop | Phone UI | A board sorted by "Needs you / Stopped / Working / In PR"; `Ctrl+Tab` jumps to the next task waiting |
| ✅ [greenfield-inc/Pane](https://github.com/greenfield-inc/Pane) | 710 / 2026-12-05 | TS desktop | Remote Pane over Tailscale/SSH; QR pairing | Lists `~/.ssh/config` hosts in the sidebar |
| ✅ [awslabs/cli-agent-orchestrator](https://github.com/awslabs/cli-agent-orchestrator) | 1.9k / 2026-12-05 | Python, tmux | "Remote CAO" on an always-on EC2 box | Supervisor/worker over tmux; HTTP API + PTY WebSocket |
| ✅ [gastownhall/gastown](https://github.com/gastownhall/gastown) | 19.0k / 2026-11-14 | Go, tmux | n/a | A "Witness" per rig detects stuck agents; caps concurrent dispatch |
| ✅ [coder/xum](https://github.com/coder/xum) (formerly coder/cmux, then coder/mux) | 2.1k / 2026-12-04 | TS desktop | n/a | Name collision with cmux |
| ✅ [craigsc/cmux](https://github.com/craigsc/cmux) | 607 / 2026-06-16 | Shell | n/a | "tmux for Claude Code", a worktree wrapper; name collision |

### 2.5 Web, mobile and remote dashboards over tmux

| Project | ★ / last push | Stack | Notable |
|---|---|---|---|
| ✅ [gbasin/agentboard](https://github.com/gbasin/agentboard) | 429 / 2026-12-05 | Web UI for tmux | **Remote hosts over plain SSH with nothing installed remotely** (`AGENTBOARD_REMOTE_HOSTS`, `BatchMode=yes`). Status comes from pane content. **Permissions are tiered**: list only by default, then `ALLOW_ATTACH`, then `ALLOW_CONTROL`. Transcripts are matched to tmux windows with `rg`; subagent counter; PR chips; "Hibernate" closes the window and keeps the conversation |
| ✅ [jiangmuran/vibepanel](https://github.com/jiangmuran/vibepanel) | 365 / 2026-11-29 | Go static binary + tmux | A dedicated tmux socket plus a **systemd cgroup memory pool**. State is encoded by **shape as well as colour** (▲ waiting, ● working, ✓ done, □ exit 0, × exit ≠ 0). One-click hook install that previews the config diff and backs up the file. Telegram, Feishu and WeChat approval cards |
| ✅ [Ark0N/Codeman](https://github.com/Ark0N/Codeman) | 861 / 2026-12-03 | TS web over tmux | Tailscale serve (loopback bind); respawn on idle; auto-resume when the subscription limit resets |
| ✅ [almogdepaz/wolfpack](https://github.com/almogdepaz/wolfpack) | 52 / 2026-12-05 | Rust PTY broker + PWA | Tailnet only |
| ✅ [handmux/handmux](https://github.com/handmux/handmux) | 172 / 2026-10-22 | Node web over tmux | Phone inbox and approvals; `handmux push` sends a notification from scripts or CI |
| ✅ [receptron/mulmoterminal](https://github.com/receptron/mulmoterminal) | 287 / 2026-12-04 | Browser grid | Blue working, green done, amber needs you |
| ✅ [alexei-led/ccgram](https://github.com/alexei-led/ccgram) | 288 / 2026-12-03 | Python Telegram bot | One Telegram topic per tmux window, or per herdr or agterm session; Claude hooks give instant notifications |
| ✅ [h3nock/remux](https://github.com/h3nock/remux) | 550 / 2026-12-04 | iOS, GhosttyKit + SSH | Native iOS client for tmux and herdr; the agents list puts those that need you first |
| ✅ [ZingerLittleBee/Heeler](https://github.com/ZingerLittleBee/Heeler) | 974 / 2026-12-04 | iOS, libghostty | herdr/tmux/Rex client; E2E-encrypted push when an agent is Blocked or Done; Live Activities; usage limits |
| ✅ [eneskirca/nodeterm](https://github.com/eneskirca/nodeterm) | 2.6k / 2026-12-04 | TS canvas | Hook-driven RUNNING / NEEDS YOU badges, "no output scraping"; remote SSH projects |

Other names surfaced only as HN pointers (📌, not fetched): ClaudeTTY ("undying replacement for cmux"), colm (Niri-like terminal), Helium Terminal and Gvmux (libghostty), Bento Term, Honeymux, aimux, Aq (attention queue), Fleet Deck, Clawdline, back2vibing, Canban, shepherdr, cornercase-terminal. I also saw a Bing result titled "Conductor is joining Meta" but did not open it.

---

## 3. Top 5 worth studying for the cockpit

### 1. herdr: remote-machine model and detection manifests
- **Remote design to copy.** One OpenSSH ControlMaster per host is shared by the sidebar, setup and API calls. Only the focused machine streams screens; the others send state and notifications only. Each host is retried independently with backoff, and a disconnected host stays dimmed with input blocked. The cockpit already polls dev02, so this pattern applies directly to a multi-host tree.
- **Detection manifests.** Per-agent TOML files that match the bottom of the screen. There is a strict blocked rule: blocked only on a known approval or question UI, otherwise idle with a named fallback reason. Local overrides win. `explain` shows which rule fired. Borrow the format, and the "explain" idea for debugging wrong states.
- **Socket and env protocol** (`HERDR_PANE_ID`, `pane report-agent`). Several agents already emit it, and tuios accepts it. A cockpit-side receiver would get state from those agents for free.

### 2. tuios: precedence model and OSC 7501
- **Source ranking** (report > program > osc > screen > stall > detect). A lower source never overwrites a higher claim, and you can query which source won. This is the cleanest answer to "the hook says working but the screen says waiting".
- **Extra states**: `limit_reached` (read from Claude's `StopFailure` hook or the limit line on screen), and `blocked_by` = approval/question/auth. Both are useful in a tree badge.
- **OSC 7501**. Any script can report state with one escape sequence, and libghostty-vt already parses it. In a cmux pane attached to remote tmux, the sequence can come from remote jobs as well as agents. Check that tmux passes it through (`allow-passthrough`).

### 3. Ghosthub, with mori as runner-up: the closest native-mac product
- Ghosthub's sidebar is host, then multiplexer, then session. It has waiting-first sorting, live tmux previews in the sidebar, and auto-reconnect. Two remote ergonomics are worth copying: **Cmd-V image paste into remote tmux**, and **Cmd-click a remote path to open Quick Look without scp**.
- Its post-reboot step restores tmux sessions and resumes Claude and Codex conversations. That matches tmux-assistant-resurrect.
- mori shows the "the tree is the tmux hierarchy" mapping, plus a socket CLI, which is the same direction the cockpit is taking.

### 4. tmux-agent-sidebar, tmux-agent-status and agenmux: the dev-box data source
- **Codex via hooks.** tmux-agent-status ships `codex-hook.sh`, and tmux-agent-sidebar has a Codex setup snippet. Codex asks you to trust hooks once through `/hooks` (Séance and zj-radar say so explicitly). This fills the cockpit's current Claude-only state gap.
- **Status separate from inbox.** tmux-agent-status keeps an unread-completion inbox apart from live status. opensessions has per-thread unseen markers. accessd's "colour persists until the pane is focused" is the same idea.
- **Fallback without hooks.** agenmux's `.conf` screen rules (`BLOCKED_SCREEN`/`WORKING_SCREEN`/`CHECK_ORDER`) can be tested offline with `agenmux detect`. Use them for agents or panes where hooks aren't installed.
- **Rich row content.** tmux-agent-sidebar shows wait reasons, background shells and subagent trees. recon shows model and context usage per row.

### 5. agentboard and agent-deck: remote fleet UX and safety tiers
- **agentboard** reaches remote hosts over SSH in `BatchMode` with nothing installed. Its permissions escalate from list, to attach, to control. It also matches transcripts to tmux windows to show the last prompt and a subagent count.
- **agent-deck**:
  - Shows remote poll health beside each host (`auth failed`, `timeout`, `host down`).
  - Pauses polling for 2 minutes after an auth failure.
  - Pulls finished reports from a remote into a local inbox with `remote drain`.
  - Has a "fleet board" driven by `session annotate --hint status=…`.

---

## 4. Ideas to borrow, ranked by value for cost (cockpit-specific)

1. **Codex state through hooks.** Install Codex lifecycle hooks on dev02 that write the same state file or `@option` the Claude hooks already write. Codex asks once for `/hooks` trust. Add a screen-rule fallback in agenmux's format for the "usage limit" line and for un-hooked panes.
2. **A source-ranked state merge, after tuios.** Keep a `source` next to each state (hook > OSC 7501 > screen > stall) and never let a lower source overwrite a higher one. Show the winning source in a tooltip, after `herdr agent explain`.
3. **A separate "unseen done" inbox.** Clear it on focus, not when the hook fires (accessd's deferred reset, opensessions' unseen markers). The cockpit's ✓ already does this. Extend it to error and interrupted, and add `limit_reached` as its own badge.
4. **Remote host health in the tree.** Add auth-failed / timeout / host-down badges, back off after an auth failure, and dim the last-known state while disconnected (agent-deck, herdr). Use one shared ControlMaster for all cockpit SSH traffic (herdr).
5. **Emit and accept the open protocols.** Read OSC 7501 so build and eval scripts can light up the tree. Optionally answer herdr's pane-report env and socket, so herdr-aware agents report without hooks.
6. **Richer rows and the next-waiting key.** Show model, context used, last prompt, wait reason and subagent count (recon, agentboard, tmux-agent-sidebar). Add a jump-to-next-waiting key, like `Ctrl+Tab` in parallel-code or `attention-next` in zj-radar.
7. **Restore after reboot.** Add tmux-assistant-resurrect or a Ghosthub-style restore so Claude and Codex conversations come back into their tmux sessions after dev02 reboots. This complements tmux-resurrect from the earlier report.
8. **Stay low-resource.** Only the focused host or pane streams; the rest send state only (herdr). Use event-driven redraw (tuios). Use a private tmux socket for agents (agent-manager's `-L agentmgr`), and consider a cgroup memory pool per agent (vibepanel).

---

## 5. Search manifest

```
SEARCH MANIFEST: cmux-like products / tmux agent cockpits, 2026-12-04

Executed queries
 GitHub (gh api search/repositories, sort=stars). Raw JSON is in /tmp/cmuxr/gh/q*.json:
  q1  libghostty                                              total 438   (top 30 read)
  q2  ghostty in:name,description stars:>50                   total 97    (top 30)
  q3  claude code tmux in:name,description,readme stars:>30   total 1668  (top 30; mostly awesome-lists, low signal)
  q4  agent tmux sessions manager stars:>30                   total 3
  q5  coding agents terminal multiplexer stars:>30            total 18    (all read)
  q6  claude code codex parallel agents worktree stars:>100   total 6
  q7  tmux claude in:name,description stars:>50               total 48    (top 25)
  q8  tmux agents in:name,description stars:>50               total 53    (top 25)
  q9  tmux codex in:name,description stars:>20                total 48    (top 25)
  q10 claude-squad OR agent-deck OR "agent deck" in:name      total 10
  q11 claude code sessions dashboard stars:>100               total 22    (top 20)
  q12 agent status notification terminal in:description       total 0
  q13 parallel coding agents in:description stars:>300        total 52    (top 20)
  q14 tmux sidebar in:name,description stars:>20              total 13
  q15/q16 OR-name queries (vibe-kanban/crystal/... and agent-of-empires/superset/...) returned generic "agents" repos and were discarded; resolved by direct repos/ lookups instead
  q17 zellij agents stars:>20                                 total 6
  q18 rex terminal multiplexer in:description                 total 32    (top 20)
  q19 macOS terminal agents sidebar notifications             total 0
  q20 remote dev box agents ssh dashboard                     total 0
 Direct lookups: repos/<o>/<r> metadata for 58 repos (/tmp/cmuxr/meta.tsv) plus raw README for each
   (/tmp/cmuxr/readme/), and herdr-app, coder/cmux→coder/xum, superset-sh/superset→ParadevAI/Paradev, tmux-restore.
 Docs fetched: tuios docs/AGENT_STATE.md and docs/PROGRAM_STATUS.md; agent-deck docs/guide/remote-and-web.md and
   docs/guide/sessions.md; agenmux docs/custom-agents.md, usage.md and notifications.md; agentboard docs/remote-hosts.md
   (all ✅ in /tmp/cmuxr/docs/).
 WebFetch: herdr.dev/docs/agents ✅, herdr.dev/docs/connecting-machines ✅, superlogical.com/rex ✅
 HN Algolia (tags=story, hitsPerPage=15): "cmux", "herdr", "Show HN tmux agents", "Show HN Claude Code sessions tmux",
   "Show HN terminal coding agents", "libghostty", "agent-deck", "claude squad". Raw JSON is in /tmp/cmuxr/hn/.
 DuckDuckGo HTML: 4 queries. All returned the duck-CAPTCHA wall (~15 KB body, challenge markers present).
   This is a coverage gap, not a zero.
 Bing (headless): "cmux alternative terminal AI coding agents", "reddit cmux alternative tmux agents",
   "Superlogical Rex terminal multiplexer agents", "Conductor build parallel claude code mac app".
   Results used only as pointers (Rex, which was then fetched; the Conductor/Meta headline, not fetched).

Stopped because: >50 candidates across 5 categories were verified from repo metadata and READMEs. The last GitHub
  queries (q17–q20) returned only repeats or zero, and HN pointers added only small or unverified items.

Coverage gaps:
 - Reddit was not reached: Bing returned generic pages, DDG was walled, and the browser relay was not used.
   X, YouTube and Zhihu were not searched.
 - GitHub search pages were capped at top 20–30 by stars per query. Low-star projects in high-total queries
   (q1 438, q3 1668) were not enumerated.
 - Closed-source products were only partly covered: Rex (fetched), Conductor (covered in ../RESEARCH.md);
   Warp and others not searched.
 - Mechanism details (how state is detected) were verified in docs for herdr, tuios, agenmux, agentboard and
   agent-deck only. For the others the claims come from README text.
 - Star counts were not checked for trending inflation. herdr's 54k in about 8 months is very fast; treat it as attention, not adoption.
 - I did not install or run any tool.
```
