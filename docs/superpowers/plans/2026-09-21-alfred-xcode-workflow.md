# Alfred Xcode Workflow Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Ship an Alfred 5 workflow with two keywords — `xcl` to browse and delete Xcode's regenerable caches, `xq` to quit Xcode and reap the helper processes it leaves behind.

**Architecture:** The git repo *is* the Alfred workflow directory, symlinked into Alfred's prefs. `info.plist` holds the Alfred graph and delegates to one-line inline bash that execs real script files in `scripts/`. All logic lives in `scripts/lib/common.sh` plus three entry points. Every destructive operation funnels through one validated chokepoint, `safe_rm`.

**Tech Stack:** bash (must run on macOS's stock bash 3.2), Alfred 5.8, no compiled binaries, no runtime dependencies, no Homebrew.

**Spec:** `docs/superpowers/specs/2026-09-21-alfred-xcode-workflow-design.md`

## Global Constraints

- **bash 3.2 compatible.** macOS ships bash 3.2 and Alfred runs `/bin/bash`. No associative arrays (`declare -A`), no `${var^^}`, no `readlink -f`, no `mapfile`.
- **No runtime dependencies.** Only tools present on a stock macOS install: `bash`, `mv`, `rm`, `mkdir`, `basename`, `dirname`, `date`, `pgrep`, `pkill`, `osascript`, `xcrun`, `plutil`.
- **`common.sh` never calls `set`.** A library that flips shell options on whoever sources it breaks the test runner. Entry-point scripts each declare `set -euo pipefail` themselves. Library functions signal failure with `return 1` and a message on stderr, never `exit`.
- **Every path resolves through `$XCODE_CLEAN_HOME`,** defaulting to `$HOME`. This is the seam that lets tests run against a fixture tree.
- **`DRY_RUN=1` performs no deletion anywhere.** It prints what would happen.
- **Every delete goes through `safe_rm` or `trash_path`.** No script calls `rm -rf` directly.
- **Archives are never in "Clean everything"** and are always moved to Trash, never removed.
- **No `du`, no recursive size walks.** Subtitles use single-level directory counts only.
- **Script filter output must always be valid JSON,** including on error.

---

### Task 1: Repo scaffolding and test harness

**Files:**
- Create: `.gitignore`
- Create: `Makefile`
- Create: `tests/run.sh`
- Create: `tests/cases/harness.sh`

**Interfaces:**
- Consumes: nothing.
- Produces: `make test` runs `tests/run.sh`, exiting 0 on pass and 1 on failure. Test case files in `tests/cases/*.sh` are sourced by the runner and may call: `it <description>`, `assert_eq <actual> <expected>`, `assert_contains <haystack> <needle>`, `assert_not_contains <haystack> <needle>`, `assert_ok <cmd...>`, `assert_fails <cmd...>`, `assert_exists <path>`, `assert_missing <path>`, `make_fixture_home` (echoes a fresh temp dir path), `$REPO_ROOT` (absolute repo path).

- [ ] **Step 1: Write the failing test**

Create `tests/cases/harness.sh`:

```bash
# Tests for the test harness itself.

it "assert_eq passes on equal strings"
assert_eq "abc" "abc"

it "assert_contains finds a substring"
assert_contains "hello world" "lo wo"

it "assert_not_contains rejects a missing substring"
assert_not_contains "hello world" "zzz"

it "assert_ok accepts a succeeding command"
assert_ok true

it "assert_fails accepts a failing command"
assert_fails false

it "make_fixture_home creates a directory that exists"
_h="$(make_fixture_home)"
assert_exists "$_h"

it "make_fixture_home seeds a DerivedData folder"
assert_exists "$_h/Library/Developer/Xcode/DerivedData"

it "make_fixture_home returns a different path each call"
_h2="$(make_fixture_home)"
assert_not_contains "$_h" "$_h2"

it "assert_missing accepts a path that is not there"
assert_missing "$_h/nope/not/here"

it "REPO_ROOT points at a directory containing tests"
assert_exists "$REPO_ROOT/tests/run.sh"
```

- [ ] **Step 2: Run test to verify it fails**

Run: `cd /Users/start/GitHub/alfred-xcode-workflow && bash tests/run.sh`
Expected: FAIL — `bash: tests/run.sh: No such file or directory`

- [ ] **Step 3: Write minimal implementation**

Create `tests/run.sh` (make it executable — `chmod +x tests/run.sh`):

```bash
#!/bin/bash
# Plain-bash test runner. No bats, no Homebrew: anyone who clones can run it.
# Deliberately does NOT use `set -e` — assertions must be able to fail without
# taking the runner down with them.

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export REPO_ROOT

TESTS_PASSED=0
TESTS_FAILED=0
CURRENT_CASE="(unnamed)"

it() {
  CURRENT_CASE="$1"
}

_pass() {
  printf '  ok   %s\n' "$CURRENT_CASE"
  TESTS_PASSED=$((TESTS_PASSED + 1))
}

_fail() {
  printf '  FAIL %s\n       %s\n' "$CURRENT_CASE" "$1"
  TESTS_FAILED=$((TESTS_FAILED + 1))
}

assert_eq() {
  if [ "$1" = "$2" ]; then _pass; else _fail "expected [$2], got [$1]"; fi
}

assert_contains() {
  case "$1" in
    *"$2"*) _pass ;;
    *) _fail "expected [$1] to contain [$2]" ;;
  esac
}

assert_not_contains() {
  case "$1" in
    *"$2"*) _fail "expected [$1] NOT to contain [$2]" ;;
    *) _pass ;;
  esac
}

assert_ok() {
  if "$@" >/dev/null 2>&1; then _pass; else _fail "expected success: $*"; fi
}

assert_fails() {
  if "$@" >/dev/null 2>&1; then _fail "expected failure: $*"; else _pass; fi
}

assert_exists() {
  if [ -e "$1" ]; then _pass; else _fail "expected path to exist: $1"; fi
}

assert_missing() {
  if [ -e "$1" ]; then _fail "expected path to be gone: $1"; else _pass; fi
}

# Builds a throwaway home tree with the directories the workflow knows about.
make_fixture_home() {
  local h
  h="$(mktemp -d "${TMPDIR:-/tmp}/xcodeclean-fixture.XXXXXX")"
  mkdir -p "$h/Library/Developer/Xcode/DerivedData"
  mkdir -p "$h/.Trash"
  printf '%s' "$h"
}

for _case_file in "$REPO_ROOT"/tests/cases/*.sh; do
  [ -e "$_case_file" ] || continue
  printf '%s\n' "$(basename "$_case_file")"
  # shellcheck disable=SC1090
  . "$_case_file"
done

printf '\n%s passed, %s failed\n' "$TESTS_PASSED" "$TESTS_FAILED"
[ "$TESTS_FAILED" -eq 0 ]
```

Create `Makefile`:

```makefile
WORKFLOW_DIR := $(HOME)/Library/Application Support/Alfred/Alfred.alfredpreferences/workflows/user.workflow.XCODECLEAN

.PHONY: test lint link unlink package clean

test:
	@bash tests/run.sh

lint:
	@if command -v shellcheck >/dev/null 2>&1; then \
		shellcheck scripts/*.sh scripts/lib/*.sh tests/run.sh; \
	else \
		echo "shellcheck not installed - skipping"; \
	fi

clean:
	@rm -rf build
```

Create `.gitignore`:

```
build/
.DS_Store
```

- [ ] **Step 4: Run test to verify it passes**

Run: `cd /Users/start/GitHub/alfred-xcode-workflow && make test`
Expected: PASS — `10 passed, 0 failed`

- [ ] **Step 5: Commit**

```bash
git add .gitignore Makefile tests/run.sh tests/cases/harness.sh
git commit -m "test: add plain-bash test harness"
```

---

### Task 2: Target table and path resolution

**Files:**
- Create: `scripts/lib/common.sh`
- Create: `tests/cases/targets.sh`

**Interfaces:**
- Consumes: the harness from Task 1.
- Produces, all in `scripts/lib/common.sh`:
  - `target_table` — writes the raw table to stdout, one row per line, fields `id|label|relpath|in_all|method|count_style|emoji` separated by `|`. `relpath` is `-` for targets with no filesystem path.
  - `target_ids` — writes every `id`, one per line, in table order.
  - `target_field <id> <field_number>` — writes one field (1-indexed). Returns 1 for an unknown id.
  - `target_path <id>` — writes the absolute path (`$XCODE_CLEAN_HOME/<relpath>`), or empty string when `relpath` is `-`.
  - `target_exists <id>` — returns 0 when the target is present on this machine, 1 otherwise. For `simulator-unavailable`, presence means `xcrun` is on `PATH`.
  - `resolve_path <path>` — writes the fully symlink-resolved absolute path.
  - `XCODE_CLEAN_HOME` — set to `$HOME` when unset.

- [ ] **Step 1: Write the failing test**

Create `tests/cases/targets.sh`:

```bash
# Target table and path resolution.

_fixture="$(make_fixture_home)"

(
  export XCODE_CLEAN_HOME="$_fixture"
  . "$REPO_ROOT/scripts/lib/common.sh"

  it "target_ids lists thirteen targets"
  assert_eq "$(target_ids | wc -l | tr -d ' ')" "13"

  it "derived-data is the first target"
  assert_eq "$(target_ids | head -1)" "derived-data"

  it "target_field reads the label"
  assert_eq "$(target_field derived-data 2)" "DerivedData"

  it "target_field reads the method"
  assert_eq "$(target_field archives 5)" "trash"

  it "archives is excluded from clean-everything"
  assert_eq "$(target_field archives 4)" "no"

  it "derived-data is included in clean-everything"
  assert_eq "$(target_field derived-data 4)" "yes"

  it "target_field rejects an unknown id"
  assert_fails target_field nonsense 2

  it "target_path builds an absolute path under the fixture home"
  assert_eq "$(target_path derived-data)" "$XCODE_CLEAN_HOME/Library/Developer/Xcode/DerivedData"

  it "spm-home-cache is scoped to the cache subfolder, not all of .swiftpm"
  assert_eq "$(target_path spm-home-cache)" "$XCODE_CLEAN_HOME/.swiftpm/cache"

  it "target_path is empty for the simctl target"
  assert_eq "$(target_path simulator-unavailable)" ""

  it "target_exists finds the seeded DerivedData"
  assert_ok target_exists derived-data

  it "target_exists rejects an absent target"
  assert_fails target_exists cocoapods

  it "CoreSimulator Devices is never a target"
  assert_not_contains "$(target_table)" "CoreSimulator/Devices"

  it "resolve_path resolves a symlinked directory to its real location"
  _real="$_fixture/realdir"
  mkdir -p "$_real"
  ln -s "$_real" "$_fixture/linkdir"
  assert_eq "$(resolve_path "$_fixture/linkdir")" "$(cd "$_real" && pwd -P)"

  it "resolve_path returns an absolute path for a plain file"
  : > "$_fixture/plain.txt"
  assert_eq "$(resolve_path "$_fixture/plain.txt")" "$(cd "$_fixture" && pwd -P)/plain.txt"
)
```

- [ ] **Step 2: Run test to verify it fails**

Run: `make test`
Expected: FAIL — the subshell aborts because `scripts/lib/common.sh` does not exist; the run reports failures, not 0.

- [ ] **Step 3: Write minimal implementation**

Create `scripts/lib/common.sh`:

```bash
#!/bin/bash
# Shared library for the Alfred Xcode workflow.
#
# This file is SOURCED, so it deliberately does not call `set`. Flipping shell
# options on whoever sources us would break the test runner. Functions here
# report failure with `return 1` and a message on stderr; they never `exit`.
#
# Every path is built from XCODE_CLEAN_HOME so the test suite can point the
# whole workflow at a disposable fixture tree.

: "${XCODE_CLEAN_HOME:=$HOME}"
: "${DRY_RUN:=0}"

# id|label|relpath|in_all|method|count_style|emoji
#
# relpath "-" means the target has no filesystem path (handled by simctl).
# Archives is the one target that is not regenerable - it holds the dSYMs for
# shipped builds - so it is out of `all` and goes to the Trash.
target_table() {
  cat <<'TARGET_TABLE'
derived-data|DerivedData|Library/Developer/Xcode/DerivedData|yes|rm|projects|📦
previews|Previews cache|Library/Developer/Xcode/UserData/Previews|yes|rm|entries|🖼
xcode-caches|Xcode app caches|Library/Caches/com.apple.dt.Xcode|yes|rm|entries|🧰
ios-devicesupport|iOS DeviceSupport|Library/Developer/Xcode/iOS DeviceSupport|yes|rm|builds|📱
watchos-devicesupport|watchOS DeviceSupport|Library/Developer/Xcode/watchOS DeviceSupport|yes|rm|builds|⌚
tvos-devicesupport|tvOS DeviceSupport|Library/Developer/Xcode/tvOS DeviceSupport|yes|rm|builds|📺
spm-cache|SPM cache|Library/Caches/org.swift.swiftpm|yes|rm|entries|📚
spm-home-cache|SPM local cache|.swiftpm/cache|yes|rm|entries|📚
cocoapods|CocoaPods cache|Library/Caches/CocoaPods|yes|rm|entries|🍫
carthage|Carthage cache|Library/Caches/org.carthage.CarthageKit|yes|rm|entries|🚋
simulator-caches|Simulator caches|Library/Developer/CoreSimulator/Caches|yes|rm|entries|🎛
simulator-unavailable|Unavailable simulators|-|yes|simctl|none|🗑
archives|Archives|Library/Developer/Xcode/Archives|no|trash|archives|🗄
TARGET_TABLE
}

target_ids() {
  target_table | while IFS='|' read -r id _rest; do
    printf '%s\n' "$id"
  done
}

target_row() {
  local want="$1" line id
  while IFS= read -r line; do
    id="${line%%|*}"
    if [ "$id" = "$want" ]; then
      printf '%s\n' "$line"
      return 0
    fi
  done <<EOF
$(target_table)
EOF
  printf 'unknown target: %s\n' "$want" >&2
  return 1
}

target_field() {
  local row
  row="$(target_row "$1")" || return 1
  printf '%s\n' "$row" | cut -d'|' -f"$2"
}

target_path() {
  local rel
  rel="$(target_field "$1" 3)" || return 1
  if [ "$rel" = "-" ]; then
    printf ''
    return 0
  fi
  printf '%s/%s' "$XCODE_CLEAN_HOME" "$rel"
}

target_exists() {
  local id="$1" path
  if [ "$id" = "simulator-unavailable" ]; then
    command -v xcrun >/dev/null 2>&1
    return $?
  fi
  path="$(target_path "$id")" || return 1
  [ -n "$path" ] && [ -d "$path" ]
}

# Fully resolves symlinks, including in the final component. macOS's stock
# readlink has no -f, so this walks with `cd -P` instead.
resolve_path() {
  local p="$1" dir base
  if [ -d "$p" ]; then
    (cd "$p" 2>/dev/null && pwd -P)
    return 0
  fi
  dir="$(dirname "$p")"
  base="$(basename "$p")"
  if [ -d "$dir" ]; then
    printf '%s/%s' "$(cd "$dir" && pwd -P)" "$base"
  else
    printf '%s' "$p"
  fi
}
```

- [ ] **Step 4: Run test to verify it passes**

Run: `make test`
Expected: PASS — `25 passed, 0 failed`

- [ ] **Step 5: Commit**

```bash
git add scripts/lib/common.sh tests/cases/targets.sh
git commit -m "feat: add target table and path resolution"
```

---

### Task 3: safe_rm and trash_path

This is the task that decides whether the tool is safe to publish. Everything destructive goes through here.

**Files:**
- Modify: `scripts/lib/common.sh` (append)
- Create: `tests/cases/safe_rm.sh`

**Interfaces:**
- Consumes: `target_table`, `target_path`, `resolve_path`, `XCODE_CLEAN_HOME`, `DRY_RUN` from Task 2.
- Produces:
  - `validate_target_path <path>` — returns 0 if the path may be destroyed, 1 with a stderr message otherwise.
  - `safe_rm <path>` — validates then `rm -rf`. Returns 0 when the path was already absent. Honours `DRY_RUN=1`.
  - `trash_path <path>` — validates then moves into `$XCODE_CLEAN_HOME/.Trash`, appending a timestamp on name collision. Honours `DRY_RUN=1`.

- [ ] **Step 1: Write the failing test**

Create `tests/cases/safe_rm.sh`:

```bash
# The destructive chokepoint. These are the tests that matter.

_fixture="$(make_fixture_home)"

(
  export XCODE_CLEAN_HOME="$_fixture"
  . "$REPO_ROOT/scripts/lib/common.sh"

  _dd="$(target_path derived-data)"
  _arch="$(target_path archives)"

  it "safe_rm refuses an empty path"
  assert_fails safe_rm ""

  it "safe_rm refuses the filesystem root"
  assert_fails safe_rm "/"

  it "safe_rm refuses the home directory itself"
  assert_fails safe_rm "$XCODE_CLEAN_HOME"

  it "safe_rm refuses ~/Library"
  mkdir -p "$XCODE_CLEAN_HOME/Library"
  assert_fails safe_rm "$XCODE_CLEAN_HOME/Library"

  it "safe_rm refuses ~/Library/Developer"
  mkdir -p "$XCODE_CLEAN_HOME/Library/Developer"
  assert_fails safe_rm "$XCODE_CLEAN_HOME/Library/Developer"

  it "safe_rm refuses a path inside home that is not a known target"
  mkdir -p "$XCODE_CLEAN_HOME/Documents/important"
  assert_fails safe_rm "$XCODE_CLEAN_HOME/Documents/important"

  it "the refused path still exists"
  assert_exists "$XCODE_CLEAN_HOME/Documents/important"

  it "safe_rm refuses a path outside home"
  _outside="$(mktemp -d "${TMPDIR:-/tmp}/xcodeclean-outside.XXXXXX")"
  assert_fails safe_rm "$_outside"

  it "safe_rm refuses a known target that is a symlink pointing outside home"
  mkdir -p "$XCODE_CLEAN_HOME/Library/Caches"
  ln -s "$_outside" "$XCODE_CLEAN_HOME/Library/Caches/CocoaPods"
  assert_fails safe_rm "$XCODE_CLEAN_HOME/Library/Caches/CocoaPods"

  it "the symlink target outside home survives"
  assert_exists "$_outside"

  it "safe_rm succeeds on an absent path"
  assert_ok safe_rm "$XCODE_CLEAN_HOME/Library/Caches/org.swift.swiftpm"

  it "DRY_RUN leaves a real target in place"
  mkdir -p "$_dd/SomeProject-abc123"
  DRY_RUN=1 safe_rm "$_dd"
  assert_exists "$_dd"

  it "safe_rm deletes a real target"
  safe_rm "$_dd"
  assert_missing "$_dd"

  it "trash_path moves a target into ~/.Trash"
  mkdir -p "$_arch"
  : > "$_arch/marker"
  trash_path "$_arch"
  assert_exists "$XCODE_CLEAN_HOME/.Trash/Archives/marker"

  it "trashing leaves nothing behind at the original path"
  assert_missing "$_arch"

  it "a second trash of the same name does not clobber the first"
  mkdir -p "$_arch"
  : > "$_arch/second"
  trash_path "$_arch"
  assert_exists "$XCODE_CLEAN_HOME/.Trash/Archives/marker"

  it "the second trashed copy lands under a suffixed name"
  assert_eq "$(ls -1 "$XCODE_CLEAN_HOME/.Trash" | wc -l | tr -d ' ')" "2"

  it "DRY_RUN does not trash"
  mkdir -p "$_arch"
  DRY_RUN=1 trash_path "$_arch"
  assert_exists "$_arch"

  it "trash_path refuses a non-target path"
  mkdir -p "$XCODE_CLEAN_HOME/Documents/keepme"
  assert_fails trash_path "$XCODE_CLEAN_HOME/Documents/keepme"

  rm -rf "$_outside"
)
```

- [ ] **Step 2: Run test to verify it fails**

Run: `make test`
Expected: FAIL — `safe_rm: command not found` reported for each case.

- [ ] **Step 3: Write minimal implementation**

Append to `scripts/lib/common.sh`:

```bash
# --- Destructive operations -------------------------------------------------
#
# This program runs `rm -rf` on paths assembled from variables, so there is
# exactly one gate and everything destructive passes through it.

validate_target_path() {
  local path="${1:-}" resolved home_resolved allowed rel

  if [ -z "$path" ]; then
    printf 'refusing to delete an empty path\n' >&2
    return 1
  fi
  if [ "$path" = "/" ]; then
    printf 'refusing to delete /\n' >&2
    return 1
  fi
  if [ ! -e "$path" ]; then
    return 0
  fi

  resolved="$(resolve_path "$path")"
  home_resolved="$(resolve_path "$XCODE_CLEAN_HOME")"

  case "$resolved" in
    "$home_resolved"/*) ;;
    *)
      printf 'refusing to delete outside home: %s\n' "$resolved" >&2
      return 1
      ;;
  esac

  if [ "$resolved" = "$home_resolved" ] ||
     [ "$resolved" = "$home_resolved/Library" ] ||
     [ "$resolved" = "$home_resolved/Library/Developer" ]; then
    printf 'refusing to delete a protected directory: %s\n' "$resolved" >&2
    return 1
  fi

  # The allowlist: only paths named in the target table may be destroyed.
  #
  # Note the `if ... then continue; fi` rather than `[ ... ] && continue`: the
  # && form returns 1 when the test is false, which under the `set -e` of a
  # calling entry-point script would kill the whole run.
  while IFS='|' read -r _id _label rel _in_all _method _count _emoji; do
    if [ "$rel" = "-" ]; then continue; fi
    allowed="$(resolve_path "$home_resolved/$rel")"
    if [ "$resolved" = "$allowed" ]; then
      return 0
    fi
  done <<EOF
$(target_table)
EOF

  printf 'refusing to delete a path that is not a known target: %s\n' "$resolved" >&2
  return 1
}

safe_rm() {
  local path="${1:-}"
  validate_target_path "$path" || return 1
  [ -e "$path" ] || return 0
  if [ "$DRY_RUN" = "1" ]; then
    printf 'DRY_RUN: rm -rf %s\n' "$path"
    return 0
  fi
  rm -rf "$path"
}

trash_path() {
  local path="${1:-}" trash base dest
  validate_target_path "$path" || return 1
  [ -e "$path" ] || return 0

  trash="$XCODE_CLEAN_HOME/.Trash"
  base="$(basename "$path")"
  dest="$trash/$base"
  if [ -e "$dest" ]; then
    dest="$trash/$base $(date '+%Y-%m-%d %H.%M.%S')"
  fi

  if [ "$DRY_RUN" = "1" ]; then
    printf 'DRY_RUN: mv %s -> %s\n' "$path" "$dest"
    return 0
  fi
  mkdir -p "$trash"
  mv "$path" "$dest"
}
```

- [ ] **Step 4: Run test to verify it passes**

Run: `make test`
Expected: PASS — `44 passed, 0 failed`

- [ ] **Step 5: Commit**

```bash
git add scripts/lib/common.sh tests/cases/safe_rm.sh
git commit -m "feat: add validated delete and trash chokepoint"
```

---

### Task 4: Counts and JSON emission

**Files:**
- Modify: `scripts/lib/common.sh` (append)
- Create: `tests/cases/render.sh`

**Interfaces:**
- Consumes: `target_table`, `target_path`, `target_field` from Task 2.
- Produces:
  - `count_dir_entries <dir> [exclude_basename]` — writes an entry count, including dotfiles. Writes `0` when the directory is absent.
  - `count_archives <dir>` — writes the number of `*.xcarchive` bundles at `<dir>/*/*.xcarchive`.
  - `target_subtitle <id>` — writes the Alfred subtitle for a target.
  - `json_escape <string>` — writes the string with `\` and `"` escaped.
  - `json_reset` — clears accumulated items.
  - `json_add_item <uid> <title> <subtitle> <arg> [valid]` — appends one item; `valid` defaults to `true`.
  - `json_emit` — writes `{"items":[...]}` plus a newline.

- [ ] **Step 1: Write the failing test**

Create `tests/cases/render.sh`:

```bash
# Counting and JSON assembly.

_fixture="$(make_fixture_home)"

(
  export XCODE_CLEAN_HOME="$_fixture"
  . "$REPO_ROOT/scripts/lib/common.sh"

  _dd="$(target_path derived-data)"

  it "count_dir_entries returns 0 for an absent directory"
  assert_eq "$(count_dir_entries "$_fixture/nope")" "0"

  it "count_dir_entries counts plain entries"
  mkdir -p "$_dd/AppOne-aaa" "$_dd/AppTwo-bbb" "$_dd/ModuleCache.noindex"
  assert_eq "$(count_dir_entries "$_dd")" "3"

  it "count_dir_entries counts dotfiles too"
  : > "$_dd/.hidden"
  assert_eq "$(count_dir_entries "$_dd")" "4"

  it "count_dir_entries honours the exclusion"
  assert_eq "$(count_dir_entries "$_dd" "ModuleCache.noindex")" "3"

  it "count_archives counts xcarchive bundles one level down"
  _arch="$(target_path archives)"
  mkdir -p "$_arch/2026-09-01/App.xcarchive" "$_arch/2026-09-02/App.xcarchive"
  assert_eq "$(count_archives "$_arch")" "2"

  it "count_archives returns 0 when there are none"
  assert_eq "$(count_archives "$_fixture/nope")" "0"

  it "derived-data subtitle reads as project folders and skips ModuleCache"
  assert_eq "$(target_subtitle derived-data)" "3 project folders"

  it "devicesupport subtitle reads as device builds"
  mkdir -p "$(target_path ios-devicesupport)/18.0"
  assert_eq "$(target_subtitle ios-devicesupport)" "1 device builds"

  it "archives subtitle warns about the Trash"
  assert_contains "$(target_subtitle archives)" "moves to Trash"

  it "archives subtitle includes the count"
  assert_contains "$(target_subtitle archives)" "2 archives"

  it "the simctl target gets a static subtitle, no process spawn"
  assert_eq "$(target_subtitle simulator-unavailable)" "removes devices from deleted runtimes"

  it "json_escape escapes double quotes"
  assert_eq "$(json_escape 'say "hi"')" 'say \"hi\"'

  it "json_escape escapes backslashes"
  assert_eq "$(json_escape 'a\b')" 'a\\b'

  it "json_emit produces parseable JSON"
  json_reset
  json_add_item "derived-data" "DerivedData" "3 project folders" "derived-data"
  json_add_item "archives" "Archives" "2 archives" "archives"
  printf '%s' "$(json_emit)" > "$_fixture/out.json"
  assert_ok python3 -m json.tool "$_fixture/out.json"

  it "json_emit includes both items"
  assert_contains "$(cat "$_fixture/out.json")" '"uid":"archives"'

  it "json_reset clears previous items"
  json_reset
  json_add_item "only" "Only" "sub" "only"
  assert_not_contains "$(json_emit)" "archives"

  it "an invalid item is marked not valid"
  json_reset
  json_add_item "err" "Something broke" "detail" "" "false"
  assert_contains "$(json_emit)" '"valid":false'
)
```

- [ ] **Step 2: Run test to verify it fails**

Run: `make test`
Expected: FAIL — `count_dir_entries: command not found`.

- [ ] **Step 3: Write minimal implementation**

Append to `scripts/lib/common.sh`:

```bash
# --- Counting ---------------------------------------------------------------
#
# Single-level listings only. Never `du`: a 63 GB DerivedData tree takes many
# seconds to walk, and a script filter has to render instantly.

count_dir_entries() {
  local dir="$1" exclude="${2:-}" name count=0
  if [ ! -d "$dir" ]; then
    printf '0'
    return 0
  fi
  for name in "$dir"/* "$dir"/.[!.]*; do
    if [ ! -e "$name" ]; then continue; fi
    if [ -n "$exclude" ] && [ "$(basename "$name")" = "$exclude" ]; then continue; fi
    count=$((count + 1))
  done
  printf '%s' "$count"
}

count_archives() {
  local dir="$1" f count=0
  if [ ! -d "$dir" ]; then
    printf '0'
    return 0
  fi
  for f in "$dir"/*/*.xcarchive; do
    if [ ! -e "$f" ]; then continue; fi
    count=$((count + 1))
  done
  printf '%s' "$count"
}

target_subtitle() {
  local id="$1" style path
  style="$(target_field "$id" 6)" || return 1
  path="$(target_path "$id")" || return 1
  case "$style" in
    projects)
      printf '%s project folders' "$(count_dir_entries "$path" "ModuleCache.noindex")"
      ;;
    builds)
      printf '%s device builds' "$(count_dir_entries "$path")"
      ;;
    archives)
      printf '%s archives - moves to Trash' "$(count_archives "$path")"
      ;;
    none)
      printf 'removes devices from deleted runtimes'
      ;;
    *)
      printf '%s entries' "$(count_dir_entries "$path")"
      ;;
  esac
}

# --- Alfred JSON ------------------------------------------------------------

JSON_ITEMS=""

json_escape() {
  local s="$1"
  s="${s//\\/\\\\}"
  s="${s//\"/\\\"}"
  printf '%s' "$s"
}

json_reset() {
  JSON_ITEMS=""
}

json_add_item() {
  local uid="$1" title="$2" subtitle="$3" arg="$4" valid="${5:-true}" item
  item="$(printf '{"uid":"%s","title":"%s","subtitle":"%s","arg":"%s","valid":%s}' \
    "$(json_escape "$uid")" \
    "$(json_escape "$title")" \
    "$(json_escape "$subtitle")" \
    "$(json_escape "$arg")" \
    "$valid")"
  if [ -z "$JSON_ITEMS" ]; then
    JSON_ITEMS="$item"
  else
    JSON_ITEMS="$JSON_ITEMS,$item"
  fi
}

json_emit() {
  printf '{"items":[%s]}\n' "$JSON_ITEMS"
}
```

Note the archives subtitle uses a plain hyphen rather than the mockup's middle dot — keeping `common.sh` ASCII avoids encoding surprises when Alfred runs it under a minimal environment.

- [ ] **Step 4: Run test to verify it passes**

Run: `make test`
Expected: PASS — `61 passed, 0 failed`

- [ ] **Step 5: Commit**

```bash
git add scripts/lib/common.sh tests/cases/render.sh
git commit -m "feat: add instant counts and Alfred JSON emission"
```

---

### Task 5: The `xcl` script filter

**Files:**
- Create: `scripts/xcl-filter.sh`
- Modify: `scripts/lib/common.sh` (append `xcode_is_running`)
- Create: `tests/cases/xcl_filter.sh`

**Interfaces:**
- Consumes: everything from Tasks 2–4.
- Produces:
  - `xcode_is_running` in `common.sh` — returns 0 when Xcode is up. Honours the test seam `XCODE_CLEAN_FAKE_XCODE_RUNNING` (`1` forces running, `0` forces not running, unset means ask `pgrep`).
  - `scripts/xcl-filter.sh` — executable, takes no arguments, writes Alfred JSON to stdout. Emits a `"valid":false` error item rather than malformed JSON if anything fails.

- [ ] **Step 1: Write the failing test**

Create `tests/cases/xcl_filter.sh`:

```bash
# The script filter's rendered list.

_fixture="$(make_fixture_home)"
mkdir -p "$_fixture/Library/Developer/Xcode/DerivedData/AppOne-aaa"
mkdir -p "$_fixture/Library/Developer/Xcode/Archives/2026-09-01/App.xcarchive"
mkdir -p "$_fixture/Library/Caches/org.swift.swiftpm"

_run_filter() {
  XCODE_CLEAN_HOME="$_fixture" \
  XCODE_CLEAN_FAKE_XCODE_RUNNING="$1" \
  bash "$REPO_ROOT/scripts/xcl-filter.sh"
}

_quiet="$(_run_filter 0)"
printf '%s' "$_quiet" > "$_fixture/quiet.json"

it "filter output is valid JSON"
assert_ok python3 -m json.tool "$_fixture/quiet.json"

it "present targets appear"
assert_contains "$_quiet" '"uid":"derived-data"'

it "absent targets are omitted"
assert_not_contains "$_quiet" '"uid":"cocoapods"'

it "a clean-everything row is offered"
assert_contains "$_quiet" '"arg":"all"'

it "archives appears as its own row"
assert_contains "$_quiet" '"uid":"archives"'

it "archives carries the dSYM warning"
assert_contains "$_quiet" 'dSYMs'

it "archives is the last row"
assert_eq "$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["items"][-1]["uid"])' "$_fixture/quiet.json")" "archives"

it "clean-everything is the first row"
assert_eq "$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["items"][0]["arg"])' "$_fixture/quiet.json")" "all"

it "with Xcode quiet the titles are plain"
assert_contains "$_quiet" '"title":"📦 DerivedData"'

it "with Xcode quiet nothing offers to quit it"
assert_not_contains "$_quiet" "Quit Xcode"

_busy="$(_run_filter 1)"
printf '%s' "$_busy" > "$_fixture/busy.json"

it "filter output is still valid JSON with Xcode running"
assert_ok python3 -m json.tool "$_fixture/busy.json"

it "with Xcode running the DerivedData row offers to quit first"
assert_contains "$_busy" '"title":"📦 Quit Xcode & clean DerivedData"'

it "with Xcode running clean-everything offers to quit first"
assert_contains "$_busy" '"title":"🧹 Quit Xcode & clean everything"'

it "with Xcode running the subtitle says so"
assert_contains "$_busy" "Xcode is running"

it "the SPM row is unaffected by Xcode running"
assert_contains "$_busy" '"title":"📚 SPM cache"'

it "an empty home still emits valid JSON"
_empty="$(mktemp -d "${TMPDIR:-/tmp}/xcodeclean-empty.XXXXXX")"
XCODE_CLEAN_HOME="$_empty" XCODE_CLEAN_FAKE_XCODE_RUNNING=0 \
  bash "$REPO_ROOT/scripts/xcl-filter.sh" > "$_empty/out.json"
assert_ok python3 -m json.tool "$_empty/out.json"

it "an empty home says there is nothing to clean"
assert_contains "$(cat "$_empty/out.json")" "Nothing to clean"
rm -rf "$_empty"
```

- [ ] **Step 2: Run test to verify it fails**

Run: `make test`
Expected: FAIL — `bash: scripts/xcl-filter.sh: No such file or directory`, and the JSON assertions fail.

- [ ] **Step 3: Write minimal implementation**

Append to `scripts/lib/common.sh`:

```bash
# --- Process state ----------------------------------------------------------

# XCODE_CLEAN_FAKE_XCODE_RUNNING is a test seam: 1 forces "running",
# 0 forces "not running", unset asks the real process table.
xcode_is_running() {
  if [ -n "${XCODE_CLEAN_FAKE_XCODE_RUNNING:-}" ]; then
    [ "$XCODE_CLEAN_FAKE_XCODE_RUNNING" = "1" ]
    return $?
  fi
  pgrep -x Xcode >/dev/null 2>&1
}
```

Create `scripts/xcl-filter.sh` (`chmod +x scripts/xcl-filter.sh`):

```bash
#!/bin/bash
# Alfred script filter for the `xcl` keyword. Emits the list of cleanable
# Xcode caches present on this machine. Deletes nothing.

# -E matters: without errtrace the ERR trap below is not inherited by
# functions, and a failure inside main() would reach Alfred as empty output
# instead of an error row.
set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/common.sh
. "$SCRIPT_DIR/lib/common.sh"

# Any failure still has to leave Alfred with parseable JSON.
emit_error() {
  printf '{"items":[{"uid":"error","title":"Xcode Cleanup failed","subtitle":"%s","arg":"","valid":false}]}\n' \
    "$(json_escape "$1")"
  exit 0
}
trap 'emit_error "unexpected error on line $LINENO"' ERR

main() {
  local id label emoji running=0 present_all=0 archives_present=0 title subtitle

  if xcode_is_running; then
    running=1
  fi

  # Count the clean-everything targets before emitting, so the first row can
  # say how many there are.
  while IFS= read -r id; do
    if [ "$(target_field "$id" 4)" = "yes" ] && target_exists "$id"; then
      present_all=$((present_all + 1))
    fi
  done <<EOF
$(target_ids)
EOF

  if target_exists archives; then
    archives_present=1
  fi

  json_reset

  if [ "$present_all" -eq 0 ] && [ "$archives_present" -eq 0 ]; then
    json_add_item "empty" "Nothing to clean" "No Xcode caches found on this Mac" "" "false"
    json_emit
    return 0
  fi

  if [ "$present_all" -gt 0 ]; then
    if [ "$running" -eq 1 ]; then
      title="🧹 Quit Xcode & clean everything"
      subtitle="$present_all targets - Xcode is running"
    else
      title="🧹 Clean everything"
      subtitle="$present_all targets"
    fi
    json_add_item "all" "$title" "$subtitle" "all"
  fi

  while IFS= read -r id; do
    # `if ... then continue; fi`, not `[ ... ] && continue`: the && form
    # returns 1 when false, which `set -e` would treat as a fatal error.
    if [ "$id" = "archives" ]; then continue; fi
    target_exists "$id" || continue
    label="$(target_field "$id" 2)"
    emoji="$(target_field "$id" 7)"
    subtitle="$(target_subtitle "$id")"
    if [ "$running" -eq 1 ] && [ "$id" = "derived-data" ]; then
      title="$emoji Quit Xcode & clean $label"
      subtitle="$subtitle - Xcode is running"
    else
      title="$emoji $label"
    fi
    json_add_item "$id" "$title" "$subtitle" "$id"
  done <<EOF
$(target_ids)
EOF

  # Archives last, and never swept into "Clean everything": these hold the
  # dSYMs for shipped builds and nothing regenerates them.
  if [ "$archives_present" -eq 1 ]; then
    json_add_item "archives" "$(target_field archives 7) Archives (dSYMs)" \
      "$(target_subtitle archives)" "archives"
  fi

  json_emit
}

main "$@"
```

- [ ] **Step 4: Run test to verify it passes**

Run: `make test`
Expected: PASS — `78 passed, 0 failed`

- [ ] **Step 5: Commit**

```bash
git add scripts/xcl-filter.sh scripts/lib/common.sh tests/cases/xcl_filter.sh
git commit -m "feat: add xcl script filter"
```

---

### Task 6: `xq` — quit Xcode and reap its helpers

**Files:**
- Create: `scripts/xq.sh`
- Create: `tests/cases/xq.sh`

**Interfaces:**
- Consumes: nothing from earlier tasks (deliberately standalone, so `xcl-run.sh` can call it as a subprocess).
- Produces: `scripts/xq.sh`, executable. Accepts an optional `--force` flag. Writes a one-line human summary to stdout for the Alfred notification. Sourcing it with `XQ_LIB_ONLY=1` defines its functions without running `main`, and these are the seams tests override:
  - `xq_pids <process_name>` — writes matching PIDs, one per line.
  - `xq_applescript_quit` — asks Xcode to quit politely.
  - `xq_signal <signal> <process_name>` — sends a signal by process name.
  - `xq_sleep <seconds>` — pauses.
  - `XQ_HELPERS` — space-separated list of helper process names.
  - `main <args...>` — the whole flow.

- [ ] **Step 1: Write the failing test**

Create `tests/cases/xq.sh`:

```bash
# Quit escalation, with the process primitives stubbed out.

(
  export XQ_LIB_ONLY=1
  . "$REPO_ROOT/scripts/xq.sh"

  # Stub state lives in files, not variables: xq_alive calls xq_pids inside a
  # command substitution, and a subshell cannot write back to its parent's
  # variables. A counter in a variable would never decrement and every "does
  # Xcode exit?" poll would answer "still alive" forever.
  _state="$(mktemp -d "${TMPDIR:-/tmp}/xcodeclean-xq.XXXXXX")"
  XQ_ALIVE_FILE="$_state/alive"
  XQ_LOG_FILE="$_state/log"
  XQ_HELPERS_ALIVE=""

  # Resets the stubs. $1 = how many polls Xcode survives, $2 = live helpers.
  _scenario() {
    printf '%s' "$1" > "$XQ_ALIVE_FILE"
    : > "$XQ_LOG_FILE"
    XQ_HELPERS_ALIVE="${2:-}"
  }

  _log() {
    cat "$XQ_LOG_FILE"
  }

  xq_pids() {
    local n
    case "$1" in
      Xcode)
        n="$(cat "$XQ_ALIVE_FILE")"
        if [ "$n" -gt 0 ]; then
          printf '%s' "$((n - 1))" > "$XQ_ALIVE_FILE"
          printf '111\n'
        fi
        ;;
      *)
        case " $XQ_HELPERS_ALIVE " in
          *" $1 "*) printf '222\n' ;;
        esac
        ;;
    esac
  }
  xq_applescript_quit() { printf ' applescript' >> "$XQ_LOG_FILE"; }
  xq_signal() { printf ' signal:%s:%s' "$1" "$2" >> "$XQ_LOG_FILE"; }
  xq_sleep() { :; }

  it "reports when Xcode was not running"
  _scenario 0 ""
  assert_contains "$(main)" "Xcode wasn't running"

  it "does not send AppleScript when Xcode is absent"
  assert_not_contains "$(_log)" "applescript"

  it "asks politely first when Xcode is running"
  _scenario 1 ""
  main >/dev/null
  assert_contains "$(_log)" "applescript"

  it "does not escalate when the polite quit works"
  assert_not_contains "$(_log)" "signal:TERM"

  it "escalates to TERM when Xcode ignores the polite quit"
  _scenario 40 ""
  main >/dev/null
  assert_contains "$(_log)" "signal:TERM:Xcode"

  it "escalates to KILL when TERM is also ignored"
  assert_contains "$(_log)" "signal:KILL:Xcode"

  it "--force skips straight to KILL"
  _scenario 40 ""
  main --force >/dev/null
  assert_contains "$(_log)" "signal:KILL:Xcode"

  it "--force sends no AppleScript"
  assert_not_contains "$(_log)" "applescript"

  it "reaps the helper processes that were alive"
  _scenario 1 "SourceKitService XCBBuildService"
  _out="$(main)"
  assert_contains "$(_log)" "signal:KILL:SourceKitService"

  it "does not signal helpers that were not running"
  assert_not_contains "$(_log)" "signal:KILL:IBAgent"

  it "reports the helper count"
  assert_contains "$_out" "2 helpers"

  it "reports Xcode itself in the summary"
  assert_contains "$_out" "Quit Xcode"

  it "leaves xcodebuild alone"
  assert_not_contains "$XQ_HELPERS" "xcodebuild"

  it "leaves Simulator alone"
  assert_not_contains "$XQ_HELPERS" "Simulator"

  rm -rf "$_state"
)
```

- [ ] **Step 2: Run test to verify it fails**

Run: `make test`
Expected: FAIL — sourcing `scripts/xq.sh` fails, `main: command not found`.

- [ ] **Step 3: Write minimal implementation**

Create `scripts/xq.sh` (`chmod +x scripts/xq.sh`):

```bash
#!/bin/bash
# `xq` - quit Xcode and reap the helper processes it leaves behind.
#
# Reaping the helpers is the actual fix when Xcode is idle but eating a core.
# xcodebuild and Simulator.app are deliberately untouched: a running xcodebuild
# may be someone's build or a CI job, not a stray.

if [ -z "${XQ_LIB_ONLY:-}" ]; then
  set -euo pipefail
fi

XQ_HELPERS="SourceKitService swift-frontend XCBBuildService IBAgent SKAgent XCPreviewAgent"

XQ_GRACEFUL_POLLS=20   # 20 x 0.25s = 5s
XQ_TERM_POLLS=8        #  8 x 0.25s = 2s

xq_pids() {
  pgrep -x "$1" 2>/dev/null || true
}

xq_applescript_quit() {
  osascript -e 'tell application "Xcode" to quit' >/dev/null 2>&1 || true
}

xq_signal() {
  pkill -"$1" -x "$2" >/dev/null 2>&1 || true
}

xq_sleep() {
  sleep "$1"
}

xq_alive() {
  [ -n "$(xq_pids "$1")" ]
}

# Polls up to $2 times, returning 0 as soon as the process is gone.
xq_wait_for_exit() {
  local name="$1" polls="$2" i=0
  while [ "$i" -lt "$polls" ]; do
    if ! xq_alive "$name"; then
      return 0
    fi
    xq_sleep 0.25
    i=$((i + 1))
  done
  ! xq_alive "$name"
}

main() {
  local force=0 helper reaped=0

  if [ "${1:-}" = "--force" ]; then
    force=1
  fi

  if ! xq_alive Xcode; then
    printf "Xcode wasn't running\n"
    return 0
  fi

  if [ "$force" -eq 1 ]; then
    xq_signal KILL Xcode
  else
    xq_applescript_quit
    if ! xq_wait_for_exit Xcode "$XQ_GRACEFUL_POLLS"; then
      xq_signal TERM Xcode
      if ! xq_wait_for_exit Xcode "$XQ_TERM_POLLS"; then
        xq_signal KILL Xcode
      fi
    fi
  fi

  for helper in $XQ_HELPERS; do
    if xq_alive "$helper"; then
      xq_signal KILL "$helper"
      reaped=$((reaped + 1))
    fi
  done

  if [ "$reaped" -gt 0 ]; then
    printf 'Quit Xcode + %s helpers\n' "$reaped"
  else
    printf 'Quit Xcode\n'
  fi
}

if [ -z "${XQ_LIB_ONLY:-}" ]; then
  main "$@"
fi
```

- [ ] **Step 4: Run test to verify it passes**

Run: `make test`
Expected: PASS — `92 passed, 0 failed`

- [ ] **Step 5: Commit**

```bash
git add scripts/xq.sh tests/cases/xq.sh
git commit -m "feat: add xq quit escalation and helper reaping"
```

---

### Task 7: `xcl-run` — perform the cleanup

**Files:**
- Create: `scripts/xcl-run.sh`
- Create: `tests/cases/xcl_run.sh`

**Interfaces:**
- Consumes: `target_*`, `safe_rm`, `trash_path`, `xcode_is_running` from `common.sh`; `scripts/xq.sh` as a subprocess.
- Produces: `scripts/xcl-run.sh`, executable. Takes one argument — a target id from the table, or `all`. Writes a one-line human summary to stdout for the notification. Test seam: `XCODE_CLEAN_QUIT_CMD` overrides the path to the quit script; `XCODE_CLEAN_SIMCTL_CMD` overrides the `simctl` invocation.

- [ ] **Step 1: Write the failing test**

Create `tests/cases/xcl_run.sh`:

```bash
# Performing the deletes.

_setup_fixture() {
  local h
  h="$(make_fixture_home)"
  mkdir -p "$h/Library/Developer/Xcode/DerivedData/AppOne-aaa"
  mkdir -p "$h/Library/Developer/Xcode/iOS DeviceSupport/18.0"
  mkdir -p "$h/Library/Caches/org.swift.swiftpm/x"
  mkdir -p "$h/Library/Developer/Xcode/Archives/2026-09-01/App.xcarchive"
  printf '%s' "$h"
}

_quit_stub="$(mktemp -d "${TMPDIR:-/tmp}/xcodeclean-stub.XXXXXX")/quit.sh"
mkdir -p "$(dirname "$_quit_stub")"
cat > "$_quit_stub" <<'STUB'
#!/bin/bash
printf 'quit-was-called\n' >> "$QUIT_MARKER"
printf 'Quit Xcode\n'
STUB
chmod +x "$_quit_stub"

_run() {
  local home="$1" running="$2" target="$3"
  XCODE_CLEAN_HOME="$home" \
  XCODE_CLEAN_FAKE_XCODE_RUNNING="$running" \
  XCODE_CLEAN_QUIT_CMD="$_quit_stub" \
  XCODE_CLEAN_SIMCTL_CMD="true" \
  QUIT_MARKER="$home/quit.log" \
  bash "$REPO_ROOT/scripts/xcl-run.sh" "$target"
}

_h="$(_setup_fixture)"
_out="$(_run "$_h" 0 all)"

it "clean-everything removes DerivedData"
assert_missing "$_h/Library/Developer/Xcode/DerivedData"

it "clean-everything removes DeviceSupport"
assert_missing "$_h/Library/Developer/Xcode/iOS DeviceSupport"

it "clean-everything removes the SPM cache"
assert_missing "$_h/Library/Caches/org.swift.swiftpm"

it "clean-everything spares Archives"
assert_exists "$_h/Library/Developer/Xcode/Archives"

it "clean-everything reports how many targets it cleaned"
assert_contains "$_out" "Cleaned"

it "clean-everything does not quit Xcode when Xcode is not running"
assert_missing "$_h/quit.log"

_h="$(_setup_fixture)"
_out="$(_run "$_h" 1 all)"

it "clean-everything quits Xcode first when Xcode is running"
assert_exists "$_h/quit.log"

it "clean-everything still removes DerivedData after quitting"
assert_missing "$_h/Library/Developer/Xcode/DerivedData"

_h="$(_setup_fixture)"
_out="$(_run "$_h" 1 derived-data)"

it "a single DerivedData clean quits Xcode first"
assert_exists "$_h/quit.log"

it "a single DerivedData clean removes only that target"
assert_exists "$_h/Library/Caches/org.swift.swiftpm"

it "the DerivedData target is gone"
assert_missing "$_h/Library/Developer/Xcode/DerivedData"

_h="$(_setup_fixture)"
_out="$(_run "$_h" 1 spm-cache)"

it "cleaning a non-DerivedData target does not quit Xcode"
assert_missing "$_h/quit.log"

_h="$(_setup_fixture)"
_out="$(_run "$_h" 0 archives)"

it "archives are moved to the Trash, not removed"
assert_exists "$_h/.Trash/Archives/2026-09-01/App.xcarchive"

it "the archives folder is gone from its original location"
assert_missing "$_h/Library/Developer/Xcode/Archives"

it "the archives summary mentions the Trash"
assert_contains "$_out" "Trash"

_h="$(_setup_fixture)"
it "DRY_RUN deletes nothing"
DRY_RUN=1 XCODE_CLEAN_HOME="$_h" XCODE_CLEAN_FAKE_XCODE_RUNNING=0 \
  XCODE_CLEAN_QUIT_CMD="$_quit_stub" XCODE_CLEAN_SIMCTL_CMD="true" \
  QUIT_MARKER="$_h/quit.log" \
  bash "$REPO_ROOT/scripts/xcl-run.sh" all >/dev/null
assert_exists "$_h/Library/Developer/Xcode/DerivedData"

it "an unknown target id fails loudly"
assert_fails env XCODE_CLEAN_HOME="$_h" XCODE_CLEAN_FAKE_XCODE_RUNNING=0 \
  bash "$REPO_ROOT/scripts/xcl-run.sh" not-a-target

it "a missing argument fails loudly"
assert_fails env XCODE_CLEAN_HOME="$_h" XCODE_CLEAN_FAKE_XCODE_RUNNING=0 \
  bash "$REPO_ROOT/scripts/xcl-run.sh"

rm -rf "$(dirname "$_quit_stub")"
```

- [ ] **Step 2: Run test to verify it fails**

Run: `make test`
Expected: FAIL — `bash: scripts/xcl-run.sh: No such file or directory`.

- [ ] **Step 3: Write minimal implementation**

Create `scripts/xcl-run.sh` (`chmod +x scripts/xcl-run.sh`):

```bash
#!/bin/bash
# Performs one cleanup action for the `xcl` keyword. Argument is a target id
# from the table, or `all`.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/common.sh
. "$SCRIPT_DIR/lib/common.sh"

QUIT_CMD="${XCODE_CLEAN_QUIT_CMD:-$SCRIPT_DIR/xq.sh}"
SIMCTL_CMD="${XCODE_CLEAN_SIMCTL_CMD:-}"

quit_xcode_if_needed() {
  if xcode_is_running; then
    "$QUIT_CMD" >/dev/null 2>&1 || true
  fi
}

clean_one() {
  local id="$1" method path
  method="$(target_field "$id" 5)" || return 1

  case "$method" in
    simctl)
      if [ "$DRY_RUN" = "1" ]; then
        printf 'DRY_RUN: simctl delete unavailable\n'
        return 0
      fi
      if [ -n "$SIMCTL_CMD" ]; then
        $SIMCTL_CMD >/dev/null 2>&1 || true
      else
        xcrun simctl delete unavailable >/dev/null 2>&1 || true
      fi
      ;;
    trash)
      path="$(target_path "$id")"
      trash_path "$path"
      ;;
    rm)
      path="$(target_path "$id")"
      safe_rm "$path"
      ;;
    *)
      printf 'unknown method for target %s\n' "$id" >&2
      return 1
      ;;
  esac
}

main() {
  local arg="${1:-}" id cleaned=0

  if [ -z "$arg" ]; then
    printf 'usage: xcl-run.sh <target-id|all>\n' >&2
    return 1
  fi

  if [ "$arg" = "all" ]; then
    quit_xcode_if_needed
    while IFS= read -r id; do
      [ "$(target_field "$id" 4)" = "yes" ] || continue
      target_exists "$id" || continue
      clean_one "$id" >/dev/null
      cleaned=$((cleaned + 1))
    done <<EOF
$(target_ids)
EOF
    printf 'Cleaned %s targets\n' "$cleaned"
    return 0
  fi

  target_field "$arg" 1 >/dev/null || return 1

  if [ "$arg" = "derived-data" ]; then
    quit_xcode_if_needed
  fi

  clean_one "$arg" >/dev/null

  if [ "$(target_field "$arg" 5)" = "trash" ]; then
    printf '%s moved to the Trash\n' "$(target_field "$arg" 2)"
  else
    printf 'Cleaned %s\n' "$(target_field "$arg" 2)"
  fi
}

main "$@"
```

- [ ] **Step 4: Run test to verify it passes**

Run: `make test`
Expected: PASS — `110 passed, 0 failed`

- [ ] **Step 5: Commit**

```bash
git add scripts/xcl-run.sh tests/cases/xcl_run.sh
git commit -m "feat: add xcl-run cleanup executor"
```

---

### Task 8: Alfred workflow definition, icon, install and packaging

**Files:**
- Create: `info.plist`
- Create: `tools/make-icon.swift`
- Create: `icon.png` (generated)
- Modify: `Makefile` (add `link`, `unlink`, `package`, `icon`)
- Create: `tests/cases/plist.sh`

**Interfaces:**
- Consumes: `scripts/xcl-filter.sh`, `scripts/xcl-run.sh`, `scripts/xq.sh` from Tasks 5–7.
- Produces: an installable Alfred workflow. `make link` symlinks the repo into Alfred; `make unlink` removes the symlink; `make package` writes `build/Xcode-Cleanup.alfredworkflow`.

Alfred runs a workflow's scripts with the working directory set to the workflow folder, so `info.plist` uses a one-line inline bash that execs the real script file. That keeps every line of logic in a diffable `.sh` and avoids depending on Alfred's "External Script" type encoding.

- [ ] **Step 1: Write the failing test**

Create `tests/cases/plist.sh`:

```bash
# The Alfred workflow definition.

it "info.plist exists"
assert_exists "$REPO_ROOT/info.plist"

it "info.plist is a valid property list"
assert_ok plutil -lint "$REPO_ROOT/info.plist"

it "the xcl keyword is defined"
assert_contains "$(cat "$REPO_ROOT/info.plist")" "<string>xcl</string>"

it "the xq keyword is defined"
assert_contains "$(cat "$REPO_ROOT/info.plist")" "<string>xq</string>"

it "the script filter delegates to the filter script"
assert_contains "$(cat "$REPO_ROOT/info.plist")" "./scripts/xcl-filter.sh"

it "the run action delegates to the run script"
assert_contains "$(cat "$REPO_ROOT/info.plist")" "./scripts/xcl-run.sh"

it "the option modifier is wired to a forced quit"
assert_contains "$(cat "$REPO_ROOT/info.plist")" "./scripts/xq.sh --force"

it "the script filter lets Alfred do the substring filtering"
assert_contains "$(cat "$REPO_ROOT/info.plist")" "alfredfiltersresults"

it "every script referenced by the plist exists and is executable"
_missing=""
for _s in scripts/xcl-filter.sh scripts/xcl-run.sh scripts/xq.sh; do
  [ -x "$REPO_ROOT/$_s" ] || _missing="$_missing $_s"
done
assert_eq "$_missing" ""

it "the workflow icon exists"
assert_exists "$REPO_ROOT/icon.png"

it "make package produces an alfredworkflow bundle"
( cd "$REPO_ROOT" && make package >/dev/null 2>&1 )
assert_exists "$REPO_ROOT/build/Xcode-Cleanup.alfredworkflow"

it "the bundle contains info.plist at its root"
assert_contains "$(unzip -Z1 "$REPO_ROOT/build/Xcode-Cleanup.alfredworkflow")" "info.plist"

it "the bundle contains the scripts"
assert_contains "$(unzip -Z1 "$REPO_ROOT/build/Xcode-Cleanup.alfredworkflow")" "scripts/xcl-filter.sh"

it "the bundle excludes the test suite"
assert_not_contains "$(unzip -Z1 "$REPO_ROOT/build/Xcode-Cleanup.alfredworkflow")" "tests/"
```

- [ ] **Step 2: Run test to verify it fails**

Run: `make test`
Expected: FAIL — `expected path to exist: .../info.plist` and the packaging assertions fail.

- [ ] **Step 3: Write minimal implementation**

Create `info.plist`:

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>bundleid</key>
	<string>com.xcodecleanup.alfred</string>
	<key>category</key>
	<string>Tools</string>
	<key>connections</key>
	<dict>
		<key>A1000000-0000-4000-8000-000000000001</key>
		<array>
			<dict>
				<key>destinationuid</key>
				<string>A1000000-0000-4000-8000-000000000002</string>
				<key>modifiers</key>
				<integer>0</integer>
				<key>modifiersubtext</key>
				<string></string>
				<key>vitoclose</key>
				<false/>
			</dict>
		</array>
		<key>A1000000-0000-4000-8000-000000000002</key>
		<array>
			<dict>
				<key>destinationuid</key>
				<string>A1000000-0000-4000-8000-000000000003</string>
				<key>modifiers</key>
				<integer>0</integer>
				<key>modifiersubtext</key>
				<string></string>
				<key>vitoclose</key>
				<false/>
			</dict>
		</array>
		<key>A1000000-0000-4000-8000-000000000004</key>
		<array>
			<dict>
				<key>destinationuid</key>
				<string>A1000000-0000-4000-8000-000000000005</string>
				<key>modifiers</key>
				<integer>0</integer>
				<key>modifiersubtext</key>
				<string></string>
				<key>vitoclose</key>
				<false/>
			</dict>
			<dict>
				<key>destinationuid</key>
				<string>A1000000-0000-4000-8000-000000000006</string>
				<key>modifiers</key>
				<integer>524288</integer>
				<key>modifiersubtext</key>
				<string>Force kill immediately</string>
				<key>vitoclose</key>
				<false/>
			</dict>
		</array>
		<key>A1000000-0000-4000-8000-000000000005</key>
		<array>
			<dict>
				<key>destinationuid</key>
				<string>A1000000-0000-4000-8000-000000000003</string>
				<key>modifiers</key>
				<integer>0</integer>
				<key>modifiersubtext</key>
				<string></string>
				<key>vitoclose</key>
				<false/>
			</dict>
		</array>
		<key>A1000000-0000-4000-8000-000000000006</key>
		<array>
			<dict>
				<key>destinationuid</key>
				<string>A1000000-0000-4000-8000-000000000003</string>
				<key>modifiers</key>
				<integer>0</integer>
				<key>modifiersubtext</key>
				<string></string>
				<key>vitoclose</key>
				<false/>
			</dict>
		</array>
	</dict>
	<key>createdby</key>
	<string>start</string>
	<key>description</key>
	<string>Clean Xcode caches and quit Xcode with its helper processes.</string>
	<key>disabled</key>
	<false/>
	<key>name</key>
	<string>Xcode Cleanup</string>
	<key>objects</key>
	<array>
		<dict>
			<key>config</key>
			<dict>
				<key>alfredfiltersresults</key>
				<true/>
				<key>alfredfiltersresultsmatchmode</key>
				<integer>0</integer>
				<key>argumenttrimmode</key>
				<integer>0</integer>
				<key>argumenttype</key>
				<integer>1</integer>
				<key>escaping</key>
				<integer>102</integer>
				<key>keyword</key>
				<string>xcl</string>
				<key>queuedelaycustom</key>
				<integer>3</integer>
				<key>queuedelayimmediatelyinitially</key>
				<true/>
				<key>queuedelaymode</key>
				<integer>0</integer>
				<key>queuemode</key>
				<integer>1</integer>
				<key>runningsubtext</key>
				<string></string>
				<key>script</key>
				<string>./scripts/xcl-filter.sh</string>
				<key>scriptargtype</key>
				<integer>1</integer>
				<key>scriptfile</key>
				<string></string>
				<key>subtext</key>
				<string>Clean Xcode caches</string>
				<key>title</key>
				<string>Xcode Cleanup</string>
				<key>type</key>
				<integer>0</integer>
				<key>withspace</key>
				<true/>
			</dict>
			<key>type</key>
			<string>alfred.workflow.input.scriptfilter</string>
			<key>uid</key>
			<string>A1000000-0000-4000-8000-000000000001</string>
			<key>version</key>
			<integer>3</integer>
		</dict>
		<dict>
			<key>config</key>
			<dict>
				<key>concurrently</key>
				<false/>
				<key>escaping</key>
				<integer>102</integer>
				<key>script</key>
				<string>./scripts/xcl-run.sh "$1"</string>
				<key>scriptargtype</key>
				<integer>0</integer>
				<key>scriptfile</key>
				<string></string>
				<key>type</key>
				<integer>0</integer>
			</dict>
			<key>type</key>
			<string>alfred.workflow.action.script</string>
			<key>uid</key>
			<string>A1000000-0000-4000-8000-000000000002</string>
			<key>version</key>
			<integer>2</integer>
		</dict>
		<dict>
			<key>config</key>
			<dict>
				<key>lastpathcomponent</key>
				<false/>
				<key>onlyshowifquerypopulated</key>
				<true/>
				<key>removeextension</key>
				<false/>
				<key>text</key>
				<string>{query}</string>
				<key>title</key>
				<string>Xcode Cleanup</string>
			</dict>
			<key>type</key>
			<string>alfred.workflow.output.notification</string>
			<key>uid</key>
			<string>A1000000-0000-4000-8000-000000000003</string>
			<key>version</key>
			<integer>1</integer>
		</dict>
		<dict>
			<key>config</key>
			<dict>
				<key>argumenttype</key>
				<integer>2</integer>
				<key>keyword</key>
				<string>xq</string>
				<key>subtext</key>
				<string>Quit Xcode and its helper processes</string>
				<key>text</key>
				<string>Quit Xcode</string>
				<key>withspace</key>
				<false/>
			</dict>
			<key>type</key>
			<string>alfred.workflow.input.keyword</string>
			<key>uid</key>
			<string>A1000000-0000-4000-8000-000000000004</string>
			<key>version</key>
			<integer>1</integer>
		</dict>
		<dict>
			<key>config</key>
			<dict>
				<key>concurrently</key>
				<false/>
				<key>escaping</key>
				<integer>102</integer>
				<key>script</key>
				<string>./scripts/xq.sh</string>
				<key>scriptargtype</key>
				<integer>0</integer>
				<key>scriptfile</key>
				<string></string>
				<key>type</key>
				<integer>0</integer>
			</dict>
			<key>type</key>
			<string>alfred.workflow.action.script</string>
			<key>uid</key>
			<string>A1000000-0000-4000-8000-000000000005</string>
			<key>version</key>
			<integer>2</integer>
		</dict>
		<dict>
			<key>config</key>
			<dict>
				<key>concurrently</key>
				<false/>
				<key>escaping</key>
				<integer>102</integer>
				<key>script</key>
				<string>./scripts/xq.sh --force</string>
				<key>scriptargtype</key>
				<integer>0</integer>
				<key>scriptfile</key>
				<string></string>
				<key>type</key>
				<integer>0</integer>
			</dict>
			<key>type</key>
			<string>alfred.workflow.action.script</string>
			<key>uid</key>
			<string>A1000000-0000-4000-8000-000000000006</string>
			<key>version</key>
			<integer>2</integer>
		</dict>
	</array>
	<key>readme</key>
	<string>xcl - browse and clean Xcode caches. xq - quit Xcode and reap its helper processes (option-enter to force kill).</string>
	<key>uidata</key>
	<dict>
		<key>A1000000-0000-4000-8000-000000000001</key>
		<dict>
			<key>xpos</key>
			<integer>60</integer>
			<key>ypos</key>
			<integer>60</integer>
		</dict>
		<key>A1000000-0000-4000-8000-000000000002</key>
		<dict>
			<key>xpos</key>
			<integer>300</integer>
			<key>ypos</key>
			<integer>60</integer>
		</dict>
		<key>A1000000-0000-4000-8000-000000000003</key>
		<dict>
			<key>xpos</key>
			<integer>540</integer>
			<key>ypos</key>
			<integer>160</integer>
		</dict>
		<key>A1000000-0000-4000-8000-000000000004</key>
		<dict>
			<key>xpos</key>
			<integer>60</integer>
			<key>ypos</key>
			<integer>260</integer>
		</dict>
		<key>A1000000-0000-4000-8000-000000000005</key>
		<dict>
			<key>xpos</key>
			<integer>300</integer>
			<key>ypos</key>
			<integer>230</integer>
		</dict>
		<key>A1000000-0000-4000-8000-000000000006</key>
		<dict>
			<key>xpos</key>
			<integer>300</integer>
			<key>ypos</key>
			<integer>330</integer>
		</dict>
	</dict>
	<key>variablesdontexport</key>
	<array/>
	<key>version</key>
	<string>1.0.0</string>
	<key>webaddress</key>
	<string>https://github.com/start/alfred-xcode-workflow</string>
</dict>
</plist>
```

Create `tools/make-icon.swift`:

```swift
// Renders the workflow icon. Build-time only - the workflow itself has no
// Swift dependency. Run: swift tools/make-icon.swift icon.png
import AppKit

let outputPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon.png"
let side = 512.0
let image = NSImage(size: NSSize(width: side, height: side))

image.lockFocus()
NSColor(calibratedRed: 0.13, green: 0.15, blue: 0.20, alpha: 1).setFill()
NSBezierPath(roundedRect: NSRect(x: 0, y: 0, width: side, height: side),
             xRadius: 112, yRadius: 112).fill()

let glyph = "🧹" as NSString
let attributes: [NSAttributedString.Key: Any] = [
    .font: NSFont.systemFont(ofSize: 300)
]
let size = glyph.size(withAttributes: attributes)
glyph.draw(at: NSPoint(x: (side - size.width) / 2, y: (side - size.height) / 2),
           withAttributes: attributes)
image.unlockFocus()

guard let tiff = image.tiffRepresentation,
      let rep = NSBitmapImageRep(data: tiff),
      let png = rep.representation(using: .png, properties: [:]) else {
    FileHandle.standardError.write("failed to render icon\n".data(using: .utf8)!)
    exit(1)
}
try png.write(to: URL(fileURLWithPath: outputPath))
```

Replace `Makefile` with:

```makefile
WORKFLOW_DIR := $(HOME)/Library/Application Support/Alfred/Alfred.alfredpreferences/workflows/user.workflow.XCODECLEAN
BUNDLE := build/Xcode-Cleanup.alfredworkflow

.PHONY: test lint link unlink icon package clean

test:
	@bash tests/run.sh

lint:
	@if command -v shellcheck >/dev/null 2>&1; then \
		shellcheck scripts/*.sh scripts/lib/*.sh tests/run.sh; \
	else \
		echo "shellcheck not installed - skipping"; \
	fi

link:
	@mkdir -p "$(dir $(WORKFLOW_DIR))"
	@ln -sfn "$(CURDIR)" "$(WORKFLOW_DIR)"
	@echo "linked -> $(WORKFLOW_DIR)"

unlink:
	@if [ -L "$(WORKFLOW_DIR)" ]; then rm "$(WORKFLOW_DIR)"; echo "unlinked"; \
	else echo "not linked"; fi

icon:
	@swift tools/make-icon.swift icon.png

package: clean
	@mkdir -p build
	@zip -q -r "$(BUNDLE)" info.plist icon.png scripts -x '*.DS_Store'
	@echo "built $(BUNDLE)"

clean:
	@rm -rf build
```

- [ ] **Step 4: Run test to verify it passes**

Run: `make icon && make test`
Expected: PASS — `124 passed, 0 failed`

- [ ] **Step 5: Smoke test against the real Alfred**

This is the one thing the unit tests cannot prove — that Alfred parses the graph.

```bash
make link
```

Then in Alfred: type `xcl` and confirm the list of targets renders with counts; press `esc`. Type `xq` and confirm it appears with the subtext. Open Alfred Preferences → Workflows and confirm "Xcode Cleanup" shows six connected objects with no error badge.

If the list does not appear, run the filter directly to see the error — `cd` to the repo and run `./scripts/xcl-filter.sh` — then check Alfred's debug console (the bug icon in the workflow editor).

Do **not** trigger a real clean yet; verify rendering only.

- [ ] **Step 6: Commit**

```bash
git add info.plist icon.png tools/make-icon.swift Makefile tests/cases/plist.sh
git commit -m "feat: add Alfred workflow definition, icon and packaging"
```

---

### Task 9: README, CI and release automation

**Files:**
- Create: `README.md`
- Create: `.github/workflows/ci.yml`
- Create: `.github/workflows/release.yml`
- Create: `LICENSE`

**Interfaces:**
- Consumes: `make test`, `make lint`, `make package` from Tasks 1 and 8.
- Produces: green CI on push, and a `.alfredworkflow` attached to every tagged release.

- [ ] **Step 1: Write the failing check**

There is no unit test for documentation, so the check is the workflow files being valid and the documented commands actually working. Write the check first as a shell one-liner that will fail now:

```bash
test -f README.md && test -f .github/workflows/ci.yml && test -f .github/workflows/release.yml
```

Run it. Expected: exit 1.

- [ ] **Step 2: Write `README.md`**

````markdown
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

Your working simulators are never touched. Deleting a simulator device destroys
the apps and data installed on it, which is not cache cleanup.

If Xcode is running, the DerivedData and "Clean everything" rows become
**"Quit Xcode & clean"** — deleting DerivedData underneath a running Xcode
corrupts its index.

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

Every delete passes through `safe_rm` in `scripts/lib/common.sh`, which refuses
any path that is not one of the known targets, resolves symlinks before
deciding, and protects `/`, `$HOME`, `~/Library` and `~/Library/Developer`. If
you have relocated DerivedData to another volume via a symlink, the workflow
will refuse to clean it — by design.

## License

MIT.
````

- [ ] **Step 3: Write the CI workflows**

Create `.github/workflows/ci.yml`:

```yaml
name: CI

on:
  push:
    branches: [main]
  pull_request:

jobs:
  test:
    runs-on: macos-latest
    steps:
      - uses: actions/checkout@v4
      - name: Run tests
        run: make test
      - name: Shellcheck
        run: |
          brew install shellcheck
          make lint
      - name: Validate workflow plist
        run: plutil -lint info.plist
      - name: Build the bundle
        run: make package
```

Create `.github/workflows/release.yml`:

```yaml
name: Release

on:
  push:
    tags: ['v*']

permissions:
  contents: write

jobs:
  release:
    runs-on: macos-latest
    steps:
      - uses: actions/checkout@v4
      - name: Run tests
        run: make test
      - name: Build the bundle
        run: make package
      - name: Attach to release
        uses: softprops/action-gh-release@v2
        with:
          files: build/Xcode-Cleanup.alfredworkflow
          generate_release_notes: true
```

Create `LICENSE`:

```
MIT License

Copyright (c) 2026 Xcode Cleanup for Alfred contributors

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

- [ ] **Step 4: Verify**

Run:

```bash
make test && make lint && make package && \
  test -f README.md && test -f .github/workflows/ci.yml && test -f .github/workflows/release.yml && \
  echo VERIFIED
```

Expected: the full suite passes, the bundle builds, and `VERIFIED` prints.

- [ ] **Step 5: Commit**

```bash
git add README.md LICENSE .github
git commit -m "docs: add README, CI and release automation"
```

---

## Final verification

After Task 9, run the end-to-end check on the real machine:

- [ ] `make test` — full suite green.
- [ ] `make lint` — no shellcheck findings.
- [ ] `make link`, then `xcl` in Alfred renders the target list with counts.
- [ ] `DRY_RUN=1 ./scripts/xcl-run.sh all` lists deletions and removes nothing; confirm `~/Library/Developer/Xcode/DerivedData` still exists afterwards.
- [ ] `xq` in Alfred with Xcode running quits it and posts a notification naming the helper count.
- [ ] `xcl` → DerivedData with Xcode running: the row reads "Quit Xcode & clean DerivedData", and running it quits Xcode before deleting.
- [ ] `make package && unzip -Z1 build/Xcode-Cleanup.alfredworkflow` — contains `info.plist`, `icon.png`, `scripts/`, and nothing else.

## Notes for the implementer

- **The plan deviates from the spec in two places.**
  1. The spec wires scripts as Alfred "External Script" objects; the plan uses a one-line inline bash (`./scripts/xcl-filter.sh`) instead. The intent is identical — all logic stays in diffable `.sh` files — but it avoids depending on Alfred's internal encoding for the External Script type, which is undocumented and has differed between versions.
  2. The spec's layout has an `icons/` directory with one PNG per row. The plan puts an emoji in each row title instead (field 7 of the target table) and ships a single `icon.png` for the workflow. Same visual result as the approved mockup, thirteen fewer binary files in the repo, and nothing to keep in sync when a target is added.
- **Two `set -e` traps are already defused in the code below; do not "simplify" them back.** `[ cond ] && continue` returns 1 when the condition is false, which `set -e` treats as fatal — every skip in a loop uses `if ... then continue; fi`. And `set -Eeuo pipefail` in `xcl-filter.sh` needs the `-E`, or the `ERR` trap is not inherited by `main` and Alfred gets empty output instead of an error row.
- **`common.sh` is sourced, so it must never call `set`.** The test runner sources it directly; turning on `set -e` there would abort the runner on the first deliberately-failing assertion.
- **`bundleid` and `webaddress` in `info.plist` assume `github.com/start/alfred-xcode-workflow`.** Change both to the real publishing account before the first release; the bundleid is what Alfred uses to recognise updates, so changing it later orphans existing installs.
- **Test counts in each "Expected: PASS" line are cumulative** across all case files. If you add assertions, the numbers shift — that is fine, the pass/fail verdict is what matters.
