# v5 data feeds

All four feeds are hidden Items with `property bool active`; they poll only while the deck
sets active true. Outputs are read-only properties shaped as listed below.

## LinkFeed.link + feeds/maclink.sh
- Source: `tailscale status` picks the macOS peer (`marcels-macbook-pro`), then
  `tailscale ping --c 1 --timeout 2s <peer>` for RTT and route. Mac body from ONE
  `ssh -o BatchMode=yes -o ConnectTimeout=3 mac 'pmset -g batt; sysctl -n vm.loadavg;
  sysctl -n kern.boottime; pmset -g therm'`, cached 10 s in `${XDG_RUNTIME_DIR:-/tmp}/nexuslink-v5/`.
  `mac.thermal` is "nominal" or "throttled" (CPU_Speed_Limit below 100), null when unread.
- Kanban: second ssh, cached 30 s in `<cache>/maclink-kanban.json`:
  `hermes kanban list --json` on the Mac, counted by top-level status on the Mac (sed),
  so only `{"running","ready","blocked"}` crosses the wire. Read-only. `mac.kanban` is null
  when the board is unreadable.
- Cache guard: mtime check plus `flock -w 5` on maclink-ssh.lock; `timeout 12` on ssh.
- `maclink.sh mem` (card t_9a46cf68): the MAC popup's poller. Same ONE ssh, same cache
  (`MACLINK_MAC_TTL`, 2 s), no tailscale ping, no kanban read; prints
  `{ts, mem:{totalB,usedB,freeB,pageBytes}, disk:{mount,totalB,usedB,freeB}}`. Memory on the
  Mac is `used = total - (free + inactive + speculative) pages`; that formula lives in the
  awk and nowhere else. `maclink.sh --parse` reads raw remote text on stdin and is what
  `verify/test_maclink_parse.sh` drives (no ssh needed).
- Disk total: df's total column on APFS is the container, not the volume, so the popup shows
  `used / (used + free)` (MacExpanded.diskTotalB) instead of that column.
- Ring: last 60 RTT samples in `<cache>/maclink-rtt` (`epoch rtt`, one per 12 s poll);
  median/min/max/last computed per run. tunnel down + null RTT when ping fails; mac fields null when ssh fails.
- Interval: deck-visible Timer 12 s, `triggeredOnStart`, skipped while a run is in flight.
- Cost: ~0.1 s CPU per run, one ssh per 10 s, ping 2 s worst case. No new poller in QML.
- Reuse: v4's `stats` map has no Mac link or battery keys, so this is the only source;
  the script mirrors the v4 fixture shape (fixtures/link.json).
- Known: `tailscale ping mac` fails (alias is ssh-only), hence the status lookup.

## AgentsFeed.agents + feeds/agentsboth.sh (two boards)
- Source: `feeds/agentsboth.sh`, ONE JSON line per run. Local board via one
  `sqlite3 -cmd "PRAGMA query_only=1"` read of `$AGENTS_LINUX_DB`, else
  `~/.hermes/kanban/boards/vari8/kanban.db`, else `~/.hermes/kanban.db`.
- Mac board: ONE `ssh -T -o BatchMode=yes -o ConnectTimeout=4 mac bash -s` attempt per
  refresh, same query over stdin (no quoting round trip), cached 30 s in
  `<cache>/agentsboth-mac.json`, `flock -w 5` on agentsboth-ssh.lock, `timeout 12` around
  ssh. A failed attempt writes no cache, so the next caller retries instead of remembering
  the failure; the feed's 30 s Timer is what bounds the retries. flock is Linux-only, so a
  macOS test box runs unlocked. No row, table or index is written on either host:
  `PRAGMA query_only=1` makes a write fail, and it is used instead of `-readonly` because
  `-readonly` returns CANTOPEN 1 time in 5 while a writer checkpoints a WAL board (measured
  on this Mac, 2026-10-24). A read still creates `-wal`/`-shm` beside a cold WAL board, as
  any SQLite reader does. One retry on the local read for the same CANTOPEN reason.
- Cache trust: a cache that does not parse is not data. It forces a refresh and is reported
  as `ok:false` with zero counts rather than served as a fresh zero.
