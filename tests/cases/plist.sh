# The Alfred workflow definition.

_plist_cases() {
  local _s _missing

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
}
_plist_cases
