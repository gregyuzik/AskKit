#!/bin/bash
# The checks, tests and builds a change to AskKit has to pass, defined once.
# CI (.github/workflows/ci.yml) runs one step per job, and the push gate
# (scripts/git-hooks/pre-push) runs them in order, cheapest first, so the two
# gates can't drift apart.
#
# usage: scripts/ci.sh [step]
#   checks           shellcheck, the test steps' counts against stand-ins,
#                    actionlint and zizmor, swiftlint, the strings' lookups
#                    and count keys, the code README.md, docs/ADOPTING.md,
#                    docs/EVALUATING.md and docs/ACTIONS.md show against its
#                    files in Tests/AskCrossPostureTests, and the project file's
#   test             `swift test`, cold, with a minimum pass count, a warning
#                    check and the compiler's localized keys against the
#                    catalogs
#   api              the public API against the newest release tag, less the
#                    breaks .github/api-breakage-allowlist.txt lists
#   build-release    a Release build, for this Mac, of a package that depends on
#                    AskKit and calls it as Tests/AskCrossPostureTests does
#   build-ios-tests  the package's tests, built for an iPhone 18 Pro simulator
#   test-ios         those tests, run on it
#   build-ui-smoke   the demo's UI tests, built for an iPhone 18 Pro simulator
#   ui-smoke [T...]  those tests, run on it (split over it and $ASKKIT_SIM_2
#                    when that is set), or only the tests T names, such as
#                    AskScreenSmokeTests/<test>; ASKKIT_UI_REPEAT=N runs
#                    each N times
#   build DEST       the package for one xcodebuild destination
#   builds           the package for all eight destinations
#   destinations     those eight, one per line: CI's build matrix and
#                    scripts/soft-deprecation-check.sh read them
#   demo             the demo's three apps and its UI-test bundle
#   all              checks, test, api, build-release, builds and demo: the
#                    default, what CI runs (one job each), and what the push
#                    gate runs with no PREPUSH_LIB. With one it adds build-ios-tests and
#                    build-ui-smoke, and runs no simulator.
#
# Needs Xcode 27.3 or later and Python 3, plus
# `brew install swiftlint shellcheck actionlint zizmor`.
#
# Logs, the cold builds' scratch and DerivedData go under $ASKKIT_CI_WORK: by
# default $RUNNER_TEMP/askkit-ci on CI and ${TMPDIR}askkit-ci elsewhere. A step
# that fails names the log to read. Runs at once, of one checkout or of two,
# write the same logs there: give each an ASKKIT_CI_WORK of its own.
#
# The iOS steps build and test for the simulator whose UDID is in $ASKKIT_SIM,
# such as the seat a hold printed, or else for one named iPhone 18 Pro. With a
# second iPhone's UDID in $ASKKIT_SIM_2, ui-smoke splits the whole suite over
# the two.
# test-ios and ui-smoke run their build step first, so a run by hand never
# tests what an earlier build left, unless ASKKIT_TESTS_BUILT=1 says it just
# ran, so a caller can build before it takes a seat and compile nothing while
# it holds one.
#
# `test` and `test-ios`, once every check of theirs has passed, write how many
# tests passed to the file $GATE_CHECK_PASSED names, when it names one: the
# push gate's, for its record of the run. Any other run writes none. With
# PREPUSH_LIB they count each argument of a parameterized test apart, with the
# gate's own helpers, against floors of their own (`lib_count`, and the
# floors' comments); scripts/test-ci-counts.sh, in `checks`, holds them to it.
set -euo pipefail

cd "$(dirname "$0")/.."

# SwiftPM checks out dependencies through git, and a GIT_DIR inherited from a
# git hook, which exports one, breaks every checkout before anything compiles.
# The symptom is a pass count of zero, not a checkout error.
unset GIT_DIR GIT_WORK_TREE

say() { echo "ci: $*" >&2; }
fail() { say "$*"; exit 1; }

usage() {
  awk 'NR > 1 && /^#/ { sub(/^# ?/, ""); print; next } NR > 1 { exit }' "$0"
}

# The five platforms on the simulator or the Mac, then the iOS, visionOS and
# watchOS devices. Everything before the device legs builds only the simulator
# side of a `targetEnvironment(simulator)` check, and the device side is what
# every shipping app and every archive compiles. The watchOS leg builds arm64
# alone: at a deployment target of 27 Xcode drops arm64_32, the 32-bit-`Int`
# slice, from `ARCHS_STANDARD`.
#
# The one list: the push gate builds it, and CI's build matrix and
# scripts/soft-deprecation-check.sh read it from `ci.sh destinations`, so a
# destination added here is built by all three.
destinations=(
  "generic/platform=iOS Simulator"
  "generic/platform=macOS"
  "generic/platform=visionOS Simulator"
  "generic/platform=tvOS Simulator"
  "generic/platform=watchOS Simulator"
  "generic/platform=iOS"
  "generic/platform=visionOS"
  "generic/platform=watchOS"
)

# Answered before anything below, which wants a work directory: CI asks for the
# destinations from a Linux runner with no Xcode.
case "${1:-}" in
  -h|--help) usage; exit 0 ;;
  destinations)
    [ "$#" -le 1 ] || fail "usage: scripts/ci.sh destinations"
    printf '%s\n' "${destinations[@]}"; exit 0 ;;
esac

if [ -n "${ASKKIT_CI_WORK:-}" ]; then
  work=$ASKKIT_CI_WORK
elif [ -n "${RUNNER_TEMP:-}" ]; then
  work="$RUNNER_TEMP/askkit-ci"
else
  work="${TMPDIR:?set TMPDIR or ASKKIT_CI_WORK}"
  work="${work%/}/askkit-ci"
fi
work=${work%/}
# The cold builds' folders are made and deleted under this path, so it has to be
# absolute and at least two levels deep: an empty or mistyped variable can't aim
# that at something this script doesn't own.
case "$work" in
  /?*/?*) ;;
  *) fail "ASKKIT_CI_WORK has to be an absolute path two levels deep or more, not '$work'" ;;
esac
derived="$work/derived"
logs="$work/logs"
mkdir -p "$logs"

# A folder of this run's own for a cold build, in the caller's `scratch`, gone
# when the script exits. Every checkout's runs share $work, and two that built
# in one folder failed as the second emptied it under the first (`rm: Directory
# not empty`).
scratches=()
trap 'rm -rf ${scratches[@]+"${scratches[@]}"}' EXIT
make_scratch() { # name
  scratch=$(mktemp -d "$work/$1.XXXXXX")
  scratches+=("$scratch")
}

