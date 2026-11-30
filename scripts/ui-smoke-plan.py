#!/usr/bin/env python3
"""Which of the demo's UI smoke cases a push has to run, for `scripts/ci.sh`.

    ui-smoke-plan.py plan --base REV --sim UDID [--store DIR]
        the plan, on stdout: a line `all`, `only` or `none`, then a case a
        line, `Class/test`. `all` runs the suite but the cases listed, so
        whatever this script's parse of the sources missed still runs;
        `only` runs the cases listed, and `none` nothing. Why, on stderr.
    ui-smoke-plan.py split PLAN [--store DIR]
        half of what PLAN runs, by the cases' recorded times, for a second seat
    ui-smoke-plan.py check PLAN BUNDLE...
        whether every case PLAN runs is in the result bundles, passed or skipped
    ui-smoke-plan.py record --sim UDID --store DIR BUNDLE...
        keeps which cases passed, under what they ran on, and each one's time

**A case runs unless it can't have been changed.** The diff is the branch's,
from REV (where it left main) to HEAD, and each path in it decides alone:

- docs, the package's tests and the scripts the suite never runs (`HARMLESS`):
  nothing. `Sources/AskCore/` too, by the gate's rule and not because a change
  there can't reach the screen: the suite runs for the screen's changes.
- Swift under `Sources/AskUI/` or `Demo/` that changed only in whole-line
  comments and blank lines, and a String Catalog that changed only in
  languages other than English, the one the suite reads: nothing.
- `scripts/ci.sh` changed only in comments, in the floors the suite doesn't
  read or in steps it doesn't run (`OTHER_STEPS`): nothing.
- the suite's own file: the cases that changed, or that reach a helper or a
  property that did, by name.
- everything else, the gate and this script among them: every case. So does
  anything this script can't read for certain: no REV, a file that doesn't
  parse, an override or an initializer, a member every case reaches.

**A case that passed on the same inputs isn't run again**, with a `--store`:
its own text and what it reaches, everything the app and the suite are built
from (`inputs()`, AskCore included), the Xcode and the simulator's runtime and
model. A gate that fails on one case runs that one when it is next asked about
the same screen. A skip is never kept: it proved nothing.

`self_test()` runs first on every invocation, this file being its own test
target. Silent when it passes; when it does not, the plan is `all`'s to make,
so it fails, and `scripts/ci.sh checks` runs it too.
"""
import hashlib
import json
import os
import re
import subprocess
import sys
import time

SUITE = "Demo/AskKitDemoUITests/AskScreenSmokeTests.swift"
CLASS = "AskScreenSmokeTests"
HARMLESS = re.compile(
    r"(docs|\.claude|\.github|Tests|Sources/AskCore)/"
    r"|[^/]*\.md$|\.gitignore$|\.gitattributes$|\.mailmap$|\.spi\.yml$|\.swiftlint\.yml$|LICENSE$"
    r"|scripts/(check-[\w-]+\.(py|sh)|duo\.sh|make-demo-[\w-]+\.(py|swift)|release\.sh|soft-deprecation-check(\.sh$|/))"
)
# ci.sh's steps the suite never runs. A name here that a step it does run calls
# counts as one it runs (`ci_text`).
OTHER_STEPS = {
    "step_checks", "workflows", "project_files", "step_test", "step_api", "step_build_ios_tests",
    "step_test_ios", "step_build", "step_builds", "step_demo", "demo_build",
}
# What can't change what a case runs on, though it is no doc: for `inputs()`,
# where AskCore counts.
KEPT_BY_AN_INPUT = re.compile(r"Sources/AskCore/")


class Unsure(Exception):
    """This script can't tell, so every case runs."""


def code_lines(text):
    """The file's lines without blank lines and whole-line comments.

    Only for a file where a line that starts with `//` can't be anything else:
    none with a block comment, a multi-line string or an extended literal.
    """
    if "/*" in text or '"""' in text or "#/" in text or '#"' in text:
        raise Unsure("it has a block comment, a multi-line string or an extended literal")
    return [line for line in text.split("\n") if line.strip() and not line.lstrip().startswith("//")]


