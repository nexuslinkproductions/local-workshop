# FILEOPS - safe file operations for the v5 explorer

The explorer becomes a file manager with these pieces. Everything here runs
from the HUD plugin tree, no external tool and no new dependency.

| File | Role |
|---|---|
| `v5/live/FileOps.qml` | QML object, no UI: queue, clipboard, JSON parsing, history |
| `v5/live/feeds/FileOpsShell.qml` | the Quickshell `Process` runner, nice 10 |
| `v5/live/feeds/fileops.sh` | all real work: copy, move, rename, mkdir, trash, undo |
| `v5/verify/tst_fileops.qml` | QML tests (queue, argv, clipboard), fake runner |
| `v5/verify/test_fileops.sh` | behavioural tests against a real temp tree |

The shell script is the only thing that touches files. The QML never calls
`rm`, `mv` or `cp` itself, so the safety rules hold for every caller, including
a future context menu, drag and drop, or a keyboard path.

## QML API

```qml
FileOps {
    id: ops
    runner: FileOpsShell {}        // required, otherwise every op fails loudly
}

ops.copy(urls, destDir)            // urls: file:// URLs or absolute paths
ops.move(urls, destDir)
ops.rename(url, newName)
ops.mkdir(dir, name)
ops.trash(urls)
ops.undo()

ops.copyToClipboard(urls)          // clipboard.mode becomes "copy"
ops.cut(urls)                      // clipboard.mode becomes "cut"
ops.paste(destDir)                 // cut pastes with move and clears the clipboard
ops.trashNeedsConfirm(urls)        // true above 10 items, the caller asks first

ops.busy                           // one op at a time, queue drains itself
ops.lastResult                     // {op, ok, code, error, results, ts}
ops.history                        // last 5 results, newest first
ops.clipboard                      // {mode: "cut"|"copy"|"", paths: [...]}
ops.done(op, results)              // results: one object per item
ops.failed(op, error)              // first item error, or "exit N"
```

`done` and `failed` are mutually exclusive per op: the script exits 1 when any
item failed, and the per-item rows in `results` carry the details either way. A
partial success reports `failed` and still lists the items that landed.

Wire-up points for the explorer (context menu, Ctrl+C/X/V, F2, Delete, Ctrl+Z,
the confirm dot-prompt) are listed in a comment block at the top of
`FileOps.qml`. Nothing is wired into `FileExplorer.qml` yet.

## Shell API

```
fileops.sh [--dry-run] copy   SRC... DEST_DIR
fileops.sh [--dry-run] move   SRC... DEST_DIR
fileops.sh [--dry-run] rename SRC NEWNAME
fileops.sh [--dry-run] mkdir  DIR NAME
fileops.sh [--dry-run] trash  SRC...
fileops.sh undo
```

One JSON object per line, one per item:

```json
{"op":"copy","src":"/home/u/a.txt","dest":"/home/u/b/a.txt","ok":true,"error":null}
```

Exit 0 when every item succeeded, 1 when any failed. `--dry-run` validates the
whole request and prints the plan, including the collision name it would pick,
without touching a file and without writing the journal.

`FILEOPS_PROTECT_EXTRA` adds protected trees (colon separated) for tests.

## Safety rules, enforced in the script

1. **Allowed roots only.** Sources and destinations must sit under `$HOME` or
   `/run/media/$USER`. Anything else is refused.
2. **Protected sources.** Refused outright: `$HOME` itself, any top-level
   directory of `$HOME`, `~/NEXUS_AI_CENTER`, `~/.hermes`, `~/.ssh`,
   `~/.config`, and any directory named `01_CREDENTIALS`. The same rule applies
   to a destination directory, so nothing is written into those trees either.
   One deliberate carve-out: `~/.hermes/cache/scratch` is the disposable test
   zone and is not protected, which is what the test suite runs in.
3. **No overwrite.** An existing destination gets ` (copy 1)`, ` (copy 2)` and
   so on. `cp` and `mv` never replace an existing file.
4. **No directory into itself.** `move` and `copy` refuse when the destination
   resolves inside the source.
5. **Trash, never delete.** `trash` uses `gio trash`, so items land in the
   freedesktop trash and can be restored from Nautilus or by `undo`. The script
   contains no `rm`.
6. **Copy is faithful.** `cp -a --reflink=auto`: mtime, mode, ownership and
   symlinks (kept as links) survive; reflinks are used when the filesystem
   supports them and silently fall back otherwise.
7. **Move is non-clobbering.** `mv -n`, and the result is verified by checking
   the source is gone before it is reported as ok.
8. **Journal.** `~/.local/state/nexuslink/fileops-journal.jsonl`, append only,
   last 200 entries kept. Failed ops are not journaled.

## Undo

`undo` reverses the newest journal entry that has not been reversed yet, so
repeated calls walk back through history.

| Op | Reverse |
|---|---|
| copy | trashes the copy that was created |
| mkdir | trashes the created directory |
| move, rename | moves the item back to its original path |
| trash | restores from the freedesktop trash via `gio` |

Known limits, all deliberate:

- **One entry per call.** `undo` after a 20-item trash restores all 20 in one
  call, but five separate ops need five calls.
- **No rollback inside an entry.** If one item fails to reverse, the others stay
  reversed and the line reports the failure.
- **Undo of a copy trashes the copy** rather than deleting it, so a wrong undo
  is itself recoverable from the trash.
- **Occupied original path.** A move or rename cannot be reversed if something
  new now sits at the original path. The line says so and nothing is clobbered.
- **Trash restore needs the trashinfo.** Restoring works for the home trash
  (`gio trash --restore` on a `trash:///` URI) and for mount-level
  `.Trash-<uid>` directories under `/run/media`, which are moved back directly.
  A trash emptied by another program cannot be restored.
- **Journal is finite.** Only the last 200 entries exist, so undo cannot reach
  further back than that.
- **Items are matched on `{...}` objects.** A file name containing a literal
  `{` or `}` in a journal entry will confuse undo of that entry. Journaled by
  design, not guarded.

## Tests

```bash
bash v5/verify/test_fileops.sh          # 50 checks, real tree, real trash
cd v5/verify && DISPLAY=:0 QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=rhi \
  QSG_RHI_BACKEND=opengl flock /tmp/hudlive-render.lock nice -n 19 ionice -c3 \
  /usr/lib/qt6/bin/qmltestrunner -maxwarnings 0 -input tst_fileops.qml
```

The shell suite builds its tree under `~/.hermes/cache/scratch/fileops-test/`,
points `HOME`, `XDG_STATE_HOME` and `XDG_DATA_HOME` into it, and removes it on
exit. The protected-path checks use `--dry-run` against the real `$HOME`, so
they prove the guard without touching anything. The cross-filesystem move runs
only when a writable second filesystem exists under `/run/media/$USER`, in a
directory the suite creates and removes, and is skipped with a printed reason
otherwise.