# Runs a command with its output in a log. On CI the output streams too, since
# the job's console is the only place anyone reads it. Elsewhere it stays in the
# log, so the gate prints only what failed.
logged() { # log command...
  local log=$1
  shift
  if [ -n "${CI:-}" ]; then
    "$@" 2>&1 | tee "$log"
  else
    "$@" >"$log" 2>&1
  fi
}

# Zero warnings, counted by path rather than by diagnostic tag. Not by `[#Tag]`
# suffix, because an untagged warning isn't always the toolchain's: "string
# interpolation produces a debug description for an optional value" carries no
# tag, and it is the `\(error)` class AskKit's rule against describing an error
# exists to catch. Matching what points at AskKit keeps the toolchain's noise
# out without excusing a family of real warnings.
#
# A warning is AskKit's when its line names any of these:
# - a file under Sources/, Tests/ or Demo/, of any kind: a String Catalog, the
#   demo's asset catalog and Info.plist, and the demo's project are spelled by
#   path as a Swift file is;
# - Package.swift;
# - a macro's expansion buffer (`@__swiftmacro_…`), which sits in a temporary
#   directory but is always one of AskKit's own declarations expanded, since
#   nothing else is compiled here;
# - one of AskKit's targets, `(in target '…' from project 'AskKit')` or
#   `'AskKitDemo'`, the way the build system names a warning about a target's
#   settings rather than a file;
# - the package by its SwiftPM identity, the checkout's directory name in lower
#   case, the way SwiftPM names a warning about the manifest ("found 1 file(s)
#   which are unhandled"), whose paths follow on lines of their own.
# What's left names no file or target of AskKit's: a linker or tool line, the
# toolchain's own.
#
# The compiler reports a warning only for a file it compiles, so an incremental
# build shows the warnings of the files that changed, not of the tree. CI's
# builds are cold. The push gate's keep their DerivedData between pushes, so it
# counts these steps' output for warnings too, and a run that printed one
# leaves that DerivedData marked: the next run starts it empty, and the warning
# shows again until it is fixed. A warning only this matcher sees (the
# manifest's, by package identity) still fails the step, but leaves the
# DerivedData unmarked.
package_identity=$(basename "$(pwd -P)" | tr '[:upper:]' '[:lower:]')
warnings_in() { # log
  { grep -E 'warning: ' "$1" || true; } | awk -v package="warning: '$package_identity': " '
    /(^|[^[:alnum:]_.-])(Sources|Tests|Demo)\// || /(^|[^[:alnum:]_.-])Package\.swift/ ||
    /@__swiftmacro_/ || /\(in target .* from project .AskKit(Demo)?.\)/ ||
    index($0, package)'
}

no_warnings() { # log what
  local found
  found=$(warnings_in "$1")
  [ -z "$found" ] && return 0
  say "$(printf '%s\n' "$found" | wc -l | tr -d ' ') warning(s) $2 — $1"
  printf '%s\n' "$found" >&2
  return 1
}

# The UDID of an available simulator with this name: one on the runtime that
# matches the selected Xcode's SDK first, a booted one next. By UDID, because
# xcodebuild refuses a `name=` destination that two simulators share, and by
# SDK, because an image can carry newer runtimes than the selected Xcode runs.
simulator() { # name
  local sdk
  sdk=$(xcrun --sdk iphonesimulator --show-sdk-version)
  xcrun simctl list devices available -j | python3 -I -c '
import json, re, sys
name, sdk = sys.argv[1], sys.argv[2].split(".")[:2]
found = []
for runtime, devices in json.load(sys.stdin)["devices"].items():
    version = re.findall(r"\d+", runtime.rsplit(".", 1)[-1])[:2]
    found += [(version != sdk, d["state"] != "Booted", d["udid"]) for d in devices if d["name"] == name]
if not found:
    sys.exit("ci: no available simulator named " + name)
print(min(found)[2])' "$1" "$sdk"
}

step_checks() {
  # Shellcheck first: a gate with a broken conditional doesn't error, it stops
  # gating.
  ./scripts/check-shell.sh
  # The test steps' counts and floors, against stand-ins: a count read wrong
  # passes a suite that stopped running, and only a test run would show it.
  say "the test steps' counts"
  ./scripts/test-ci-counts.sh || fail "scripts/test-ci-counts.sh: the test steps' counts aren't what they have to be (above)"
  workflows
  command -v swiftlint >/dev/null 2>&1 || fail "swiftlint isn't installed (brew install swiftlint)"
  # `.swiftlint.yml` disables the size and judgment rules this codebase breaks
  # on purpose, so a clean tree prints nothing and any output is a new
  # violation.
  say "swiftlint --strict"
  swiftlint lint --strict --quiet || fail "swiftlint found violations"
  # The catalogs themselves, their translations, placeholders, plurals and
  # format, are graded by the push gate's shared checker (`gate_catalogs`),
  # which reads catalogs alone and which CI can't run. A host's checks never
  # read a package's source, so what AskKit's code asks of its catalogs is
  # checked here: each lookup in its own target's bundle and catalog, both
  # catalogs there, a count key varying by plural, "this device" by device, and
  # no key nobody looks up.
  say "String lookups and count keys"
  python3 -I scripts/check-strings.py || fail "scripts/check-strings.py found problems in the strings (above)"
  # README.md's Adopt section shows ReadmeDomain.swift and
  # ReadmeAssistantDomain.swift, docs/ADOPTING.md SpotlightLibrary.swift,
  # docs/EVALUATING.md LibraryAnswers.swift and docs/ACTIONS.md
  # LibraryActions.swift, which the package's tests compile. An adopter copies
  # the code a page shows, so it has to be the code that builds, and nothing
  # else compares the two.
  say "The samples in README.md, docs/ADOPTING.md, docs/EVALUATING.md and docs/ACTIONS.md"
  python3 -I scripts/check-readme-sample.py ||
    fail "the code README.md, docs/ADOPTING.md, docs/EVALUATING.md or docs/ACTIONS.md shows isn't its file's in Tests/AskCrossPostureTests word for word (above)"
  project_files
}

