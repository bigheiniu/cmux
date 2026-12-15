# cmux-cockpit

One cmux workspace for living on a remote dev box (default `dev02`):

- **left**: the `tls` tree (folders from `tmux-groups.conf`, via the remote `tmux-tree.py`)
- **right**: free-form panes, each attached to a remote tmux session. Split, resize
  and close them in cmux; the layout is saved per view. Presets (`single` 1, `cols` 1|2,
  `stack` 1|2/3, `grid` 2x2, `rows` 1/2) rearrange the current sessions.
- **bottom**: host CPU/MEM/disk and today's Claude Code tokens (+ ccusage cost)

```sh
cockpit up                 # open (or focus) the cockpit; rebuilds if its panes are dead
cockpit up --layout grid   # switch layout
cockpit put 2 miles        # put a session into pane 2 (tree order)
cockpit put auto miles     # place it like a click
cockpit up --tab eval      # a second, independent cockpit
```

**Native mode** (automatic on a cmux build from this branch): the tree renders in
cmux's own left sidebar (`sidebars/cockpit.js`) and the metrics in a status bar
along the window bottom (`sidebars/cockpit-status.js`); the workspace holds only
the slots. A small background `feeder` pushes data with `sidebar.feed.set` and
receives sidebar taps as `sidebar.feed.action` events. Click a session to show it:
it is focused if already open, else it fills an empty pane, else the largest pane
is split along its long side (up to 4 panes), else it replaces the pane you looked
at least recently. Right-click a session to split right/down with it or open it in
pane N; right-click a pane to split, zoom, empty or close it. Drag a session onto a pane: the middle opens it as a new tab in that pane, an edge splits it. Panes you close, move or
resize in cmux are picked up within ~2s, click a folder to fold, click the layout
label (or right-click it) to switch layouts. Drag a session onto a folder to
refile it (rewrites the remote `tmux-groups.conf`, committed when it was clean).
Each Claude Code session shows its state: ◐ working, ◆ waiting on a prompt,
✓ finished and not yet looked at (cleared once you focus its slot or click it;
slots stay attached, so attaching doesn't count). State comes from Claude Code's
own `~/.claude/sessions/<pid>.json` on the host (busy / idle / waiting, and what it
waits for), falling back to the pane title and screen. Those needing you are
pinned in **★ Needs you** at the top; folders show how many wait.
**Views** are named session sets with their own layout; switching views detaches
the old view's tmux clients and attaches the new one's (a session may sit in
several views). `+` makes an empty view; right-click deletes one. `cockpit down` hides the bar;
`cockpit up --classic` forces the pane version below (used automatically on
builds without the feed API).

Classic-mode tree keys: `⏎` put the session in the ▶ slot and focus it, click = put, `1-4` pick
the slot, `l`/`L` cycle layouts, `/` filter, `space` fold, `?` help.

State (layout, slot→session, open folders) is saved in
`~/.config/cmux-cockpit/<host>/<tab>.json` on every change. A dropped link
reconnects on its own (one shared SSH ControlMaster, ~15s dead-link detection);
after a cmux restart run `cockpit up` and it rebuilds from the file.

Cost: ~20 MB RSS and ~0% CPU per pane locally. Remotely the token counter reads
only bytes appended since the last scan; `ccusage` (≈50 CPU-s) runs niced at
most every 30 min, only for the $ figure.

Env: `COCKPIT_HOST`, `COCKPIT_TREE_SCRIPT`, `COCKPIT_CMUX` (cmux CLI path).
**Docs mode**: the header's two buttons switch the sidebar between tmux sessions and
Docs (pages your agents published, from the host's als index). A shortcut can switch
too, with a `sidebarEmit` action in the global cmux.json:

```jsonc
"actions": {
  "cockpit.toggleDocs": { "type": "sidebarEmit", "feed": "cockpit", "value": "mode:toggle",
                          "focusSidebar": true, "shortcut": "cmd+shift+j", "palette": true }
}
```

**Cycling panes**: the `cycle:next` / `cycle:prev` feed values focus the next or previous
pane (wrapping), and a zoomed pane hands its zoom to that one, e.g. bound as
`"cockpit.nextPane": { "type": "sidebarEmit", "feed": "cockpit", "value": "cycle:next", "shortcut": "ctrl+opt+tab" }`
(`ctrl+tab` is taken by cmux's next tab).

Opt-in: `COCKPIT_NOTIFY=1` (macOS reminders), `COCKPIT_NEEDS_YOU=1` (the pinned ★ Needs you
folder). The VIEWS section is hidden unless `SHOW_VIEWS` is set in `sidebars/cockpit.js`.

## Scripting the host: run, wait, events, capture, send

Agents and scripts can start sessions on the host and block on them instead of
sleeping and reading screens. From the Mac these go over ssh (`--host H` anywhere);
on the host the same commands are `~/.local/bin/cockpit ...`.

```sh
cockpit run --name t1 --cwd ~/src/api -- make test   # new tmux session; prints {"session": "t1", "seq": N}
cockpit wait t1 --timeout 600                        # exit status: done 0, waiting 2, gone 3, timeout 124,
                                                     #   or the command's own code once it exits
cockpit run --name fix -- claude "fix the failing test"
cockpit wait fix                                     # returns when Claude finishes or needs you
cockpit capture fix --lines 200                      # screen plus 200 lines of scrollback
cockpit send fix "yes" --enter && cockpit wait fix --new   # --new: ignore the state from before the send
cockpit events --follow [--session fix] [--since SEQ]      # JSON lines: session, from, to, why, code, seq
```

`--until done|waiting|exit` narrows what ends a wait (default: done or waiting).
A host-side daemon (`eventd`, one per host, detached from any ssh link) polls tmux
every 2s, using the same agent detection as the sidebar, and appends state changes
to `~/.cache/cmux-cockpit/events.jsonl`. `state.json` next to it is the current
snapshot. Any of these commands, or `cockpit up`, starts the daemon when it isn't
running, and restarts it when a newer cockpit has rewritten
`~/.cache/cmux-cockpit/cockpit-host.py`. `~/.local/bin/cockpit` is only written
when nothing else owns that name.
