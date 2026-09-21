# The destructive chokepoint. These are the tests that matter.

_fixture="$(make_fixture_home)"

# DRY_RUN=1 safe_rm "$path" is a command-prefix assignment on a shell
# function, not an external command: bash's default mode restores DRY_RUN
# afterwards, but that is not guaranteed under every shell mode. These
# helpers give the assertions below a deterministic, local-scoped DRY_RUN
# instead of relying on prefix-assignment semantics.
_dry_run_safe_rm() { local DRY_RUN=1; safe_rm "$1"; }
_dry_run_trash_path() { local DRY_RUN=1; trash_path "$1"; }

_safe_rm_cases() {
  local XCODE_CLEAN_HOME="$_fixture"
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
  _dry_run_safe_rm "$_dd"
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
  _dry_run_trash_path "$_arch"
  assert_exists "$_arch"

  it "trash_path refuses a non-target path"
  mkdir -p "$XCODE_CLEAN_HOME/Documents/keepme"
  assert_fails trash_path "$XCODE_CLEAN_HOME/Documents/keepme"

  rm -rf "$_outside"
}
_safe_rm_cases