# The workflows, the setup action and Dependabot's config: they decide what CI
# proves, and a pull request's code runs inside them. actionlint checks the
# workflows' syntax and expressions, and ShellCheck's their `run:` scripts.
# zizmor looks for the ways a pull request reaches further than it should: an
# expression spliced into a script, a token left in the checkout, an action
# not pinned to a commit, a write to an environment file, a Dependabot update
# with no cooldown. Offline, so it reads only the files, the push gate's run
# needs no token, and both gates read the same thing.
workflows() {
  command -v actionlint >/dev/null 2>&1 || fail "actionlint isn't installed (brew install actionlint)"
  command -v zizmor >/dev/null 2>&1 || fail "zizmor isn't installed (brew install zizmor)"
  say "actionlint"
  actionlint -config-file .github/actionlint.yaml || fail "actionlint found problems in the workflows (above)"
  say "zizmor"
  zizmor --offline --no-progress --config .github/zizmor.yml .github ||
    fail "zizmor found problems in .github (above): fix them, or ignore one with a reason, as .github/zizmor.yml and the setup action do"
}

# The demo's project is Xcode's JSON project file, committed, and edited in
# Xcode, by Apple's tools or by hand. Xcode refuses a bundle that holds a
# project.pbxproj beside it ("has multiple project definition files"), which
# `xcodegen generate` would write. The formatter catches a typo'd or duplicate
# key and a comment, which Xcode's next save would drop; loading the project
# catches a dangling reference; neither catches both. A tree with no tracked
# project.xcproj fails too, since the loop would otherwise check nothing.
#
# A file the formatter would rewrite fails with the formatter's diff, since
# `--update` alone isn't a safe fix: a merge that kept both sides of a
# project.xcproj conflict leaves a duplicate key, and the formatter keeps one
# side and drops the other (a lost package or target) without a word. A line
# the diff removes is what it would drop.
project_files() {
  local f p checked=0
  say "the project file"
  while IFS= read -r -d '' f; do
    p=${f%/project.xcproj}
    [ ! -e "$p/project.pbxproj" ] ||
      fail "$p: a project.pbxproj sits beside project.xcproj (a stray xcodegen?), and Xcode refuses the bundle"
    if ! xcrun xcprojformatter --input "$p" | cmp -s - "$f"; then
      xcrun xcprojformatter --input "$p" | diff -u "$f" - >&2 || true
      fail "$p: not in Xcode's canonical form (diff above). Lines may move, but a removed line is a key the formatter drops: a typo, or a merge that kept both sides of a conflict. Fix that by hand, then xcrun xcprojformatter --update $p"
    fi
    xcrun xcodeproj target list -P "$p" >/dev/null || fail "$p: Xcode can't load it"
    checked=$((checked + 1))
  done < <(git ls-files -z '*.xcodeproj/project.xcproj')
  [ "$checked" -gt 0 ] || fail "no tracked project.xcproj to check"
}

# `swift test` exits 0 when no tests run, and most of the suite sits behind
# platform conditions that platform work edits, so one over-tightened `#if`
# could compile out most of the coverage and still pass. Hence the minimum, on
# the tests that ran, a skipped one included. And a warning in a test file shows
# up only in this output, so it is scanned.
#
# Cold, on a scratch path of its own (`make_scratch`), for the incremental-build
# reason `warnings_in` gives. It takes about 20 seconds while the package has no
# dependencies.
#
# A CI runner image can carry an Xcode newer than its macOS. There the test
# bundles build for the package's macOS floor and then can't load ("built for
# macOS 27.3 which is newer than running OS"), so on GitHub Actions alone, on a
# macOS under the floor, the tests are built and their warnings scanned but not
# run, and the job says so in a warning. Anywhere else
# an old macOS fails as it always did.
#
# Two floors, one a way of counting. Each is its count, and leaves no room: a
# pull request that removes tests lowers it, and one that adds them raises it,
# to the count its gate run reports.
# - Without PREPUSH_LIB, SWIFT_TEST_FUNCTIONS_FLOOR, on the tests the test
#   targets' runs report, summed: a test function once, however many arguments
#   it takes, and a skipped one included, so it is the count of what compiled
#   in: 3,313 (AskCoreTests 1,687, AskUITests 1,245, AskCrossPostureTests 165,
#   AskEvaluationsTests 102, AskActionsTests 89, AskReadmeApproachableTests 14,
#   AskIntentsTests 11).
# - With it, SWIFT_TEST_FLOOR, on the tests that passed, each argument of a
#   parameterized test counted apart, as Xcode counts them: the gate's own
#   count (`lib_count`), from Swift Testing's event stream, and never under the
#   runs' count less the skipped: 7,370. The gate's record holds it, and the
#   gate fails a run under it.
SWIFT_TEST_FUNCTIONS_FLOOR=3313
SWIFT_TEST_FLOOR=7370

# The keys the compiler extracted, against the catalogs: with the type of each
# value a key carries, which scripts/check-strings.py can't read in the source.
compiled_keys() { # scratch log
  python3 -I scripts/check-strings.py --compiled "$1" ||
    fail "the keys the package looks up aren't in its catalogs as the compiler writes them (above) — $2"
}

