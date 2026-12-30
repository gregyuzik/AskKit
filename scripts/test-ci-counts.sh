#!/bin/bash
# The self-test of scripts/ci.sh's pass counts. It runs `ci.sh test` and
# `ci.sh test-ios` against stand-ins for swift, xcodebuild and xcrun, and for
# the push gate's step helpers, so it needs no toolchain, simulator or gate,
# and `scripts/ci.sh checks` runs it, on CI too.
#
# What it holds ci.sh to (the floors' comments there say why):
# - Without PREPUSH_LIB, a test function counts once, however many arguments
#   it takes, against SWIFT_TEST_FUNCTIONS_FLOOR and IOS_TEST_FUNCTIONS_FLOOR.
# - With it, the gate's own helper counts each argument of a parameterized
#   test, against SWIFT_TEST_FLOOR and IOS_TEST_FLOOR, and the count is never
#   under the per-function one.
# - A count that is missing, garbled or left by an earlier run, or one from a
#   helper that isn't there, fails the step, and no count is written for the
#   gate's record ($GATE_CHECK_PASSED).
# - A build whose localized keys aren't in the catalogs, or that wrote none for
#   scripts/check-strings.py to read, fails `test` too.
#
# Standalone: ./scripts/test-ci-counts.sh
set -euo pipefail

cd "$(dirname "$0")/.."
repo=$PWD

say() { echo "test-ci-counts: $*" >&2; }

floor() { # name
  local v
  v=$(sed -n "s/^$1=//p" scripts/ci.sh)
  case "$v" in
    ''|*[!0-9]*) say "scripts/ci.sh sets no whole-number $1"; exit 1 ;;
  esac
  printf '%s\n' "$v"
}
swift_floor=$(floor SWIFT_TEST_FLOOR)
swift_fn_floor=$(floor SWIFT_TEST_FUNCTIONS_FLOOR)
ios_floor=$(floor IOS_TEST_FLOOR)
ios_fn_floor=$(floor IOS_TEST_FUNCTIONS_FLOOR)

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
bin=$tmp/bin ctl=$tmp/ctl work=$tmp/work
events=$work/logs/swift-test.events.jsonl
mkdir -p "$bin" "$ctl" "$tmp/lib"

# swift test: its arguments to ctl/swift.args, one a line, ctl/swift.out as
# its output, ctl/stream to the --event-stream-output-path it names, when there
# is a ctl/stream, and the keys in ctl/keys to its --scratch-path.
cat >"$bin/swift" <<'EOF'
#!/bin/bash
printf '%s\n' "$@" >"$STUB_CTL/swift.args"
while [ "$#" -gt 0 ]; do
  if [ "$1" = --event-stream-output-path ] && [ -f "$STUB_CTL/stream" ]; then cp "$STUB_CTL/stream" "$2"; fi
  if [ "$1" = --scratch-path ]; then mkdir -p "$2"; cp -R "$STUB_CTL/keys" "$2/keys"; fi
  shift
done
cat "$STUB_CTL/swift.out"
EOF
# xcodebuild test-without-building: a result bundle at -resultBundlePath,
# holding ctl/summary.json, which the xcrun stand-in prints, and ctl/count,
# which the helper stand-in prints, when there is a ctl/count.
cat >"$bin/xcodebuild" <<'EOF'
#!/bin/bash
while [ "$#" -gt 0 ]; do
  if [ "$1" = -resultBundlePath ]; then
    mkdir -p "$2"
    cp "$STUB_CTL/summary.json" "$2/summary.json"
    if [ -f "$STUB_CTL/count" ]; then cp "$STUB_CTL/count" "$2/count"; fi
  fi
  shift
done
EOF
# xcrun: `xcresulttool get test-results summary --path <bundle> --compact`
# alone.
cat >"$bin/xcrun" <<'EOF'
#!/bin/bash
if [ "$*" != "xcresulttool get test-results summary --path ${6:-} --compact" ]; then
  echo "xcrun stand-in: no stand-in for xcrun $*" >&2
  exit 1
fi
cat "$6/summary.json"
EOF
chmod +x "$bin/swift" "$bin/xcodebuild" "$bin/xcrun"

