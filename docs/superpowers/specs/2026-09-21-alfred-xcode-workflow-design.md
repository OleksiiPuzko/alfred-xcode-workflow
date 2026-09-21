# Alfred Xcode Workflow — Design

Date: 2026-09-21
Status: approved design, pending implementation plan

## Purpose

Two Alfred keywords for Xcode developers:

- `xcl` — browse and delete Xcode's regenerable caches.
- `xq` — quit Xcode and the helper processes it leaves behind.

The two are one tool, not two scripts: cleaning DerivedData while Xcode holds
it open corrupts the index, so `xcl` knows how to quit Xcode first.

Published on GitHub for other developers.

## Decisions

| Decision | Choice |
|---|---|
| `xcl` interaction | Browsable list of targets; nothing deleted until a row is chosen |
| Delete method | `rm -rf`, immediate — except Archives |
| Archives | Own row, moved to Trash, excluded from "Clean everything" |
| Running Xcode | Rows offer "Quit Xcode & clean"; one keystroke does both in order |
| Row subtitles | Instant folder counts, never disk-walk sizes |
| Language | bash/zsh, no compiled binary, no runtime dependencies |
| Audience | Public GitHub release |

Sizes are deliberately absent. `du` over a 63 GB DerivedData tree takes many
seconds cold; a script filter must render instantly. Folder counts come from a
single directory listing and cost nothing.

## Architecture

### The repo is the workflow

The repo is symlinked into Alfred's workflow directory:

```
~/Library/Application Support/Alfred/Alfred.alfredpreferences/workflows/user.workflow.XCODECLEAN
  -> ~/GitHub/alfred-xcode-workflow
```

Alfred follows symlinked workflow directories. Editing a script in the repo
changes the installed workflow immediately — no copy step, no drift between the
committed version and the running one. `make link` / `make unlink` manage it.

Every script is referenced from `info.plist` as an **External Script** (a file
path), never pasted inline. Scripts stay diffable, and each one runs standalone
from a terminal for testing. `info.plist` is XML, so it commits and merges.

### Layout

```
info.plist              Alfred graph
icons/                  one PNG per row + workflow icon
scripts/
  lib/common.sh         path table, JSON emit, safe_rm, trash
  xcl-filter.sh         script filter -> Alfred JSON
  xcl-run.sh            performs one target's delete
  xq.sh                 quit logic; also invoked by xcl-run
tests/
  run.sh                plain-bash runner, no dependencies
  fixtures/             fake home trees
Makefile                link unlink test lint package
README.md
.github/workflows/      ci.yml, release.yml
```

### Alfred graph

```
[Script Filter: xcl] --> [Run Script: xcl-run.sh] --> [Post Notification]
[Keyword: xq]        --> [Run Script: xq.sh]      --> [Post Notification]
```

`xcl` sets `alfredfiltersresults` so Alfred does the substring matching; the
script emits the full list every time and stays stateless.

## `xcl`

### Target table

`id` is the `arg` passed to `xcl-run.sh`. A row renders only if its path exists,
so the list describes the machine it is running on.

| id | Label | Path | In "Clean everything" | Method |
|---|---|---|---|---|
| `derived-data` | DerivedData | `~/Library/Developer/Xcode/DerivedData` | yes | rm |
| `previews` | Previews cache | `~/Library/Developer/Xcode/UserData/Previews` | yes | rm |
| `xcode-caches` | Xcode app caches | `~/Library/Caches/com.apple.dt.Xcode` | yes | rm |
| `ios-devicesupport` | iOS DeviceSupport | `~/Library/Developer/Xcode/iOS DeviceSupport` | yes | rm |
| `watchos-devicesupport` | watchOS DeviceSupport | `~/Library/Developer/Xcode/watchOS DeviceSupport` | yes | rm |
| `tvos-devicesupport` | tvOS DeviceSupport | `~/Library/Developer/Xcode/tvOS DeviceSupport` | yes | rm |
| `spm-cache` | SPM cache | `~/Library/Caches/org.swift.swiftpm` | yes | rm |
| `spm-home-cache` | SPM local cache | `~/.swiftpm/cache` | yes | rm |
| `cocoapods` | CocoaPods cache | `~/Library/Caches/CocoaPods` | yes | rm |
| `carthage` | Carthage cache | `~/Library/Caches/org.carthage.CarthageKit` | yes | rm |
| `simulator-caches` | Simulator caches | `~/Library/Developer/CoreSimulator/Caches` | yes | rm |
| `simulator-unavailable` | Unavailable simulators | (`simctl`) | yes | `simctl delete unavailable` |
| `archives` | Archives | `~/Library/Developer/Xcode/Archives` | **no** | Trash |

`~/.swiftpm/cache` is scoped deliberately: `~/.swiftpm` also holds user
configuration (registry mirrors, toolsets) that is not regenerable.

`~/Library/Developer/CoreSimulator/Devices` is never touched. Deleting a
simulator device destroys installed apps and their data; that is not cache
cleanup. Only devices whose runtime no longer exists are removed, via
`simctl delete unavailable`.