def same_code(old, new):
    try:
        return code_lines(old) == code_lines(new)
    except Unsure:
        return False


def english(text):
    """A String Catalog as the suite reads it: English alone, no comments."""
    catalog = json.loads(text)
    for entry in catalog["strings"].values():
        entry.pop("comment", None)
        entry["localizations"] = {k: v for k, v in entry.get("localizations", {}).items() if k == "en"}
    return catalog


def ci_text(text):
    """ci.sh as the suite runs it: no comment line outside a function, no floor
    of another step's, and none of the functions only another step runs."""
    top, functions, name = [], {}, None
    for number, line in enumerate(text.split("\n")):
        started = re.match(r"([a-z_]+)\(\) \{", line)
        if name is None and started:
            name = started.group(1)
            if name in functions:
                raise Unsure("two functions named " + name)
            functions[name] = []
        if name is not None:
            functions[name].append(line)
            if line == "}" or (started and line.rstrip().endswith("}")):
                name = None
        elif number == 0 or not (line.startswith("#") or re.fullmatch(r"(SWIFT|IOS)_TEST_FLOOR=\d+", line)):
            top.append(line)
    if name is not None:
        raise Unsure("a function that doesn't end")
    run = {n for n in functions if n not in OTHER_STEPS}
    while True:
        words = set(re.findall(r"\w+", "\n".join("\n".join(functions[n]) for n in run)))
        more = {n for n in functions if n in words} - run
        if not more:
            break
        run |= more
    return [line for line in top if line.strip()], {n: functions[n] for n in run}


class Suite:
    """The suite's one class, member by member: `members` by name (overloads
    together), `cases`, and for each case the members its text reaches."""

    START = re.compile(r"(?:@\w+(?:\([^)]*\))?\s+|private\s+|fileprivate\s+|static\s+|nonisolated\s+|final\s+)*"
                       r"(func|var|let|enum|struct|class|typealias)\s+(\w+)")

    def __init__(self, text):
        lines = text.split("\n")
        opens = [i for i, line in enumerate(lines) if re.match(r"nonisolated final class %s: XCTestCase \{$" % CLASS, line)]
        if len(opens) != 1:
            raise Unsure("no one class " + CLASS)
        closes = [i for i, line in enumerate(lines) if line == "}" and i > opens[0]]
        if not closes:
            raise Unsure("the class doesn't end")
        code_lines(text)  # refuses what this split can't read
        outside = "\n".join(code_lines("\n".join(lines[:opens[0] + 1] + lines[closes[0]:])))
        pieces, piece, declared = [], [], False
        for line in code_lines("\n".join(lines[opens[0] + 1:closes[0]])):
            indent = len(line) - len(line.lstrip())
            if re.match(r"#(if|elseif|else|endif)\b", line.lstrip()) or indent < 4:
                raise Unsure("a line of the class's it can't place: " + line.strip())
            if indent == 4 and declared and not re.match(r"[})\]]", line.lstrip()):
                pieces.append(piece)
                piece, declared = [], False
            piece.append(line)
            declared = declared or bool(self.START.match(line.lstrip()))
            if indent == 4 and not declared and not line.lstrip().startswith("@"):
                raise Unsure("a member it can't name: " + line.strip())
        if piece:
            pieces.append(piece)
        self.members = {}
        for piece in pieces:
            start = next(m for m in (self.START.match(line.lstrip()) for line in piece) if m)
            self.members.setdefault(start.group(2), []).append("\n".join(piece))
        self.members = {name: "\n".join(texts) for name, texts in self.members.items()}
        words = {name: set(re.findall(r"\w+", text)) for name, text in self.members.items()}
        self.cases = sorted(
            name for name, text in self.members.items()
            if name.startswith("test") and re.search(r"func %s\(\)" % name, text)
        )
        # What every case reaches: the text outside the class, and whatever it names.
        self.shared = outside
        everywhere = self.reach(set(re.findall(r"\w+", outside)) & set(self.members), words)
        self.reached = {case: self.reach({case}, words) | everywhere for case in self.cases}

    @staticmethod
    def reach(names, words):
        seen, todo = set(names), list(names)
        while todo:
            more = (words[todo.pop()] & set(words)) - seen
            seen |= more
            todo += more
        return seen

    def text(self, case):
        return self.shared + "\n" + "\n".join(self.members[name] for name in sorted(self.reached[case]))