# A build's localized keys, as the compiler writes them: a key of each catalog's
# own, and in AskUI <key> as well when there is one.
swift_keys() { # [key]
  rm -rf "$ctl/keys"
  mkdir -p "$ctl/keys"
  python3 -I -c '
import json, os, sys
folder, repo, extra = sys.argv[1], sys.argv[2], sys.argv[3:]
for target, more in ("AskActions", []), ("AskCore", []), ("AskUI", extra):
    with open(f"{repo}/Sources/{target}/Resources/Localizable.xcstrings", encoding="utf-8") as catalog:
        keys = [min(json.load(catalog)["strings"]), *more]
    with open(f"{folder}/{target}.stringsdata", "w", encoding="utf-8") as compiled:
        json.dump({"source": f"{repo}/Sources/{target}/A.swift",
                   "tables": {"Localizable": [{"key": key} for key in keys]}}, compiled)' "$ctl/keys" "$repo" "$@"
}
swift_keys

# The gate's helpers, as the stand-ins above feed them: the event stream's
# text, and the bundle's ctl/count, are the count each prints. Neither file
# there fails, as the gate's own helpers fail with no source.
# shellcheck disable=SC2016 # the helpers' text, for sh to read
helpers='gate_swift_testing_passed() { [ -f "$1" ] || { echo "stand-in: no event stream at $1" >&2; return 1; }; cat "$1"; }
gate_xcresult_passed() { [ -f "$1/count" ] || { echo "stand-in: no count in $1" >&2; return 1; }; cat "$1/count"; }'

# What `swift test` prints: two runs, summed to <run> tests, and <skipped>
# tests skipped, as a test skips whose `.enabled(if:)` or `.disabled(if:)`
# condition says so.
swift_out() { # run skipped
  local i=0
  {
    echo "Test run with 4 tests in 2 suites passed after 0.100 seconds."
    while [ "$i" -lt "$2" ]; do
      echo "- Test conditional$i() skipped: \"Its condition is off.\""
      i=$((i + 1))
    done
    echo "Test run with $(($1 - 4)) tests in 9 suites passed after 1.000 seconds."
  } >"$ctl/swift.out"
}

failed=0 cases=0
# One case: ci.sh <step> with the lib as <lib> says (off: no PREPUSH_LIB;
# helpers: the stand-ins; empty: a helpers file defining neither; none: no
# helpers file), and either the count it has to write or `fail`, when it has
# to fail and write none.
check() { # name lib step want
  local rc=0 got lib_env=()
  cases=$((cases + 1))
  rm -f "$tmp/lib/prepush-steps.sh" "$tmp/passed"
  case "$2" in
    off) ;;
    helpers) printf '%s\n' "$helpers" >"$tmp/lib/prepush-steps.sh" ;;
    empty) echo '# no helpers here' >"$tmp/lib/prepush-steps.sh" ;;
    none) ;;
    *) say "no lib '$2'"; exit 1 ;;
  esac
  [ "$2" = off ] || lib_env=("PREPUSH_LIB=$tmp/lib/prepush-lib.sh")
  env -u CI -u GITHUB_ACTIONS -u PREPUSH_LIB -u ASKKIT_SIM_2 \
    PATH="$bin:$PATH" STUB_CTL="$ctl" ASKKIT_CI_WORK="$work" GATE_CHECK_PASSED="$tmp/passed" \
    ASKKIT_SIM=stand-in ASKKIT_TESTS_BUILT=1 ${lib_env[@]+"${lib_env[@]}"} \
    "$repo/scripts/ci.sh" "$3" >"$tmp/out" 2>&1 || rc=$?
  got=$(cat "$tmp/passed" 2>/dev/null) || got=
  if [ "$4" = fail ]; then
    if [ "$rc" = 0 ]; then
      bad "$1: passed, and should have failed"
    elif [ -n "$got" ]; then
      bad "$1: failed, but wrote $got as its count for the gate's record"
    fi
  elif [ "$rc" != 0 ]; then
    bad "$1: failed (exit $rc), and should have written $4"
  elif [ "$got" != "$4" ]; then
    bad "$1: wrote ${got:-no count}, not $4"
  fi
}
bad() {
  say "✗ $*"
  sed 's/^/    /' "$tmp/out" >&2
  failed=$((failed + 1))
}
# Whether ci.sh's last `swift test` asked for the event stream at $events.
asked_for_stream() {
  grep -qF -- "--event-stream-output-path $events --event-stream-version 6.4 " <<<"$(tr '\n' ' ' <"$ctl/swift.args")"
}

