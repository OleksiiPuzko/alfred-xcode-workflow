# Xcode Cleanup for Alfred

Two keywords for Xcode developers.

## `xcl` — clean Xcode caches

Shows every Xcode cache present on your Mac, with an instant count of what is
inside it. Pick one row, or "Clean everything".

| Target | What you lose |
|---|---|
| DerivedData | Build products and the index. Next build is a full one. |
| DerivedData orphans | Nothing in use: folders whose project no longer exists, and folders without an `info.plist` older than a day (leftovers of temporary copies). Live projects keep their builds. |
| Compilation caches | `CompilationCache.noindex` and `ModuleCache.noindex`, shared by every project and never trimmed by Xcode. The next build of each project is slower. Quits Xcode first, like DerivedData. |
| Previews cache | SwiftUI preview state. Rebuilds on demand. |
| Xcode app caches | Xcode's own scratch data. Regenerates. |
| iOS / watchOS / tvOS DeviceSupport | Symbol dumps per OS build. Regenerates on next device connect — that first connect is slow. |
| Old DeviceSupport builds | Every build except the newest per device (`iPhone17,1 27.0` goes when `iPhone17,1 27.2.1` is there). |
| SPM caches | Downloaded packages. Next resolve re-downloads them. |
| CocoaPods / Carthage caches | Same — re-downloaded on next install. |
| Simulator caches | Simulator scratch data. |
| Unavailable simulators | Devices whose runtime is no longer installed. |
| XcodeBuildMCP | The build folders and logs the XcodeBuildMCP agent server keeps apart from Xcode's. Regenerates. |
| **Archives** | **dSYMs for shipped builds. Crash reports from released apps can no longer be symbolicated, and nothing regenerates these.** |

The orphans, compilation caches and old DeviceSupport rows clean part of a
target that "Clean everything" already removes whole, so they are not in it;
they show only when there is something to clean. A target that is a link to
another target (SwiftPM's own `~/.swiftpm/cache` → `~/Library/Caches/org.swift.swiftpm`)
is listed once.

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

**These rows never force-quit Xcode.** They ask it to quit the way ⌘Q does,
wait about five seconds, and if Xcode is still there — because it put up a
"Do you want to save the changes?" sheet, or because you denied the
Automation prompt — the run stops, reports `Xcode wouldn't quit - nothing
cleaned` and exits non-zero. Nothing is deleted. Save your work, quit Xcode,
and run `xcl` again; the caches are still there.

This is deliberately *not* what the standalone `xq` command does — see below.

If a target can't be safely cleaned — for example DerivedData relocated via a
symlink, which is refused (see below) — that one target is reported as failed
and the run exits non-zero. It does not abort the rest of "Clean everything";
every other target still gets cleaned.

## `xq` — quit Xcode

Asks Xcode to quit politely, escalates to `TERM` then `KILL` if it hangs, then
reaps the helper processes Xcode leaves behind: `SourceKitService`,
`swift-frontend`, `XCBBuildService`, `IBAgent`, `SKAgent`, `XCPreviewAgent`.
That last part is the actual fix when Xcode is idle but eating a core.

> **`xq` will force-kill Xcode, and unsaved work will be lost.** The full
> sequence is: ask politely, wait 5 seconds, `SIGTERM`, wait 2 seconds,
> `SIGKILL` — so roughly seven seconds after you press Enter, Xcode dies
> whether or not it was ready. Neither signal runs Xcode's
> `applicationShouldTerminate`, so neither one offers to save. In particular,
> a modal "Do you want to save the changes?" sheet — which the polite quit
> itself raises — looks exactly like a hang, and Xcode gets killed with the
> sheet still up. `xq` is a force-quit command; use it when Xcode is wedged,
> not as a general way to close it.
>
> The `xcl` quit rows behave differently on purpose: they ask, and give up.
> See [`xcl`](#xcl--clean-xcode-caches) above.

The **first run prompts for Automation access** ("Alfred wants to control
Xcode"). Approve it, or the polite quit can never work and `xq` will always
reach the `SIGTERM`/`SIGKILL` stage — and the `xcl` quit rows will always
refuse to clean. If you missed the prompt, grant it under System Settings →
Privacy & Security → Automation → Alfred.

`⌥⏎` skips the polite request and force-kills immediately.

`xcodebuild` itself is not signalled — a running `xcodebuild` may be your
build or a CI job, not a stray. Note that this spares the `xcodebuild`
process only: `swift-frontend` **is** in the reap list, so a compile driven
from a terminal `xcodebuild` can still lose its compiler processes. Don't run
`xq` mid-build. Simulator.app is left alone entirely.

## Install

Download `Xcode-Cleanup.alfredworkflow` from
[Releases](https://github.com/OleksiiPuzko/alfred-xcode-workflow/releases) and
double-click it. Requires Alfred 5 with the Powerpack.

## Development

```bash
make link      # symlink this repo into Alfred as a live workflow
make test      # run the test suite
make lint      # shellcheck, if installed
make icon      # regenerate icon.png
make package   # build build/Xcode-Cleanup.alfredworkflow
make unlink    # remove the Alfred symlink
```

The workflow itself has no runtime dependencies beyond stock macOS. The test
suite is plain bash — no bats, no Homebrew — but it does use `make`, `python3`
(JSON assertions), `plutil` (plist assertions) and `zip`/`unzip` (bundle
assertions), all of which ship with macOS and the Command Line Tools. `make
test` also builds `build/Xcode-Cleanup.alfredworkflow` as a side effect, since
it asserts over the packaged bundle. `make lint` additionally wants
`shellcheck`, and skips itself with a message if it is not installed.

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
deciding, and protects `/`, `$HOME`, `~/Library` and `~/Library/Developer`.

If you have relocated a cache by replacing it with a symlink, the workflow
refuses to clean it — by design, and in both directions: whether the link
points onto another volume or to somewhere else inside your home directory
(`~/Library/Developer/Xcode/DerivedData -> ~/Dev/DerivedData`). Deleting the
link would remove your relocation setup and leave the actual tree behind,
untouched and no longer reachable at the path Xcode looks at. Clean the real
directory yourself if you want the space back.

## Author

Created by [Oleksii Puzko](https://github.com/OleksiiPuzko).

## License

MIT. See [LICENSE](LICENSE).
