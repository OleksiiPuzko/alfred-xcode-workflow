# Target table and path resolution.

_fixture="$(make_fixture_home)"

# NOTE: deliberately not wrapped in a `( ... )` subshell. `_pass`/`_fail`
# (defined in tests/run.sh) mutate TESTS_PASSED/TESTS_FAILED in the test
# runner's process; a subshell would fork, and those mutations would be
# lost when it exits, letting failures inside it vanish from the final
# tally and exit code. Exporting XCODE_CLEAN_HOME at file scope is safe:
# every other test file sets/exports its own fixture home before using it.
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

it "target_exists reports simulator-unavailable present when the seam forces it"
XCODE_CLEAN_SIMCTL_AVAILABLE=1 assert_ok target_exists simulator-unavailable

it "target_exists reports simulator-unavailable absent when the seam forces it"
XCODE_CLEAN_SIMCTL_AVAILABLE=0 assert_fails target_exists simulator-unavailable