- Shape: `{fetchedAt, blockedWindowDays, byHost:{linux:{ok,reason,fetchedAt,running,ready,
  blocked,waiting,lastEventTs}, mac:{...}}}`. `feeds/AgentsBoth.js` turns it into
  `agents.{status,running,ready,blocked,waiting,byHost,hosts}` where every host carries
  `state` fresh/stale/error and `ageS`. status is the worst host; the sums include a dead
  host's last good counts, so a 30 s ssh loss does not delete the Mac's running work.
- Blocked window: a blocked card counts only when touched in the last `AGENTS_BLOCKED_DAYS`
  (7), where touched = newest `task_events` row for the card, else `created_at`.
- Interval: ONE Timer, 30 s while shown. Game mode pause_heavy keeps a slow 15 min beat
  (`paused` input, 900000 ms) instead of stopping, so the number is current on exit.
- Cost: 30 to 40 ms wall, 20 to 30 ms CPU per refresh (two process spawns, one of which is
  the cached ssh check). No ssh inside the 30 s window.
- Measured here 2026-10-24 13:20 CEST on the Mac board (`~/.hermes/kanban.db`): running 4,
  ready 1, blocked 15 (15 of 15 inside the window), waiting 12. The Linux board was not
  reachable from the Mac (sshd closed on omarchylink), so its numbers stay unverified here;
  the window and the dead-host path are proven by `agentsboth.sh --self-check` (a fixture
  board with 1 recent and 3 old blocked cards, plus an unreachable far side).

## StorageFeed.disks
- Source: `df -PT -B1 -x tmpfs -x devtmpfs -x efivarfs -x squashfs -x overlay`.
- One run on activation, then every 60 s while active. Command runs once per activation
  (Timer `triggeredOnStart`), not per widget.
- Dedupe by device: btrfs subvolumes (/var/log, /home, /var/cache/pacman/pkg) collapse to
  ROOT; /boot skipped. Label = ROOT for /, else upper-cased mount basename.
- Cost: under 10 ms, no state written.
- Reuse: v4 displays disk via its own probe keys, not through a feed; no `stats` key was
  suitable (no per-disk fs/mount shape), so df is parsed directly.
- Live: ROOT btrfs 48%, T7 exfat 82%, 82CC5F65CC5F5311 ntfs3 72%, DATA ntfs3 1%.

## LocalAiFeed.localAi
- Source: FileView (`watchChanges: true`, atomicWrites) on
  `/run/user/1000/chief/metrics.json`. No timer at all.
- Keys mapped: `model` -> model/active, `vram_used_mib` -> vramGb and sizeGb (GB,
  one decimal; model file size is not published by the poller), `tokens_per_s` -> tokS,
  `queue` > 0 -> activity 1 else min(1, tokS/40).
- File absent (today it is, chief-overlay service disabled): present false, active false,
  zeros, the widget shows "idle". onLoadFailed resets to that state.
- Cost: zero when absent; one inotify watch when the poller starts writing.

## FindFeed (query, filter, results, busy, note)
- 120 ms single-shot Timer restarted on every query edit or filter change; spawns
  `Process { command: ["yuri","search", query.trim(), "-n","8","--json"] }` (argv, no shell).
- Stale runs: monotonic `_seq` compared in `onStreamFinished`, plus `proc.running = false`
  before a new start. `busy` true from spawn to finish.
- Parsed shape: yuri returns `{title, path, kind, score, line, snippet}`; kind is recomputed
  from the extension (md, code, doc, pdf, image, else file).
- Empty query: results [], no process. filter "downloads": results [], note
  "Downloads is not indexed yet", debounce stopped.
- Cost: one yuri process per typing pause, ~40 ms; nothing while idle.
- Reuse: no v4 feed existed; `yuri search "hud" -n 8 --json` produced the shape above.

## Measured (offscreen quickshell run, feeds/ loaded together)
- LINK: tunnel active, route direct, rtt last 4 ms, median 9, samples 5 deep, mac batt
  100 charged, load [8.88,12.59,16.4], up_min 19034.
- DISKS: 4 rows as listed above. LOCAL: present false (no metrics.json). FIND: 8 md hits.
- Downloads path and localAi present path exercised in a second scene (values above).