def suite_changes(old, new):
    """The cases of `new` whose text, or what it reaches, isn't `old`'s."""
    before, after = Suite(old), Suite(new)
    if before.shared != after.shared:
        raise Unsure("what is outside the class changed")
    return {c for c in after.cases if c not in before.cases or before.text(c) != after.text(c)}


def verdict(path, old, new):
    """(the cases the change of one path can affect, or None for every one, why)."""
    if HARMLESS.match(path):
        return set(), None
    if old is None or new is None:
        return None, path + " is new, gone or no text"
    try:
        if path == SUITE:
            cases = suite_changes(old, new)
            return cases, "%s reaches %d of its cases" % (path, len(cases))
        if path == "scripts/ci.sh":
            if ci_text(old) == ci_text(new):
                return set(), path + " changed no step the suite runs"
        elif re.match(r"(Sources/AskUI|Demo)/.*\.swift$", path):
            if same_code(old, new):
                return set(), path + " changed in comments alone"
        elif path == "Sources/AskUI/Resources/Localizable.xcstrings":
            if english(old) == english(new):
                return set(), path + " changed in other languages alone"
    except (Unsure, ValueError, KeyError, TypeError, AttributeError) as error:
        return None, "%s can't be read for certain: %s" % (path, error)
    return None, path


def git(*arguments):
    run = subprocess.run(["git", *arguments], capture_output=True, check=False)
    if run.returncode:
        raise Unsure("git %s: %s" % (arguments[0], run.stderr.decode(errors="replace").strip()))
    return run.stdout


def blob(revision, path):
    """A file's text, or None where there is none."""
    try:
        return git("show", "%s:%s" % (revision, path)).decode("utf-8")
    except (Unsure, UnicodeDecodeError):
        return None


def changed(base):
    """Every path that differs, both sides of a rename, with its mode's change."""
    listed = git("diff", "--no-renames", "--raw", "-z", base, "HEAD").decode("utf-8").split("\0")
    for meta, path in zip(listed[0::2], listed[1::2]):
        old_mode, new_mode = meta.split(" ")[0].lstrip(":"), meta.split(" ")[1]
        yield path, old_mode == new_mode


def armed(base):
    """(the cases the branch can affect, or None for every one, the reasons)."""
    if not base:
        return None, ["no merge base with main"]
    cases, why = set(), []
    for path, same_mode in changed(base):
        found, reason = verdict(path, blob(base, path), blob("HEAD", path))
        if not same_mode and not HARMLESS.match(path):
            found, reason = None, path + " is new, gone or of another mode"
        if reason:
            why.append(reason)
        if found is None:
            cases = None
        elif cases is not None:
            cases |= found
    return cases, why


def inputs():
    """Every file HEAD builds the app and the suite from, or runs the suite
    with, but the suite's own, which counts case by case."""
    kept = []
    for entry in git("ls-tree", "-r", "-z", "HEAD").decode("utf-8").split("\0"):
        path = entry.partition("\t")[2]
        if path and path != SUITE and (KEPT_BY_AN_INPUT.match(path) or not HARMLESS.match(path)):
            kept.append(entry)
    return "\n".join(kept)


def environment(sim):
    """The Xcode, and the simulator's model and runtime: what else a pass stands on."""
    def out(*command):
        return subprocess.run(command, capture_output=True, check=True, timeout=120).stdout.decode()
    runtimes = {r["identifier"]: r["buildversion"] for r in json.loads(out("xcrun", "simctl", "list", "runtimes", "-j"))["runtimes"]}
    for runtime, devices in json.loads(out("xcrun", "simctl", "list", "devices", "-j"))["devices"].items():
        for device in devices:
            if device["udid"] == sim:
                return "\n".join([out("xcodebuild", "-version"), runtimes[runtime], device["deviceTypeIdentifier"]])
    raise Unsure("no simulator " + sim)