step_test() {
  local scratch log="$logs/swift-test.log" events="$logs/swift-test.events.jsonl"
  local ran left passed per floor host stream=()
  make_scratch test
  floor=$(sed -nE 's/.*\.macOS\("([0-9.]+)"\).*/\1/p' Package.swift | head -n 1)
  host=$(sw_vers -productVersion)
  if [ "${GITHUB_ACTIONS:-}" = true ] && [ -n "$floor" ] && [ "$host" != "$floor" ] &&
    [ "$(printf '%s\n%s\n' "$host" "$floor" | sort -t. -k1,1n -k2,2n -k3,3n | head -n 1)" = "$host" ]; then
    say "swift build --build-tests (cold): this runner's macOS $host is under the package's macOS $floor, where the tests can't load"
    if ! logged "$log" swift build --build-tests --scratch-path "$scratch"; then
      say "the package tests didn't build — $log"
      { grep -E 'error:' "$log" || true; } | head -20 >&2
      exit 1
    fi
    no_warnings "$log" "from swift build --build-tests" || exit 1
    compiled_keys "$scratch" "$log"
    echo "::warning title=Package tests built, not run::This runner's macOS $host is under AskKit's macOS $floor floor, so the test bundles can't load. The push gate runs them; CI does once the runner image reaches macOS $floor."
    return 0
  fi
  # With PREPUSH_LIB the count is the gate's, from Swift Testing's event
  # stream. The last run's stream goes first, so it is never counted for this
  # run's.
  if [ -n "${PREPUSH_LIB:-}" ]; then
    rm -f "$events"
    [ ! -e "$events" ] || fail "can't remove the last run's event stream, $events"
    stream=(--event-stream-output-path "$events" --event-stream-version 6.4)
  fi
  say "swift test (cold)"
  if ! logged "$log" swift test --scratch-path "$scratch" ${stream[@]+"${stream[@]}"}; then
    say "the package tests failed — $log"
    { grep -E 'recorded an issue|error:' "$log" || true; } | head -20 >&2
    exit 1
  fi
  ran=$(sed -nE 's/.*Test run with ([0-9]+) tests.*/\1/p' "$log" | awk '{ s += $1 } END { print s + 0 }')
  # The run passed, so every test it counts passed, less the skipped, whatever
  # they skipped for.
  left=$(grep -cE ' Test .* skipped(\.|: )' "$log" || true)
  passed=$((ran - left))
  if [ -z "${PREPUSH_LIB:-}" ]; then
    if [ "$ran" -lt "$SWIFT_TEST_FUNCTIONS_FLOOR" ]; then
      say "only $ran tests ran (floor $SWIFT_TEST_FUNCTIONS_FLOOR), so part of the suite likely didn't compile in — $log"
      exit 1
    fi
  else
    per=$(lib_count gate_swift_testing_passed "$events") ||
      fail "couldn't count the tests that passed, each argument apart, from $events — $log"
    [ "$per" -lt "$passed" ] || passed=$per
    if [ "$passed" -lt "$SWIFT_TEST_FLOOR" ]; then
      say "only $passed tests passed, each argument apart (floor $SWIFT_TEST_FLOOR), so part of the suite likely didn't compile in — $log"
      exit 1
    fi
  fi
  say "$ran tests run"
  [ -z "${PREPUSH_LIB:-}" ] || say "$passed tests passed, each argument of a parameterized test apart"
  no_warnings "$log" "from swift test" || exit 1
  compiled_keys "$scratch" "$log"
  tests_passed "$passed"
}

# The libraries' public API against the newest release, so a change to what a
# host compiles against fails here rather than in the host's next bump.
# `swift package diagnose-api-breaking-changes` builds the release tag in a
# checkout of its own and builds the working tree, dumps each library module's
# public API, and fails on what was removed, renamed or changed, not on what was
# added.
#
# AskKit is at 0.x, where a minor release may break the API (CHANGELOG.md), so
# the check makes a break deliberate rather than forbidden: an intended one is
# listed in the allowlist in the pull request that makes it, with its CHANGELOG
# entry, and the list is emptied after each release, whose tag becomes the new
# baseline.
#
# The baseline is the newest `v*` tag in HEAD's history, so the history and the
# tags have to be there: CI checks out with fetch-depth 0.
#
# The digester builds for this Mac, so it compares the API the macOS build
# declares. A public declaration only another platform compiles isn't compared:
# today that is `askComposerSlot`'s iOS pair alone, whose signatures the Mac's
# do-nothing pair repeats.
#
# Its warnings aren't scanned: `test` scans the working tree's, and the
# baseline's belong to a released tree built with a newer Xcode, so they aren't
# this change's to fix. Cold, because the digester keeps the baseline it dumped
# for a tag in its scratch and reuses it, and one an older Xcode dumped isn't
# the next one's to compare with. It takes about 30 seconds.
step_api() {
  local allowlist=.github/api-breakage-allowlist.txt scratch log="$logs/api.log"
  local bad baseline breaks
  [ -f "$allowlist" ] ||
    fail "$allowlist is missing: the API check reads it, and it stays, with only its comments, while no break is intended"
  # The digester runs the list through the C preprocessor before reading it, and
  # when that fails, as it does on a `#` line it takes for a directive, it reads
  # the list as empty and reports every break listed there. A line it reads has
  # to be a whole message, `API breakage: ` included, or it matches nothing.
  bad=$(grep -nvE '^[[:space:]]*($|//|API breakage: )' "$allowlist" || true)
  if [ -n "$bad" ]; then
    printf '%s\n' "$bad" >&2
    fail "$allowlist: a line has to be blank, a // comment, or a whole 'API breakage: …' message as this check prints it (above)"
  fi
  baseline=$(git describe --tags --abbrev=0 --match 'v*' 2>/dev/null) ||
    fail "no release tag (v*) in HEAD's history to compare the API with: fetch the tags (git fetch --tags), and the history, which a shallow clone lacks (on CI, fetch-depth: 0)"
  make_scratch api
  say "public API against $baseline"
  if logged "$log" swift package --scratch-path "$scratch" diagnose-api-breaking-changes "$baseline" \
      --breakage-allowlist-path "$PWD/$allowlist"; then
    return 0
  fi
  # The summary's lines, `  💔 API breakage: …`, without the indent and the
  # emoji: the message as the allowlist takes it.
  breaks=$(sed -nE 's/^[[:space:]]+([^[:space:]]+ )?(API breakage: .*)$/\2/p' "$log")
  if [ -z "$breaks" ]; then
    say "the API check failed before it compared anything — $log"
    { grep -E 'error:' "$log" || true; } | head -20 >&2
    exit 1
  fi
  say "the public API breaks against $baseline — $log"
  printf '%s\n' "$breaks" | sed 's/^/  /' >&2
  if [ "${GITHUB_ACTIONS:-}" = true ]; then
    printf '%s\n' "$breaks" | sed -e 's/%/%25/g' -e "s/^/::error title=API break against $baseline::/"
  fi
  fail "a break you intend: add each line above, as it stands, to $allowlist, and give the break a CHANGELOG entry. Otherwise put the API back."
}

