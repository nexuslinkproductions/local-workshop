# Game mode: pause the HUD while a fullscreen game runs

Branch `ws/v5-s10-gamemode`, base `ws/v5-s10` at `beba8cf`. Worktree on the Mac,
status 2026-10-24. Target from the card: HUD GPU about 0 to 1 percent and CPU
under 1 percent while a fullscreen client covers the output, full restore on
resume.

## What is in the branch

| File | Change |
|---|---|
| `nexuslink.hud/v5/gamemode/game_mode_watch.py` | new. Linux detector: watches the Hyprland event socket, writes the flag. `--self-check` runs a real socket round trip. |
| `nexuslink.hud/v5/kit/GameMode.qml` | new singleton. Parses the flag, one `paused` bool, fail-open on missing/stale/malformed. Pure QtQuick, no Quickshell. |
| `nexuslink.hud/v5/kit/qmldir` | one registration line. |
| `nexuslink.hud/v5/live/DeckV5.qml` | the one reader: `FileView` watch plus a 60 s staleness guard that runs only while paused. Feeds, Find idle guard, `openFind` and the host keyboard request now follow `live` (= shown and not paused). |
| `nexuslink.hud/v5/live/DeckView.qml` | `live` = shown and not paused gates the tick, the knot, the five widgets, FocusDim and CornerControls. Test handles: `knotSwarmItem`, `ticking`, `focusDimActive`. |
| `nexuslink.hud/v5/live/LauncherArc.qml` | `shown` input stops the 8 ms pointer follow; `trackPointer` will not start it while paused. |
| `nexuslink.hud/v5/live/Environment.qml` | `objectName: "envShader"` so the pause evidence can name the shader. No behaviour change. |
| `nexuslink.hud/v4/HudV4.qml` | imports `../v5/kit`; `PanelWindow.visible` is `!GameMode.paused` (surface unmapped, frame callbacks stop); `Environment.running` follows the same bool. |
| `nexuslink.hud/tokens/gauges.py` | while paused every gauge waits 900 s between fetches instead of its own ttl (a paused retry too), one refresh on resume, `gameMode` in the collector heartbeat. |
| `nexuslink.hud/tokens/test_gauges.py` | asserts the pause window and the fail-open cases. |
| `nexuslink.hud/v5/verify/tst_gamemode.qml` | new. 6 cases, 8 passes. |
| `nexuslink.hud/v5/verify/probe_gamemode.qml` | new. 6 s live / 6 s paused / 6 s live on one deck for frame, render and CPU numbers. |
| `tools/mac/probe-gamemode.sh` | new. Runs the probe with `QSG_RENDER_TIMING=1` and samples the process CPU in parallel. |
| `nexuslink.hud/v5/live/LauncherArc.qml`, `IconTile.qml` | `Easing.BezierCurve` to `Easing.BezierSpline` (7 sites). The old name does not exist in Qt 6.12: it logged `Unable to assign [undefined] to QQmlEasing::Type` on every load and left those ramps on the default ease. Named in the card, fixed here because it polluted the suite output. |

## The flag

    $HOME/.local/state/nexuslink/game_mode.json
    {"gaming": bool, "pause_heavy": bool, "since": iso|null, "updated_at": iso,
     "class": str}

Same path and same four contract fields as the fleet writer on `v5/f3-gamemode`
(that branch is not in this one, so this file plus the detector docstring are the
contract here); `class` is added for evidence. Atomic write, 0644.

A game is a fullscreen client, never the shell: `pause_heavy` is true only with
`fullscreen` 1..3 and a non-empty active class that is not on the skip list
(`nexuslink-hud`, `nexuslink-hud-v5`, `nexuslink-background`, `quickshell`,
`omarchy`, `waybar`).

`updated_at` is rewritten every 60 s while paused even with no event, so a long
quiet game does not look like a dead detector. A reader treats a flag older than
300 s as not paused, so a detector that dies mid game cannot pin the HUD dark.

## Numbers (Mac, Qt 6.12.0, cocoa, Metal RHI, nice 19, deck at 2560x1440)

`tools/mac/probe-gamemode.sh`, one process, one scene, three phases:

| phase | frames | fps | cpu % | deck tick |
|---|---|---|---|---|
| live, 6 s | 74 | 12.2 | 7.5 | 0 to 7.3 s |
| paused, 6 s | 0 | 0.0 | 0.6 | frozen at 7.3 s |
| live again, 6 s | 79 | 13.2 | 7.0 | 7.3 to 19.6 s |

