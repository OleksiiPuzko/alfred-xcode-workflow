# The script filter's rendered list.

_fixture="$(make_fixture_home)"
mkdir -p "$_fixture/Library/Developer/Xcode/DerivedData/AppOne-aaa"
: > "$_fixture/Library/Developer/Xcode/DerivedData/AppOne-aaa/info.plist"
mkdir -p "$_fixture/Library/Developer/Xcode/Archives/2026-09-01/App.xcarchive"
mkdir -p "$_fixture/Library/Caches/org.swift.swiftpm"

# Invoked as a subprocess with env-var prefixes throughout this file, so it
# never sources common.sh into the runner's own shell - the `( ... )`-vs-
# function-wrapper subshell hazard that the `local`-scoped wrapper below
# guards against does not apply to these calls themselves. The wrapper is
# still used, per this project's established case-file shape, so the
# scratch variables below (`_quiet`, `_busy`, `_empty`) are `local` and
# cannot leak into case files sourced after this one.
_run_filter() {
  XCODE_CLEAN_HOME="$_fixture" \
  XCODE_CLEAN_FAKE_XCODE_RUNNING="$1" \
  bash "$REPO_ROOT/scripts/xcl-filter.sh"
}

_xcl_filter_cases() {
  local _quiet _busy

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

  it "with Xcode quiet the clean-everything title is plain"
  assert_contains "$_quiet" '"title":"🧹 Clean everything"'

  it "archives appears as its own row"
  assert_contains "$_quiet" '"uid":"archives"'

  it "archives carries the dSYM warning"
  assert_contains "$_quiet" 'dSYMs'

  it "archives title is asserted character-for-character"
  assert_contains "$_quiet" '"title":"🗄 Archives (dSYMs)"'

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

  # A bare "Quit Xcode" in the title is not enough: the row has to say what
  # happens when Xcode will not go away, because the honest answer ("nothing
  # gets cleaned") is the opposite of what a force-quit ladder would do and
  # is what protects unsaved work.
  it "with Xcode running the quit rows say what happens if Xcode refuses"
  assert_contains "$_busy" "cleans nothing if it won't"

  it "the DerivedData quit row carries that warning on its own subtitle"
  assert_contains "$_busy" '"title":"📦 Quit Xcode & clean DerivedData","subtitle":"1 project folder - asks Xcode to quit, cleans nothing if it won'"'"'t"'

  it "the SPM row is unaffected by Xcode running"
  assert_contains "$_busy" '"title":"📚 SPM cache"'
}
_xcl_filter_cases

# The empty-home cases pin XCODE_CLEAN_SIMCTL_AVAILABLE=0 alongside
# XCODE_CLEAN_HOME and XCODE_CLEAN_FAKE_XCODE_RUNNING. Without it,
# `target_exists simulator-unavailable` asks the real `xcrun` on PATH
# regardless of XCODE_CLEAN_HOME, so on any machine with Xcode installed
# (including CI) the present-target count would never reach zero and the
# "Nothing to clean" branch would never render - making this assertion
# unreachable rather than merely untested.
_xcl_filter_empty_home_case() {
  local _empty

  it "an empty home still emits valid JSON"
  _empty="$(mktemp -d "${TMPDIR:-/tmp}/xcodeclean-empty.XXXXXX")"
  XCODE_CLEAN_HOME="$_empty" XCODE_CLEAN_FAKE_XCODE_RUNNING=0 \
    XCODE_CLEAN_SIMCTL_AVAILABLE=0 \
    bash "$REPO_ROOT/scripts/xcl-filter.sh" > "$_empty/out.json"
  assert_ok python3 -m json.tool "$_empty/out.json"

  it "an empty home says there is nothing to clean"
  assert_contains "$(cat "$_empty/out.json")" "Nothing to clean"

  rm -rf "$_empty"
}
_xcl_filter_empty_home_case