# A host's Release build, the one it archives, which no other step makes: the
# tests, the builds and the demo are all Debug. The optimizer compiles one
# library's generic code into the library or the host that calls it, which then
# asks the linker for what that code uses. A private type inside a public
# generic one links in Debug and is an undefined symbol in Release.
#
# The host is a package of its own, made here, whose one target is
# Tests/AskCrossPostureTests. That folder calls the public API, and from a
# package outside this one it can call nothing else: a `package` declaration
# those tests use by mistake doesn't compile here, though it does in AskKit.
#
# It is linked and not run, since `test` runs the same tests. It is built for
# this Mac alone, so a fault in code only another platform compiles gets past
# it. Cold, it takes about 70 seconds.
step_build_release() {
  local scratch log="$logs/build-release.log" macos tools
  tools=$(head -n 1 Package.swift)
  macos=$(sed -nE 's/.*\.macOS\("([0-9.]+)"\).*/\1/p' Package.swift | head -n 1)
  make_scratch build-release
  mkdir -p "$scratch/host/Tests"
  ln -s "$PWD/Tests/AskCrossPostureTests" "$scratch/host/Tests/AskCrossPostureTests"
  cat >"$scratch/host/Package.swift" <<EOF
$tools
import PackageDescription

let package = Package(
    name: "Host",
    platforms: [.macOS("$macos")],
    dependencies: [.package(name: "AskKit", path: "$PWD")],
    targets: [
        .testTarget(
            name: "AskCrossPostureTests",
            dependencies: ["AskActions", "AskActionsTesting", "AskCore", "AskUI", "AskIntents", "AskEvaluations"]
                .map { .product(name: \$0, package: "AskKit") }
        )
    ]
)
EOF
  say "a host's Release build (cold)"
  if ! logged "$log" swift build -c release --build-tests --package-path "$scratch/host" --scratch-path "$scratch/build"; then
    say "a host's Release build failed — $log"
    { grep -E -A 2 'error:|Undefined symbols' "$log" || true; } | head -20 >&2
    exit 1
  fi
  no_warnings "$log" "from a host's Release build"
}

# How many tests passed, from a result bundle: without PREPUSH_LIB, its
# summary's passedTests, which counts a parameterized test once; with it, the
# gate's count of each argument apart (`lib_count`), never under that. It
# fails when either can't be read, so an unread count is never 0. Python's own
# error is dropped: the caller says what failed, and xcresulttool's error still
# shows.
passes_in() { # result-bundle
  local top per
  top=$(xcrun xcresulttool get test-results summary --path "$1" --compact |
    python3 -I -c 'import json, sys; print(int(json.load(sys.stdin)["passedTests"]))' 2>/dev/null) || return 1
  if [ -n "${PREPUSH_LIB:-}" ]; then
    per=$(lib_count gate_xcresult_passed "$1") || return 1
    [ "$per" -lt "$top" ] || top=$per
  fi
  printf '%s\n' "$top"
}

# A count by the push gate's own step helper of that name, from the helpers'
# file beside PREPUSH_LIB (the pre-push header), run in the POSIX shell it is
# written for: `gate_swift_testing_passed` reads Swift Testing's event stream
# and `gate_xcresult_passed` a result bundle, and each counts every argument
# of a parameterized test apart, as Xcode does. Prints a whole number, or says
# why it can't and fails: with PREPUSH_LIB set, a helper that is missing or
# prints anything else fails the step, and nothing counts another way.
lib_count() { # helper source
  local steps n
  steps="$(dirname "$PREPUSH_LIB")/prepush-steps.sh"
  [ -f "$steps" ] || { say "PREPUSH_LIB is set, and $steps, the step helpers beside it, isn't there"; return 1; }
  # shellcheck disable=SC2016 # sh's script, with its own arguments
  n=$(sh -c '. "$1" || exit 1
    command -v "$2" >/dev/null 2>&1 || { echo "ci: $1 defines no $2" >&2; exit 1; }
    "$2" "$3"' sh "$steps" "$1" "$2") || return 1
  case "$n" in
    ''|*[!0-9]*) say "$1 printed '$n', not a count"; return 1 ;;
  esac
  printf '%s\n' "$n"
}

# The count of a test step that passed, for the push gate's record (the header):
# its last line, so a step that fails writes none.
tests_passed() { # count
  [ -z "${GATE_CHECK_PASSED:-}" ] || printf '%s\n' "$1" >"$GATE_CHECK_PASSED"
}

# The simulator the iOS steps build and test for: the one in $ASKKIT_SIM, or
# else one named iPhone 18 Pro.
ios_sim() {
  if [ -n "${ASKKIT_SIM:-}" ]; then
    printf '%s\n' "$ASKKIT_SIM"
  else
    simulator "iPhone 18 Pro"
  fi
}

# The package's tests on the iOS simulator, where every `os(iOS)` leg that
# `swift test` on the Mac never compiles runs, on a seat you hold (a simulator
# holds one test run at a time). Neither CI, whose virtual Mac draws views too
# slowly for the suite's deadlines, nor the push gate runs them: the gate
# builds them.
#
# build-ios-tests builds them (build-for-testing) for that simulator and scans
# the build for warnings, and test-ios runs what it built
# (test-without-building). Run alone, test-ios builds them first
# (ASKKIT_TESTS_BUILT, in the header).
#
# Its floors count tests passed, read from the result bundle (`passes_in`),
# since `-quiet` keeps the per-test lines out of the log, and are lower than
# `step_test`'s: the simulator compiles fewer of AskUITests' tests than the Mac
# does, since some compile for the Mac alone, and the bundle counts a test with
# a known issue as an expected failure, not a pass. One floor a way of counting,
# as `step_test`'s:
# - Without PREPUSH_LIB, IOS_TEST_FUNCTIONS_FLOOR, on the summary's count, a
#   test function once: 3,267.
# - With it, IOS_TEST_FLOOR, each argument of a parameterized test apart:
#   7,321.
# Like `step_test`'s, both leave no room and move with the tests.
#
# The bundle keeps each failure, so a failure collects no sysdiagnose: on a CI
# runner that took ten minutes and timed out.
IOS_TEST_FUNCTIONS_FLOOR=3267
IOS_TEST_FLOOR=7321
step_build_ios_tests() { # simulator
  local log="$logs/build-ios-tests.log"
  say "AskKit-Package tests, built for iPhone 18 Pro ($1)"
  if ! logged "$log" xcodebuild build-for-testing -scheme AskKit-Package -destination "id=$1" \
      -derivedDataPath "$derived" -quiet EXCLUDED_ARCHS=x86_64; then
    say "the iOS tests didn't build — $log"
    { grep -E 'error:' "$log" || true; } | head -20 >&2
    exit 1
  fi
  no_warnings "$log" "building the iOS tests" || exit 1
}