# `ci.sh test`
rm -f "$ctl/stream"
swift_out $((swift_fn_floor + 2)) 1
check "test, no lib: each function once, less the skipped" off test $((swift_fn_floor + 1))
if grep -q -- --event-stream "$ctl/swift.args"; then
  say "✗ test, no lib: asked swift test for an event stream, which nothing reads"
  failed=$((failed + 1))
fi
swift_keys "a key no catalog has"
check "test, no lib: a localized key no catalog has" off test fail
rm -f "$ctl/keys/"*
check "test, no lib: a build that wrote no keys" off test fail
swift_keys
swift_out $((swift_fn_floor - 1)) 0
check "test, no lib: under SWIFT_TEST_FUNCTIONS_FLOOR" off test fail

swift_out 100 0
echo $((swift_floor + 10)) >"$ctl/stream"
check "test, lib: each argument" helpers test $((swift_floor + 10))
if ! asked_for_stream; then
  say "✗ test, lib: didn't ask swift test for its event stream at $events"
  failed=$((failed + 1))
fi
swift_out $((swift_floor + 3)) 1
echo 5 >"$ctl/stream"
check "test, lib: never under each function once" helpers test $((swift_floor + 2))
swift_out 100 0
echo $((swift_floor - 1)) >"$ctl/stream"
check "test, lib: under SWIFT_TEST_FLOOR" helpers test fail
# Each function once clears the floor in the cases below, so a ci.sh that
# fell back to it, rather than failing, would pass them.
swift_out $((swift_floor + 3)) 0
echo 12a >"$ctl/stream"
check "test, lib: a count that isn't a number" helpers test fail
rm -f "$ctl/stream"
check "test, lib: no event stream" helpers test fail
mkdir -p "$(dirname "$events")"
echo $((swift_floor + 50)) >"$events"
check "test, lib: only an earlier run's event stream" helpers test fail
echo $((swift_floor + 10)) >"$ctl/stream"
check "test, lib: no helpers file beside PREPUSH_LIB" none test fail
check "test, lib: a helpers file without the helper" empty test fail

# `ci.sh test-ios`
rm -f "$ctl/count"
echo "{\"passedTests\": $((ios_fn_floor + 1)), \"devicesAndConfigurations\": [{\"passedTests\": $((ios_fn_floor + 9))}]}" >"$ctl/summary.json"
check "test-ios, no lib: the summary's passedTests" off test-ios $((ios_fn_floor + 1))
echo '{"devicesAndConfigurations": []}' >"$ctl/summary.json"
check "test-ios, no lib: a summary with no passedTests" off test-ios fail
echo "{\"passedTests\": $((ios_fn_floor - 1))}" >"$ctl/summary.json"
check "test-ios, no lib: under IOS_TEST_FUNCTIONS_FLOOR" off test-ios fail

echo '{"passedTests": 100}' >"$ctl/summary.json"
echo $((ios_floor + 5)) >"$ctl/count"
check "test-ios, lib: each argument" helpers test-ios $((ios_floor + 5))
echo "{\"passedTests\": $((ios_floor + 7))}" >"$ctl/summary.json"
echo 3 >"$ctl/count"
check "test-ios, lib: never under the summary's passedTests" helpers test-ios $((ios_floor + 7))
echo '{"passedTests": 100}' >"$ctl/summary.json"
echo $((ios_floor - 1)) >"$ctl/count"
check "test-ios, lib: under IOS_TEST_FLOOR" helpers test-ios fail
# The summary's passedTests clears the floor below, as in `test`'s.
echo "{\"passedTests\": $((ios_floor + 3))}" >"$ctl/summary.json"
echo x >"$ctl/count"
check "test-ios, lib: a count that isn't a number" helpers test-ios fail
rm -f "$ctl/count"
check "test-ios, lib: no count from the helper" helpers test-ios fail
echo $((ios_floor + 5)) >"$ctl/count"
check "test-ios, lib: no helpers file beside PREPUSH_LIB" none test-ios fail

if [ "$failed" != 0 ]; then
  say "$failed of $cases cases failed (and any said above)"
  exit 1
fi
say "$cases cases passed"
