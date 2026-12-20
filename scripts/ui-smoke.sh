#!/bin/sh
# Run the demo's UI smoke suite on an iPhone 18 Pro simulator.
#
# CI and the push gate build this bundle and never run it: the whole suite
# takes 12 to 26 minutes on one seat. This script runs it by hand, on a seat
# you hold. It is `scripts/ci.sh ui-smoke`, which finds the simulator the way
# `test-ios` does, builds the suite for it and runs it, and keeps the logs,
# the result bundle and DerivedData under $ASKKIT_CI_WORK with the other
# steps'.
#
# Name tests to run only those, and set ASKKIT_UI_REPEAT to run each that many
# times, as a flaky test's fix is shown:
#   scripts/ui-smoke.sh AskScreenSmokeTests/testTheScreenPassesApplesAccessibilityAudit
#   ASKKIT_UI_REPEAT=10 scripts/ui-smoke.sh AskScreenSmokeTests/<test> AskScreenSmokeTests/<other>
set -eu

exec "$(dirname "$0")/ci.sh" ui-smoke "$@"