step_test_ios() {
  local sim log="$logs/test-ios.log" results="$work/test-ios.xcresult" passes floor
  sim=$(ios_sim)
  [ "${ASKKIT_TESTS_BUILT:-}" = 1 ] || step_build_ios_tests "$sim"
  rm -rf "$results"
  say "AskKit-Package tests on iPhone 18 Pro ($sim)"
  if ! logged "$log" xcodebuild test-without-building -scheme AskKit-Package -destination "id=$sim" \
      -derivedDataPath "$derived" -resultBundlePath "$results" -collect-test-diagnostics never -quiet; then
    say "the iOS tests failed — $log"
    { grep -E 'recorded an issue|error:' "$log" || true; } | head -20 >&2
    exit 1
  fi
  passes=$(passes_in "$results") || fail "couldn't count the tests that passed in $results"
  floor=$IOS_TEST_FUNCTIONS_FLOOR
  [ -z "${PREPUSH_LIB:-}" ] || floor=$IOS_TEST_FLOOR
  if [ "$passes" -lt "$floor" ]; then
    say "only $passes tests passed on iOS (floor $floor), so part of the suite likely didn't compile in — $results"
    exit 1
  fi
  say "$passes tests passed on iOS"
  tests_passed "$passes"
}

# The demo's UI smoke suite on the iOS simulator, which scripts/ui-smoke.sh
# runs by hand. CI and the push gate build the bundle and don't run it: the
# whole suite is 12 to 26 minutes on one seat. `-project` is spelled out because from
# the repo root xcodebuild otherwise resolves against `Package.swift`, which
# has no such scheme. Its DerivedData and settings are `demo_build`'s, so it
# starts from what `demo` built rather than from a cold DerivedData of Xcode's
# own.
#
# build-ui-smoke and ui-smoke split it as build-ios-tests and test-ios split
# the package's tests: the build, for the simulator, with its warnings scanned,
# then the run, which builds nothing and collects no test diagnostics (a
# failure otherwise spends up to ten minutes collecting the simulator's, with
# the seat held). Run alone, ui-smoke builds first.
#
# Each argument names a test, `AskScreenSmokeTests/<test>`, and only those
# run. ASKKIT_UI_REPEAT=N runs each test N times in one launch of the runner
# (`-test-iterations`), on one seat or two, and the step fails if any run of
# any test failed: how a flaky test is caught, and how its fix is shown.
#
# xcodebuild's status says that no test failed, not that one ran: a run whose
# every test skipped passes, and so may one whose TEST names no test, a typo.
# So the run counts only with a test passed, read from the result bundle as
# `test-ios` reads its count, and with tests named, at least as many passed as
# were named. Under `-only-testing` nothing outside them runs, so those passes
# are theirs.
step_build_ui_smoke() { # simulator
  local log="$logs/build-ui-smoke.log"
  say "AskKitDemoUITests, built for iPhone 18 Pro ($1)"
  if ! logged "$log" xcodebuild build-for-testing -project Demo/AskKitDemo.xcodeproj -scheme AskKitDemoUITests \
      -destination "platform=iOS Simulator,id=$1" -derivedDataPath "$derived" -quiet \
      CODE_SIGNING_ALLOWED=NO EXCLUDED_ARCHS=x86_64; then
    say "the UI smoke suite didn't build — $log"
    { grep -E 'error:' "$log" || true; } | head -20 >&2
    exit 1
  fi
  no_warnings "$log" "building the UI smoke suite" || exit 1
}

# Keeps the software keyboard on screen for the UI tests. `typeText` types as a
# hardware keyboard does, and a simulator that has seen one can put its own
# keyboard away for good: a tap on the field then shows none, and the tests of
# the keyboard fail (gate #81: the keyboard sat below the window, on a seat
# whose preferences said HardwareKeyboardLastSeen). The setting lives on the
# simulator, so it is written before every run, with the simulator booted.
show_software_keyboard() { # simulator
  { xcrun simctl bootstatus "$1" -b >/dev/null &&
    xcrun simctl spawn "$1" defaults write com.apple.keyboard.preferences AutomaticMinimizationEnabled -bool false; } ||
    fail "couldn't keep the software keyboard on screen on simulator $1"
}

step_ui_smoke() { # [test...]
  local sim log="$logs/ui-smoke.log" results="$work/ui-smoke.xcresult" only=() passes t
  ui_repeat=()
  if [ -n "${ASKKIT_UI_REPEAT:-}" ]; then
    case "$ASKKIT_UI_REPEAT" in
      *[!0-9]*|0*) fail "ASKKIT_UI_REPEAT takes how many times to run each test, a whole number from 1, not '$ASKKIT_UI_REPEAT'" ;;
    esac
    ui_repeat=(-test-iterations "$ASKKIT_UI_REPEAT")
  fi
  sim=$(ios_sim)
  [ "${ASKKIT_TESTS_BUILT:-}" = 1 ] || step_build_ui_smoke "$sim"
  show_software_keyboard "$sim"
  if [ "$#" -eq 0 ] && [ -n "${ASKKIT_SIM_2:-}" ] && [ "$ASKKIT_SIM_2" != "$sim" ]; then
    if ui_smoke_plan; then
      show_software_keyboard "$ASKKIT_SIM_2"
      ui_smoke_two "$sim" "$ASKKIT_SIM_2"
      return 0
    fi
    say "the UI smoke suite runs on one seat, $sim"
  fi
  for t in "$@"; do only+=("-only-testing:AskKitDemoUITests/$t"); done
  # xcodebuild refuses a result bundle path that already exists.
  rm -rf "$results"
  say "AskKitDemoUITests on iPhone 18 Pro ($sim) — $log"
  if ! logged "$log" xcodebuild test-without-building -project Demo/AskKitDemo.xcodeproj \
      -scheme AskKitDemoUITests -destination "platform=iOS Simulator,id=$sim" \
      -derivedDataPath "$derived" -resultBundlePath "$results" -collect-test-diagnostics never \
      ${only[@]+"${only[@]}"} ${ui_repeat[@]+"${ui_repeat[@]}"}; then
    say "the UI smoke suite failed — $log"
    { grep -E 'error:|Test Case .* failed|XCTAssert' "$log" || true; } | head -20 >&2
    exit 1
  fi
  grep -E 'Test Case .* (passed|failed)' "$log" || true
  passes=$(passes_in "$results") || fail "couldn't count the tests that passed in $results"
  if [ "$#" -gt 0 ] && [ "$passes" -lt "$#" ]; then
    fail "$passes of the $# tests named passed, and none failed: one skipped, or names no test, so it didn't run — $results"
  fi
  [ "$passes" -gt 0 ] || fail "no UI test passed: every one skipped, or none ran — $results"
  say "UI tests passed: $passes"
}

