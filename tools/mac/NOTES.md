# tools/mac: the v5 QML suites on macOS

Qt is the Homebrew `qt` formula (6.12.0). `qmltestrunner` lives in
`/opt/homebrew/opt/qt/bin`; `run-qml-tests.sh` puts it on PATH for the length of
a run and nothing else does.

    tools/mac/run-qml-tests.sh                 # every suite, table at the end
    tools/mac/run-qml-tests.sh tst_explorer    # one suite
    tools/mac/render-still.sh out.png [scene]  # one still, 2560x1440 by default

No Docker, no quickshell: quickshell is Wayland/X11 only and is never loaded.
Every suite here drives plain QtQuick with stubbed runners.

## Per suite environment, and why

The suites were written for a 60 Hz Linux box. The offscreen platform on macOS
has no vsync source, so Qt's basic render loop animates on a coarse timer:
measured 55 to 90 ms per frame here against 16.7 ms on Linux. Two consequences,
both handled in the tests rather than in shipped QML:

| Suite | platform / backend | why |
|---|---|---|
| tst_input_clicks | offscreen / software | pointer state, no look |
| tst_explorer | cocoa / software | 6 cases saw list layout a frame late offscreen (29/35); on cocoa 35/35, same as Linux. Maps real windows for the run |
| tst_crew_expanded | offscreen / software | feed + panel state only |
| tst_launcher_hover | offscreen / rhi (Metal) | scale ramp needs a GPU frame; software frames are too coarse |
| tst_launcher_magnify | offscreen / rhi (Metal) | sweep and hop need GPU frames (its header says so) |
| tst_launcher_symmetry | offscreen / software | numbers only |
| tst_fileops | offscreen / software | argv and json only |
| tst_corner_controls | offscreen / rhi (Metal) | hover micro-animation needs a GPU frame |

Frame-count seams added to the tests (no behaviour change in the QML that
ships): `waitFrames(n)` driven by an `FrameAnimation` counter in
tst_corner_controls, tst_launcher_magnify and tst_launcher_hover, `tryVerify`
instead of a fixed 120 ms in tst_input_clicks, and `StandardPaths` temp dir for
the explorer stills. tools/mac/shim/realpath emulates GNU `realpath -m`, which
`feeds/fileops.sh` calls and macOS lacks.

## What cannot run here

- `test_fileops.sh`, the shell half of FileOps: 29 of 48 cases pass. The rest
  need Linux tools. `gio trash` (freedesktop trash) does not exist on macOS:
  6 trash and undo-of-trash cases. GNU `stat -c` formats and `flock` are used
  by the copy/mtime/mode and collision cases: 5 more. The protected-path rule
  for `~/.config` subtrees assumes the XDG layout: 1. The unicode and path
  quoting cases build their fixtures through the same worker: 5. 1 skip is by
  design (no second filesystem under `/run/media`).
- Nothing is skipped because of quickshell. No suite in `v5/verify` imports it.