def keys(sim):
    """Each case's key: everything a pass of it stands on, as HEAD has it, so
    only where HEAD is what's on disk to build."""
    if git("status", "--porcelain", "--", "Sources", "Demo", "Package.swift", "scripts"):
        raise Unsure("the working tree isn't HEAD")
    suite = Suite(git("show", "HEAD:" + SUITE).decode("utf-8"))
    common = inputs() + "\n" + environment(sim) + "\n"
    return {
        "%s/%s" % (CLASS, case): hashlib.sha256((common + suite.text(case)).encode()).hexdigest()
        for case in suite.cases
    }


def kept(store, name):
    try:
        with open(os.path.join(store, name), encoding="utf-8") as file:
            value = json.load(file)
    except (OSError, ValueError):
        return {}
    return value if isinstance(value, dict) else {}


def keep(store, name, value):
    os.makedirs(store, exist_ok=True)
    path = os.path.join(store, name)
    with open("%s.%d" % (path, os.getpid()), "w", encoding="utf-8") as file:
        json.dump(value, file)
    os.replace(file.name, path)


def results(bundles):
    """{case: (its result, its seconds)} from result bundles; one that doesn't
    read raises."""
    found = {}

    def walk(node):
        if node.get("nodeType") == "Test Case":
            case = re.sub(r"\(\)$", "", node.get("nodeIdentifier") or "")
            found[case] = (node.get("result"), node.get("durationInSeconds") or 0.0)
        for child in node.get("children") or []:
            walk(child)
    for bundle in bundles:
        run = subprocess.run(["xcrun", "xcresulttool", "get", "test-results", "tests", "--path", bundle, "--compact"],
                             capture_output=True, check=True, timeout=120)
        for node in json.loads(run.stdout).get("testNodes") or []:
            walk(node)
    return found


def make_plan(every, cases, passed):
    """(mode, the cases it lists) from the suite's cases, those the diff can
    affect (None: every one) and those that passed on the same inputs."""
    if cases is None:
        done = sorted(every & passed)
        return ("none", []) if every and len(done) == len(every) else ("all", done)
    run = sorted((cases & every) - passed)
    return ("only", run) if run else ("none", [])


def read_plan(path):
    with open(path, encoding="utf-8") as file:
        lines = file.read().split()
    if not lines or lines[0] not in ("all", "only", "none"):
        raise Unsure("no plan in " + path)
    return lines[0], lines[1:]


def planned(plan):
    """The cases a plan runs, as far as the parse of the sources knows them."""
    mode, listed = plan
    if mode == "only":
        return sorted(listed)
    with open(SUITE, encoding="utf-8") as file:
        every = {"%s/%s" % (CLASS, case) for case in Suite(file.read()).cases}
    return sorted(every - set(listed)) if mode == "all" else []


def split(cases, times):
    """Half of `cases`, the other half taking as long, by their times (one
    with none takes the mean): what seat one runs. The longest first."""
    known = [times[c] for c in cases if c in times]
    mean = sum(known) / len(known) if known else 1.0
    halves, load = ([], []), [0.0, 0.0]
    for case in sorted(cases, key=lambda c: (-times.get(c, mean), c)):
        half = 0 if load[0] <= load[1] else 1
        halves[half].append(case)
        load[half] += times.get(case, mean)
    return sorted(halves[0]), load, len(known)


def say(*words):
    print("ci: ui-smoke:", *words, file=sys.stderr)


def option(arguments, name):
    if name not in arguments:
        return ""
    at = arguments.index(name)
    value = arguments[at + 1]
    del arguments[at:at + 2]
    return value