# ui-smoke on two seats: $ASKKIT_SIM's iPhone and, in $ASKKIT_SIM_2, the
# other one (a simulator is never cloned, so `-parallel-testing-worker-count`
# is out).
# The suite splits into two halves of about the same time, by each test's
# duration in the last run's result bundles (ui-smoke.xcresult, or the two
# halves', the newest bundle's time counting), a test with no time taking the
# mean, and by count with no bundle to read. Half one is the tests the source
# names (Demo/AskKitDemoUITests/*.swift, `func test…()` in an XCTestCase
# class) that the split gave it, `-only-testing`; half two is the whole suite
# less those, `-skip-testing`, so whatever the source parse misses still
# runs, on seat two. Both run at once, test-without-building against the
# .xctestrun build-ui-smoke wrote, so neither reads the project or writes the
# DerivedData the other uses; each has its own log and result bundle. The run
# counts as ui-smoke does: no test failed in either half, and a test passed.
# A TERM or INT stops both runs before it exits, so a hold never lets a seat go
# under a live run.
#
# ui_smoke_plan finds the .xctestrun (the one for this SDK; none, or more
# than one, is one seat) and the split, in ui_xctestrun and ui_half_one;
# without either it says why and fails, and ui-smoke runs on one seat.
ui_smoke_plan() {
  local sdk found
  ui_xctestrun=
  ui_half_one=
  if ! sdk=$(xcrun --sdk iphonesimulator --show-sdk-version 2>/dev/null) || [ -z "$sdk" ]; then
    say "can't read the simulator SDK's version, so can't find the UI tests' .xctestrun"
    return 1
  fi
  found=$(find "$derived/Build/Products" -maxdepth 1 -name "AskKitDemoUITests_*iphonesimulator${sdk}*.xctestrun" 2>/dev/null) || found=
  if [ -z "$found" ] || [ "$(printf '%s\n' "$found" | wc -l | tr -d ' ')" != 1 ]; then
    say "no single .xctestrun for the UI tests on iphonesimulator$sdk in $derived/Build/Products: ${found:-none}"
    return 1
  fi
  ui_xctestrun=$found
  if ! ui_half_one=$(ui_smoke_split Demo/AskKitDemoUITests "$work/ui-smoke.xcresult" "$work/ui-smoke-1.xcresult" "$work/ui-smoke-2.xcresult") \
      || [ -z "$ui_half_one" ]; then
    say "couldn't split the UI tests in two"
    return 1
  fi
}

# Prints half one's tests, `Class/test` a line, from the sources in $1 and
# the result bundles after it (those that read), and says on stderr how the
# halves came out.
ui_smoke_split() { # sources bundle...
  python3 -I - "$@" <<'PY'
import glob, json, os, re, subprocess, sys
src, bundles = sys.argv[1], sys.argv[2:]
tests = []
for path in sorted(glob.glob(os.path.join(src, "*.swift"))):
    cls = None
    with open(path, encoding="utf-8") as f:
        for line in f:
            m = re.match(r"\s*(?:@\w+\s+)*(?:[a-z]+\s+)*class\s+(\w+)\s*:\s*XCTestCase\b", line)
            if m:
                cls = m.group(1)
                continue
            m = re.match(r"\s*(?:@\w+\s+)*(?:[a-z]+\s+)*func\s+(test\w*)\s*\(\s*\)", line)
            if m and cls:
                tests.append(cls + "/" + m.group(1))
tests = sorted(set(tests))
if len(tests) < 2:
    sys.exit(1)
times = {}
def walk(node):
    if node.get("nodeType") == "Test Case":
        ident = re.sub(r"\(\)$", "", node.get("nodeIdentifier") or "")
        secs = node.get("durationInSeconds")
        if ident and isinstance(secs, (int, float)) and secs > 0:
            times[ident] = float(secs)
    for child in node.get("children") or []:
        walk(child)
for bundle in sorted((b for b in bundles if os.path.isdir(b)), key=os.path.getmtime):
    try:
        out = subprocess.run(["xcrun", "xcresulttool", "get", "test-results", "tests", "--path", bundle, "--compact"],
                             capture_output=True, text=True, timeout=120)
        if out.returncode == 0:
            for node in json.loads(out.stdout).get("testNodes") or []:
                walk(node)
    except (OSError, ValueError, AttributeError, subprocess.TimeoutExpired):
        pass
known = [times[t] for t in tests if t in times]
mean = sum(known) / len(known) if known else 1.0
weight = {t: times.get(t, mean) for t in tests}
halves = ([], [])
load = [0.0, 0.0]
for t in sorted(tests, key=lambda t: (-weight[t], t)):
    i = 0 if load[0] <= load[1] else 1
    halves[i].append(t)
    load[i] += weight[t]
if known:
    how = "by the last run's times (%d of %d tests timed)" % (len(known), len(tests))
    print("ci: the UI smoke suite in two halves %s: %d tests, about %d s, on seat one; %d, about %d s, and any the source parse missed, on seat two"
          % (how, len(halves[0]), load[0], len(halves[1]), load[1]), file=sys.stderr)
else:
    print("ci: the UI smoke suite in two halves by count, with no result bundle to time them: %d tests on seat one; %d, and any the source parse missed, on seat two"
          % (len(halves[0]), len(halves[1])), file=sys.stderr)
print("\n".join(sorted(halves[0])))
PY
}