### Subtitles

Counts come from one directory listing each — no recursion, no `du`.

| Target | Subtitle |
|---|---|
| `derived-data` | `N project folders` (excluding `ModuleCache.noindex`) |
| `*-devicesupport` | `N device builds` |
| `archives` | `N archives · moves to Trash` |
| `simulator-unavailable` | `removes devices from deleted runtimes` (static — `simctl` costs a process spawn) |
| others | `N entries`, or the path when the count is uninformative |

### Rendering

```
🧹 Clean everything          7 targets · Xcode is running
📦 DerivedData               23 project folders
📱 iOS DeviceSupport         11 device builds
📚 SPM cache                 5 entries
🗄  Archives            ⚠︎ dSYMs · 8 archives · moves to Trash
```

When `pgrep -x Xcode` matches, the `derived-data` and "Clean everything" rows
retitle to **"Quit Xcode & clean"** and `xcl-run.sh` invokes `xq.sh` before
deleting. This is the only coupling between the two commands, and it is what
makes them feel like one tool.

Archives carries a `⚠︎ dSYMs` warning: Archives hold the debug symbols for
shipped builds, so without them crash reports from released apps cannot be
symbolicated, and nothing regenerates them.

### Failure rendering

`xcl-filter.sh` must never emit malformed JSON. Any error is caught and emitted
as a single non-actionable row (`"valid": false`) carrying the message, so
Alfred shows the problem instead of an empty list.

## `xq`

A plain keyword with no list — the value of a two-character command is that it
is instant.

Enter:

1. `osascript -e 'tell application "Xcode" to quit'` so Xcode saves window state.
2. Poll every 0.25s for up to 5s.
3. Still alive: `SIGTERM`, poll 2s.
4. Still alive: `SIGKILL`.
5. Once Xcode is gone, `pkill -x` the orphans: `SourceKitService`,
   `swift-frontend`, `XCBBuildService`, `IBAgent`, `SKAgent`, `XCPreviewAgent`.

Reaping the helpers is the actual fix when Xcode is idle but eating a core.

⌥Enter skips straight to `SIGKILL`.

Simulator.app and `xcodebuild` are left alone — a running `xcodebuild` may be
someone's build or CI job, not a stray.

Notification reports what happened: `Quit Xcode + 4 helpers`, or
`Xcode wasn't running` when there was nothing to do.

## Safety

This program runs `rm -rf` on paths assembled from variables, so every delete
goes through one chokepoint, `safe_rm`, which aborts unless the path:

- is non-empty and not `/`;
- resolves — with symlinks followed — to a location strictly inside `$HOME`;
- is not `$HOME`, `$HOME/Library`, or `$HOME/Library/Developer` itself;
- appears in the hardcoded allowlist of paths in the target table.

All scripts run under `set -euo pipefail`, so an unset variable aborts rather
than expanding to nothing.

`DRY_RUN=1` prints every delete instead of performing it.

### Trash

Archives are moved with `mv` into `~/.Trash`, with a timestamp suffix on name
collision. The alternative — asking Finder to delete via AppleScript, which
preserves Put Back — triggers a macOS automation permission prompt from Alfred
that would confuse anyone installing this from GitHub. Recoverability is kept;
Put Back is given up.

## Testing

`tests/run.sh` is plain bash: no bats, no Homebrew, so anyone who clones the
repo can run it.

Every path resolves through `$XCODE_CLEAN_HOME`, defaulting to `$HOME`. Tests
build a fixture home, run the real scripts against it, and assert what survived.

Coverage:

- each target resolves to the expected path;
- the filter omits absent targets and includes present ones;
- filter output is valid JSON (`plutil -lint` or `python3 -m json.tool`);
- Archives is absent from "Clean everything";
- `safe_rm` rejects `/`, `$HOME`, `$HOME/Library`, the empty string, an unset
  variable, a path outside the allowlist, and a symlink pointing outside `$HOME`;
- `DRY_RUN=1` deletes nothing;
- `xq` escalation reaches each stage, using a stub process.

`make lint` runs `shellcheck` when installed and skips cleanly when not.

## Publishing

`make package` zips the runtime files (`info.plist`, `scripts/`, `icons/`) into
`Xcode-Cleanup.alfredworkflow`. Build products and the repo's own dev files are
excluded.

`.github/workflows/ci.yml` runs the tests and shellcheck on push and PR.
`.github/workflows/release.yml` builds the artifact on tag push and attaches it
to the GitHub release, so the README install step is "download, double-click."

Pure bash means no binary, no architecture matrix, no toolchain assumptions on
the installing machine.

The README covers: what the two keywords do, what each target is and what it
costs to lose, the Archives warning, install, and `DRY_RUN`.

## Out of scope

Project fuzzy-open, build/test triggering, simulator booting and deep links,
docs lookup, and deleting working simulator devices. Possible later; not v1.