def main(arguments):
    failures = self_test()
    if failures:
        print("✗ the UI smoke plan's own self-test failed, so no plan of its can be trusted:", file=sys.stderr)
        for failure in failures:
            print("  - " + failure, file=sys.stderr)
        return 1
    command = arguments.pop(0) if arguments else ""
    base, sim, store = (option(arguments, "--" + name) for name in ("base", "sim", "store"))
    if command == "self-test" and not arguments:
        return 0
    if command == "plan" and not arguments:
        try:
            cases, why = armed(base)
        except (Unsure, ValueError) as error:
            cases, why = None, [str(error)]
        for reason in why:
            say(reason)
        passed, every = set(), set()
        try:
            case_keys = keys(sim) if store or cases is not None else {}
            every = set(case_keys)
            if store:
                proven = kept(store, "passed.json")
                passed = {case for case, key in case_keys.items() if key in proven}
        except (Unsure, ValueError, KeyError, OSError, subprocess.SubprocessError) as error:
            say("every case runs: what a pass stands on can't be read:", error)
            cases = None
        if cases is not None:
            cases = {"%s/%s" % (CLASS, case) for case in cases}
        mode, listed = make_plan(every, cases, passed)
        if passed:
            say("%d of %d cases passed before on these inputs" % (len(passed), len(every)))
        say({"all": "every case" + (" but %d" % len(listed) if listed else ""),
             "only": "%d of %d cases" % (len(listed), len(every)), "none": "no case has to run"}[mode])
        print("\n".join([mode] + listed))
        return 0
    if command == "split" and len(arguments) == 1:
        cases = planned(read_plan(arguments[0]))
        if len(cases) < 2:
            return 1
        half, load, known = split(cases, kept(store, "times.json") if store else {})
        say("in two halves, %d of %d cases timed: %d cases, about %d s, on seat one, and %d, about %d s, on seat two"
            % (known, len(cases), len(half), load[0], len(cases) - len(half), load[1]))
        print("\n".join(half))
        return 0
    if command == "check" and len(arguments) >= 2:
        ran = results(arguments[1:])
        missing = [c for c in planned(read_plan(arguments[0])) if ran.get(c, ("", 0))[0] not in ("Passed", "Skipped")]
        for case in missing:
            say("%s has to run and %s" % (case, "didn't pass: " + str(ran[case][0]) if case in ran else "didn't"))
        return 1 if missing else 0
    if command == "record" and arguments and store:
        ran = results([b for b in arguments if os.path.isdir(b)])
        passed = {case: seconds for case, (result, seconds) in ran.items() if result == "Passed"}
        keep(store, "times.json", {**kept(store, "times.json"), **{c: round(s, 1) for c, s in passed.items()}})
        try:
            case_keys = keys(sim)
        except Unsure as error:
            say("no pass is kept:", error)
            return 0
        now = int(time.time())
        proven = {**kept(store, "passed.json"), **{case_keys[c]: now for c in passed if c in case_keys}}
        keep(store, "passed.json", dict(sorted(proven.items(), key=lambda item: -item[1])[:2000]))
        return 0
    print(__doc__, file=sys.stderr)
    return 2