# Runs the two halves, one a seat, and waits for both.
ui_smoke_two() { # seat-one seat-two
  local n p t rc1=0 rc2=0 passes=0
  local -a one=() skip=()
  while IFS= read -r t; do
    one+=("-only-testing:AskKitDemoUITests/$t")
    skip+=("-skip-testing:AskKitDemoUITests/$t")
  done <<< "$ui_half_one"
  # xcodebuild refuses a result bundle path that already exists.
  rm -rf "$work/ui-smoke-1.xcresult" "$work/ui-smoke-2.xcresult"
  say "AskKitDemoUITests on two iPhone 18 Pro seats, $1 and $2 — $logs/ui-smoke-1.log, $logs/ui-smoke-2.log"
  ui_runs=()
  trap 'ui_smoke_stop; exit 143' TERM
  trap 'ui_smoke_stop; exit 130' INT
  xcodebuild test-without-building -xctestrun "$ui_xctestrun" -destination "platform=iOS Simulator,id=$1" \
    -resultBundlePath "$work/ui-smoke-1.xcresult" -collect-test-diagnostics never \
    "${one[@]}" ${ui_repeat[@]+"${ui_repeat[@]}"} >"$logs/ui-smoke-1.log" 2>&1 &
  ui_runs+=("$!")
  xcodebuild test-without-building -xctestrun "$ui_xctestrun" -destination "platform=iOS Simulator,id=$2" \
    -resultBundlePath "$work/ui-smoke-2.xcresult" -collect-test-diagnostics never \
    "${skip[@]}" ${ui_repeat[@]+"${ui_repeat[@]}"} >"$logs/ui-smoke-2.log" 2>&1 &
  ui_runs+=("$!")
  wait "${ui_runs[0]}" || rc1=$?
  wait "${ui_runs[1]}" || rc2=$?
  ui_runs=()
  trap - TERM INT
  for n in 1 2; do grep -E 'Test Case .* (passed|failed)' "$logs/ui-smoke-$n.log" || true; done
  if [ "$rc1" != 0 ] || [ "$rc2" != 0 ]; then
    [ "$rc1" = 0 ] || ui_smoke_failed 1 "$rc1"
    [ "$rc2" = 0 ] || ui_smoke_failed 2 "$rc2"
    exit 1
  fi
  for n in 1 2; do
    p=$(passes_in "$work/ui-smoke-$n.xcresult") || fail "couldn't count the tests that passed in $work/ui-smoke-$n.xcresult"
    passes=$((passes + p))
  done
  [ "$passes" -gt 0 ] || fail "no UI test passed: every one skipped, or none ran — $work/ui-smoke-1.xcresult, $work/ui-smoke-2.xcresult"
  say "UI tests passed: $passes, over two seats"
}

ui_smoke_failed() { # seat exit
  say "the UI smoke suite failed on seat $1 (exit $2) — $logs/ui-smoke-$1.log"
  { grep -E 'error:|Test Case .* failed|XCTAssert' "$logs/ui-smoke-$1.log" || true; } | head -20 >&2
}

# Stops the runs ui_smoke_two started that are still going, and waits for
# them, so no test run outlives this script on a seat its hold lets go.
ui_smoke_stop() {
  local p
  for p in "${ui_runs[@]+"${ui_runs[@]}"}"; do kill -TERM "$p" 2>/dev/null || true; done
  for p in "${ui_runs[@]+"${ui_runs[@]}"}"; do wait "$p" 2>/dev/null || true; done
  ui_runs=()
}

# EXCLUDED_ARCHS on the command line, because `AskKit-Package` is SwiftPM's
# generated scheme, with no project build settings to carry it. Without it each
# simulator build also compiles an x86_64 slice that nothing here runs: the
# simulators on Apple silicon are arm64. Subtracting the arch rather than
# pinning ARCHS=arm64 stays right if ARCHS_STANDARD changes.
step_build() { # destination
  local log
  log="$logs/package-$(printf %s "$1" | tr -c 'A-Za-z0-9' '-').log"
  say "AskKit-Package ($1)"
  if ! logged "$log" xcodebuild build -scheme AskKit-Package -destination "$1" \
      -derivedDataPath "$derived" -quiet CODE_SIGNING_ALLOWED=NO EXCLUDED_ARCHS=x86_64; then
    say "AskKit-Package failed for $1 — $log"
    return 1
  fi
  no_warnings "$log" "building for $1"
}

step_builds() {
  local destination failed=0
  for destination in "${destinations[@]}"; do
    step_build "$destination" || failed=1
  done
  [ "$failed" = 0 ] || fail "at least one platform failed to build cleanly"
}

# The demo is the one app here built on AskUI's public API, for each of AskUI's
# three platforms, so it is the earliest sign that a host's integration has
# broken. Its warnings are scanned like the package's, since the project doesn't
# make them errors (docs/DEMO-PROJECT.md). Generic destinations need no
# simulator. `-project` is spelled out because from the repo root xcodebuild
# otherwise resolves against `Package.swift`.
#
# The UI smoke suite is built and not run: a simulator UI test would be the
# flakiest part of a gate every change passes. scripts/ui-smoke.sh runs it.
#
# scripts/soft-deprecation-check.sh builds these four too, from a list of its
# own: a scheme added here goes there as well.
step_demo() {
  local failed=0
  demo_build AskKitDemo_iOS "generic/platform=iOS Simulator" || failed=1
  demo_build AskKitDemo_macOS "generic/platform=macOS" || failed=1
  demo_build AskKitDemo_visionOS "generic/platform=visionOS Simulator" || failed=1
  demo_build AskKitDemoUITests "generic/platform=iOS Simulator" || failed=1
  [ "$failed" = 0 ] || fail "the demo failed to build cleanly"
}

demo_build() { # scheme destination
  local log="$logs/demo-$1.log"
  say "$1 ($2)"
  if ! logged "$log" xcodebuild build -project Demo/AskKitDemo.xcodeproj -scheme "$1" \
      -destination "$2" -derivedDataPath "$derived" -quiet \
      CODE_SIGNING_ALLOWED=NO EXCLUDED_ARCHS=x86_64; then
    say "$1 failed — $log"
    return 1
  fi
  no_warnings "$log" "building $1"
}

# A step refuses an argument it doesn't take, rather than running without it:
# `scripts/ci.sh test ios` fails instead of running the Mac's tests.
step=${1:-all}
case "$step" in
  checks|test|api|build-release|build-ios-tests|test-ios|build-ui-smoke|builds|demo|all)
    [ "$#" -le 1 ] || fail "usage: scripts/ci.sh $step" ;;
  ui-smoke)
    for arg in "${@:2}"; do
      [ -n "$arg" ] || fail "usage: scripts/ci.sh ui-smoke [TEST...]"
    done ;;
  build)
    if [ "$#" -ne 2 ] || [ -z "$2" ]; then fail "usage: scripts/ci.sh build DESTINATION"; fi ;;
esac
case "$step" in
  checks) step_checks ;;
  test) step_test ;;
  api) step_api ;;
  build-release) step_build_release ;;
  build-ios-tests) sim=$(ios_sim); step_build_ios_tests "$sim" ;;
  test-ios) step_test_ios ;;
  build-ui-smoke) sim=$(ios_sim); step_build_ui_smoke "$sim" ;;
  ui-smoke) step_ui_smoke "${@:2}" ;;
  build) step_build "$2" || exit 1 ;;
  builds) step_builds ;;
  demo) step_demo ;;
  all) step_checks; step_test; step_api; step_build_release; step_builds; step_demo ;;
  *) say "unknown step '$step'"; usage >&2; exit 2 ;;
esac
say "$step: ok"
