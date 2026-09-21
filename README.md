# Xcode Cleanup for Alfred

Two keywords for Xcode developers.

## `xcl` — clean Xcode caches

Shows every Xcode cache present on your Mac, with an instant count of what is
inside it. Pick one row, or "Clean everything".

| Target | What you lose |
|---|---|
| DerivedData | Build products and the index. Next build is a full one. |
| Previews cache | SwiftUI preview state. Rebuilds on demand. |
| Xcode app caches | Xcode's own scratch data. Regenerates. |
| iOS / watchOS / tvOS DeviceSupport | Symbol dumps per OS build. Regenerates on next device connect — that first connect is slow. |
| SPM caches | Downloaded packages. Next resolve re-downloads them. |
| CocoaPods / Carthage caches | Same — re-downloaded on next install. |
| Simulator caches | Simulator scratch data. |
| Unavailable simulators | Devices whose runtime is no longer installed. |
| **Archives** | **dSYMs for shipped builds. Crash reports from released apps can no longer be symbolicated, and nothing regenerates these.** |

Archives are never included in "Clean everything", and are moved to the Trash
rather than deleted. Everything else is removed outright — reclaiming the space
immediately is the point.

Your working simulators are never touched. Only unavailable simulators (those
whose runtime was deleted) are removed, via `simctl delete unavailable`.
Deleting a simulator device destroys the apps and data installed on it, which
is not cache cleanup.

If Xcode is running, the DerivedData and "Clean everything" rows become
**"Quit Xcode & clean"** — deleting DerivedData underneath a running Xcode
corrupts its index. The summary line for those rows ends with `(Xcode quit)`
when a quit actually happened.

If a target can't be safely cleaned — for example DerivedData relocated onto
another volume via a symlink, which resolves outside your home directory and
is refused (see below) — that one target is reported as failed and the run
exits non-zero. It does not abort the rest of "Clean everything"; every other
target still gets cleaned.

## `xq` — quit Xcode

Asks Xcode to quit politely, escalates to `TERM` then `KILL` if it hangs, then
reaps the helper processes Xcode leaves behind: `SourceKitService`,
`swift-frontend`, `XCBBuildService`, `IBAgent`, `SKAgent`, `XCPreviewAgent`.
That last part is the actual fix when Xcode is idle but eating a core.

`⌥⏎` skips the polite request and force-kills immediately.

`xcodebuild` and Simulator.app are left alone — a running `xcodebuild` may be
your build or a CI job, not a stray.

## Install

Download `Xcode-Cleanup.alfredworkflow` from
[Releases](https://github.com/start/alfred-xcode-workflow/releases) and
double-click it. Requires Alfred 5 with the Powerpack.

## Development

```bash
make link      # symlink this repo into Alfred as a live workflow
make test      # run the test suite (plain bash, no dependencies)
make lint      # shellcheck, if installed
make icon      # regenerate icon.png
make package   # build build/Xcode-Cleanup.alfredworkflow
make unlink    # remove the Alfred symlink
```

To see what a clean would do without deleting anything:

```bash
DRY_RUN=1 ./scripts/xcl-run.sh all
```

`DRY_RUN` deletes nothing and never quits Xcode, even if Xcode is running and
even for the rows that would normally quit it first. Each action it would
have taken is logged to stderr as `DRY_RUN: ...`; the one-line summary on
stdout is prefixed `DRY_RUN:` too, so scripts consuming stdout still see
exactly one line. A dry run still exits non-zero for a target that would be
refused — the refusal check below runs regardless of `DRY_RUN`, only the
delete itself is skipped.

Every delete passes through `safe_rm` in `scripts/lib/common.sh`, which refuses
any path that is not one of the known targets, resolves symlinks before
deciding, and protects `/`, `$HOME`, `~/Library` and `~/Library/Developer`. If
you have relocated DerivedData to another volume via a symlink, the workflow
will refuse to clean it — by design.

## License

MIT.