def self_test():
    """Every rule above, and every way out of certainty, on fixtures."""
    failures = []

    def expect(what, got, wanted):
        if got != wanted:
            failures.append("%s: %r, not %r" % (what, got, wanted))

    def unsure(what, call, *arguments):
        try:
            got = call(*arguments)
        except Unsure:
            return
        failures.append("%s: %r, and it should have been unsure" % (what, got))

    expect("a comment", same_code("let a = 1\n", "// why\n\n    /// a\nlet a = 1\n"), True)
    expect("a trailing comment", same_code("let a = 1\n", "let a = 1 // why\n"), False)
    expect("a // in a string", same_code('let a = "http://a"\n', 'let a = "http://b"\n'), False)
    expect("a // line in a multi-line string", same_code('let a = """\n// a\n"""\n', 'let a = """\n// b\n"""\n'), False)
    expect("a // line in a block comment", same_code("/*\n// */ f()\n", "/*\n// */ g()\n"), False)
    expect("a // line in an extended literal", same_code("let a = #/\n// a\n/#\n", "let a = #/\n// b\n/#\n"), False)
    expect("an indent", same_code("let a = 1\n", "  let a = 1\n"), False)

    def catalog(text, comment, locales):
        units = {k: {"stringUnit": {"state": "translated", "value": v}} for k, v in locales.items()}
        return json.dumps({"sourceLanguage": "en", "strings": {text: {"comment": comment, "localizations": units}}})
    path = "Sources/AskUI/Resources/Localizable.xcstrings"
    old = catalog("Ask", "a", {"fr": "Demander", "en": "Ask"})
    expect("another language", verdict(path, old, catalog("Ask", "b", {"de": "Fragen", "en": "Ask"}))[0], set())
    expect("English", verdict(path, old, catalog("Ask", "a", {"fr": "Demander", "en": "Asks"}))[0], None)
    expect("a key", verdict(path, old, catalog("Asks", "a", {"fr": "Demander", "en": "Ask"}))[0], None)
    expect("a catalog that is no JSON", verdict(path, old, "{")[0], None)
    expect("AskUI's code", verdict("Sources/AskUI/A.swift", "a\n", "b\n")[0], None)
    expect("AskUI's comment", verdict("Sources/AskUI/A.swift", "a\n", "// b\na\n")[0], set())
    expect("the demo's code", verdict("Demo/AskKitDemo/App.swift", "a\n", "b\n")[0], None)
    expect("the demo's project", verdict("Demo/AskKitDemo.xcodeproj/project.xcproj", "a\n", "// b\na\n")[0], None)
    expect("a new AskUI file", verdict("Sources/AskUI/A.swift", None, "// a\n")[0], None)
    for path in ("Package.swift", "scripts/git-hooks/pre-push", "scripts/ui-smoke-plan.py", "scripts/ui-smoke.sh",
                 "scripts/new.sh", "Sources/Other/A.swift", "Demo/Signing.xcconfig", "Demo/AskKitDemoUITests/B.swift", "new"):
        expect(path, verdict(path, "a\n", "b\n")[0], None)
    for path in ("README.md", "docs/a.png", "Tests/AskUITests/A.swift", "Sources/AskCore/A.swift", ".github/workflows/ci.yml",
                 "scripts/release.sh", "scripts/check-strings.py", "scripts/soft-deprecation-check/idxrefs.py", ".swiftlint.yml"):
        expect(path, verdict(path, "a\n", "b\n")[0], set())
    for path in ("Demo/README.md", "Sources/AskUI/README.md", "scripts/git-hooks/README.md", "LICENSES"):
        expect(path, verdict(path, "a\n", "b\n")[0], None)

    ci = ("#!/bin/bash\n# usage\nset -e\nIOS_TEST_FLOOR=10\nsay() { echo; }\nstep_test() {\n  test\n}\n"
          "step_ui_smoke() {\n  say\n}\ncase $1 in test) step_test ;; esac\n")
    for what, before, after, wanted in (
            ("a comment", "# usage", "# use", set()), ("the floor", "FLOOR=10", "FLOOR=11", set()),
            ("another step", "  test\n", "  tests\n", set()), ("the suite's step", "  say\n", "  say a\n", None),
            ("a helper's", "echo;", "echo a;", None), ("the top level", "set -e", "set -eu", None),
            ("a comment in the suite's step", "  say\n", "  # a\n  say\n", None),
            ("the interpreter", "#!/bin/bash", "#!/bin/sh", None), ("a new step", "case $1", "step_b() {\n  b\n}\ncase $1", None),
            ("another step the suite's calls", "  say\n", "  say\n  step_test\n", None)):
        expect("ci.sh, " + what, verdict("scripts/ci.sh", ci, ci.replace(before, after))[0], wanted)
    calls = ci.replace("  say\n", "  say\n  step_test\n")
    expect("ci.sh, a function that doesn't end", verdict("scripts/ci.sh", ci, ci.replace("  say\n}\n", "  say\n"))[0], None)
    expect("ci.sh, a step the suite's calls", verdict("scripts/ci.sh", calls, calls.replace("  test\n", "  tests\n"))[0], None)

    suite = '''import XCTest

/// The suite.
nonisolated final class AskScreenSmokeTests: XCTestCase {
    // MARK: Waits
    private let long: TimeInterval = 9
    private static let why = "one "
        + "two"

    @MainActor
    private func launch() -> XCUIApplication {
        XCUIApplication()
    }

    @MainActor
    private func launch(with arguments: [String]) -> XCUIApplication {
        launch()
    }

    /// Taps.
    @MainActor
    private func tap(
        _ app: XCUIApplication
    ) {
        app.tap()
        Self.settle()
    }

    private static func settle() {}

    fileprivate static func poll() {}

    @MainActor
    func testA() {
        tap(launch())
    }

    @MainActor
    func testB() throws {
        _ = launch(with: [])
    }

    func testC() { print(Self.why, long) }

    func testHelper(_ a: Int) {}
}

private extension XCUIElement {
    func appears() { AskScreenSmokeTests.poll() }
}
'''
    expect("the cases", Suite(suite).cases, ["testA", "testB", "testC"])

    def hits(before, after):
        if before not in suite:
            failures.append("the fixture has no " + before)
        return verdict(SUITE, suite, suite.replace(before, after, 1))[0]
    for what, before, after, wanted in (
            ("a case", "        tap(launch())\n", "        launch()\n", {"testA"}),
            ("a helper", "        app.tap()\n", "        app.press()\n", {"testA"}),
            ("a helper's helper", "func settle() {}", "func settle() { print() }", {"testA"}),
            ("a helper's signature", "        _ app: XCUIApplication\n", "        _ app: XCUIElement\n", {"testA"}),
            ("an overload", "        launch()\n", "        XCUIApplication()\n", {"testA", "testB"}),
            ("a property", "TimeInterval = 9", "TimeInterval = 8", {"testC"}),
            ("a property's next line", '+ "two"', '+ "three"', {"testC"}),
            ("a comment", "    /// Taps.\n", "    /// Presses.\n\n", set()),
            ("a case's isolation", "    @MainActor\n    func testB", "    func testB", {"testB"}),
            ("a new case", "    func testC", "    func testD() {}\n\n    func testC", {"testD"}),
            ("a new name the cases had from elsewhere", "    func testC", "    private func print(_ a: String) {}\n\n    func testC", {"testC"}),
            ("a case gone", "    func testC() { print(Self.why, long) }\n", "", set()),
            ("what an extension calls", "func poll() {}", "func poll() { print() }", {"testA", "testB", "testC"})):
        expect("the suite, " + what, hits(before, after), wanted)
    for what, before, after in (
            ("an import", "import XCTest", "import UIKit"), ("an extension", "func appears() {", "func goes() {"),
            ("an override", "    func testC", "    override func setUp() {}\n\n    func testC"),
            ("an initializer", "    func testC", "    init() {}\n\n    func testC"),
            ("a condition", "    func testC", "    #if os(iOS)\n    func testC"),
            ("a condition in a helper", "        app.tap()\n", "        #if os(iOS)\n        app.tap()\n        #endif\n"),
            ("a multi-line string", '"one "', '"""\n        one\n        """'),
            ("a second class", "private extension", "final class Other: XCTestCase {}\nprivate extension"),
            ("a class of another name", "class AskScreenSmokeTests", "class Others")):
        expect("the suite, " + what, hits(before, after), None)
    unsure("a suite that doesn't end", Suite, suite.replace("\n}\n", "\n"))

    expect("every case", make_plan({"a", "b"}, None, set()), ("all", []))
    expect("every case but one that passed", make_plan({"a", "b"}, None, {"a"}), ("all", ["a"]))
    expect("every case passed", make_plan({"a", "b"}, None, {"a", "b"}), ("none", []))
    expect("every case, none parsed", make_plan(set(), None, set()), ("all", []))
    expect("some", make_plan({"a", "b"}, {"b"}, set()), ("only", ["b"]))
    expect("some, passed", make_plan({"a", "b"}, {"b"}, {"b"}), ("none", []))
    expect("none", make_plan({"a", "b"}, set(), set()), ("none", []))
    expect("no merge base", armed("")[0], None)
    expect("a split", split(["a", "b", "c", "d"], {"a": 9.0, "b": 4.0, "c": 3.0, "d": 2.0})[0], ["a"])
    expect("a split, the longest first", split(["a", "b", "c"], {"a": 1.0, "b": 1.0, "c": 2.0})[0], ["c"])
    expect("a split with no times", len(split(["a", "b", "c", "d"], {})[0]), 2)
    return failures


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