# Covers present_all == 0 with archives_present == 1: a home with only
# Archives present and nothing else. make_fixture_home is not used here
# because it always creates an (empty but existing) DerivedData directory,
# and target_exists only checks for existence - an empty DerivedData dir
# would still count as a present in_all target and defeat the scenario.
# XCODE_CLEAN_SIMCTL_AVAILABLE=0 keeps simulator-unavailable (also
# in_all=yes) from counting as present too, so present_all is genuinely 0.
_xcl_filter_archives_only_case() {
  local _archives_only

  it "only archives present still emits valid JSON"
  _archives_only="$(mktemp -d "${TMPDIR:-/tmp}/xcodeclean-archivesonly.XXXXXX")"
  mkdir -p "$_archives_only/Library/Developer/Xcode/Archives/2026-09-01/App.xcarchive"
  XCODE_CLEAN_HOME="$_archives_only" XCODE_CLEAN_FAKE_XCODE_RUNNING=0 \
    XCODE_CLEAN_SIMCTL_AVAILABLE=0 \
    bash "$REPO_ROOT/scripts/xcl-filter.sh" > "$_archives_only/out.json"
  assert_ok python3 -m json.tool "$_archives_only/out.json"

  it "only archives present still shows the archives row"
  assert_contains "$(cat "$_archives_only/out.json")" '"uid":"archives"'

  it "only archives present omits the clean-everything row"
  assert_not_contains "$(cat "$_archives_only/out.json")" '"arg":"all"'

  rm -rf "$_archives_only"
}
_xcl_filter_archives_only_case

# The selective rows: shown only when they have something to clean, and
# counted by what they would delete.
_xcl_filter_selective_case() {
  local _s _out _dd
  _s="$(make_fixture_home)"
  _dd="$_s/Library/Developer/Xcode/DerivedData"
  mkdir -p "$_s/Repo/A.xcworkspace" "$_dd/Live-aaa" "$_dd/Gone-bbb"
  printf '<key>WorkspacePath</key>\n<string>%s</string>\n' "$_s/Repo/A.xcworkspace" > "$_dd/Live-aaa/info.plist"

  it "with only a live project there is no orphans row"
  _out="$(XCODE_CLEAN_HOME="$_s" XCODE_CLEAN_FAKE_XCODE_RUNNING=0 XCODE_CLEAN_SIMCTL_AVAILABLE=0 \
    bash "$REPO_ROOT/scripts/xcl-filter.sh")"
  assert_not_contains "$_out" '"uid":"dd-orphans"'

  it "without caches there is no compilation caches row"
  assert_not_contains "$_out" '"uid":"dd-caches"'

  it "without old builds there is no old DeviceSupport row"
  assert_not_contains "$_out" '"uid":"devicesupport-old"'

  printf '<key>WorkspacePath</key>\n<string>%s</string>\n' "$_s/Gone/A.xcworkspace" > "$_dd/Gone-bbb/info.plist"
  mkdir -p "$_dd/CompilationCache.noindex" "$_dd/ModuleCache.noindex"
  mkdir -p "$_s/Library/Developer/Xcode/iOS DeviceSupport/iPhone17,1 27.0 (24A437)" \
           "$_s/Library/Developer/Xcode/iOS DeviceSupport/iPhone17,1 27.2.1 (24B156)"
  mkdir -p "$_s/Library/Developer/XcodeBuildMCP/logs"
  _out="$(XCODE_CLEAN_HOME="$_s" XCODE_CLEAN_FAKE_XCODE_RUNNING=0 XCODE_CLEAN_SIMCTL_AVAILABLE=0 \
    bash "$REPO_ROOT/scripts/xcl-filter.sh")"
  printf '%s' "$_out" > "$_s/out.json"

  it "the selective list is valid JSON"
  assert_ok python3 -m json.tool "$_s/out.json"

  it "the orphans row counts the gone project"
  assert_contains "$_out" '"title":"🧟 DerivedData orphans","subtitle":"1 folder"'

  it "the compilation caches row counts both caches"
  assert_contains "$_out" '"title":"🗜 Compilation caches","subtitle":"2 folders"'

  it "the old DeviceSupport row counts the replaced build"
  assert_contains "$_out" '"title":"📱 Old DeviceSupport builds","subtitle":"1 old build"'

  it "the XcodeBuildMCP row is shown"
  assert_contains "$_out" '"uid":"xcodebuildmcp"'

  it "with Xcode running the compilation caches row offers to quit it"
  _out="$(XCODE_CLEAN_HOME="$_s" XCODE_CLEAN_FAKE_XCODE_RUNNING=1 XCODE_CLEAN_SIMCTL_AVAILABLE=0 \
    bash "$REPO_ROOT/scripts/xcl-filter.sh")"
  assert_contains "$_out" '"title":"🗜 Quit Xcode & clean Compilation caches"'

  it "with Xcode running the orphans row does not quit it"
  assert_contains "$_out" '"title":"🧟 DerivedData orphans"'
}
_xcl_filter_selective_case