`QSG_RENDER_TIMING` over the whole run: 169 rendered frames, 3.4 ms mean per
frame, 2.8 ms of it drawing. Frame count is Qt's own `frame rendered` line; the
CPU share is cumulative CPU time sampled every 0.25 s and bucketed by phase.

What this is and is not: the deck in a plain window, no compositor. It measures
the deck's own cost going to zero (0 frames rendered, CPU 7.5 to 0.6 percent). It
is not a GPU percentage: on macOS there is no per-process GPU counter without
root, and the real 5.2 percent B580 number needs the Linux box.

## Proof

| Gate | Result |
|---|---|
| `game_mode_watch.py --self-check` | 26 checks, 0 failed (real unix socket, real atomic writes, heartbeat, malformed stream, close-while-fullscreen) |
| `tst_gamemode.qml` | 8 passed, 0 failed, `-maxwarnings 0` |
| `test_gauges.py` | ok |
| `tst_input_clicks` | 9/9 |
| `tst_explorer` | 35/35 |
| `tst_crew_expanded` | 8/8 |
| `tst_launcher_hover` | 7/7 |
| `tst_launcher_magnify` | 11/11 (2 failed on the untouched tree; host frame timing) |
| `tst_launcher_symmetry` | 5/5 |
| `tst_fileops` | 16/16 |
| `tst_corner_controls` | 7 passed, 1 failed: `test_hover_microanimation`, same case that fails on the untouched tree at HEAD (offscreen frame timing, the harness header documents it) |
| `test_fileops.sh` | fails on this Mac only: the script reads the home dir with `getent`, which macOS does not have, so its scratch path comes out as `/.hermes/...`. Linux has `getent`. Untouched by this branch. |
| `tools/qml-lint.sh` on `v5/kit v5/live v4/HudV4.qml` | before 124 warnings / 40 files, after 123 / 41. IconTile 4 to 0 and LauncherArc 2 to 0 (the `BezierCurve` fix); DeckV5 12 to 14 and DeckView 1 to 3, which are three more instances of the `Quickshell` import class that only exists on this host (no Quickshell on macOS: `FileView` not found, `Quickshell.env` unqualified) plus one id-shadow warning that was renamed away. No new warning from any other file. |

`tst_easing_curves` named by the card does not exist on this branch or on
`ws/v5-s10`.

## Not proven here, needs the Linux box

1. Surface unmap and remap: `HudV4` `PanelWindow.visible` false is the change that
   stops Hyprland's frame callbacks. Quickshell is Wayland only, so it cannot be
   loaded on the Mac. Check `journalctl --user -b | rg 'nexuslink-hud'`, a frame
   counter in nvtop/radeontop, and the remap flash on the first game.
2. Resume inside 300 ms, no flash, state preserved (a Find overlay, an open Crew
   panel and a half-swept launcher hover are the three states to try).
3. `DeckV5`'s `FileView` watch: the QML half of the reader path is exercised by
   `tst_gamemode.qml` through `GameMode.apply`, the file watch itself needs
   Quickshell.
4. Real Hyprland events: `game_mode_watch.py` is proven against a synthetic
   socket. Watch the `class=` lines in its stderr on the first real game.
5. GPU percent. The 0 frames / 0.6 percent CPU above is the deck side only.
6. The gauges service has to be restarted to pick up the new collector code.

## Install on Linux (not done here)

    exec-once = python3 ~/.config/omarchy/plugins/nexuslink.hud/v5/gamemode/game_mode_watch.py

One line in the Hyprland config, no unit file: the process needs the compositor's
`HYPRLAND_INSTANCE_SIGNATURE`, which a user unit does not have. It reconnects on
its own if the socket closes, and it writes a not-paused flag at startup when the
socket is not there yet, so a stale `true` from the last session cannot survive a
reboot.

## Deliberate simplifications

- One global flag, no per-output field: every HUD output pauses while a fullscreen
  client owns one. The deck is on DP-2, which is where games run.
- `pause_heavy` follows the process/window, not the dictation toggle. Nothing here
  reads `ptt-toggle`.
- The Windows feed has no timer to stop (it is driven by Hyprland toplevel
  signals), so the card's "windows" item needed no code.
