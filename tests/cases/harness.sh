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
