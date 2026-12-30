#!/usr/bin/env python3
"""The docs' samples against the files they are copied from.

Why it exists: README.md's Adopt section, a section of docs/ADOPTING.md,
docs/EVALUATING.md and docs/ACTIONS.md show the code of files in
Tests/AskCrossPostureTests, which
the package's tests compile: ReadmeDomain.swift, a domain over the app's own
rows, and ReadmeAssistantDomain.swift, a domain without rows, in the README;
SpotlightLibrary.swift, a domain over what is in Spotlight, in docs/ADOPTING.md;
LibraryAnswers.swift, an evaluation of the first, in docs/EVALUATING.md; and
LibraryActions.swift, what an app can do, in docs/ACTIONS.md. A copy
that drifts from its file shows an adopter code that nothing builds, and nothing
else compares the two.

The rule: every ```swift block between the README's `## Adopt` heading and the
next `## ` heading, every one in docs/ADOPTING.md's section on Spotlight and
every one in docs/EVALUATING.md and docs/ACTIONS.md, is a run of one of its page's sample files'
lines, word for word. Each file is longer than any one
block: the `#if` lines and the tests sit outside them, and a file's blocks are
separate runs of it, so each block is looked for as a whole, as consecutive
lines, in each file, and maps to the first that holds it. Scoped to the README's
Adopt section because the Install block above it is lines of a Package.swift,
which neither file holds.

A block that isn't found fails with a diff against the nearest lines of the
file it is closest to. The check also fails when a page has no Swift block to
compare, so a renamed heading can't turn it into a check of nothing, and when a
sample file has no block, so a sample its page stopped showing can't sit
unchecked.

usage: python3 -I scripts/check-readme-sample.py
"""

import difflib
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
TESTS = ROOT / "Tests" / "AskCrossPostureTests"
# Each page, the heading of the one section compared, or None for the whole
# page, and the files its blocks come from.
PAGES = [
    ("README.md", "## Adopt", [TESTS / "ReadmeDomain.swift", TESTS / "ReadmeAssistantDomain.swift"]),
    ("docs/ADOPTING.md", "## Searching what is already in Spotlight", [TESTS / "SpotlightLibrary.swift"]),
    ("docs/EVALUATING.md", None, [TESTS / "LibraryAnswers.swift"]),
    ("docs/ACTIONS.md", None, [TESTS / "LibraryActions.swift"]),
]


def fail(message):
    print(f"check-readme-sample: {message}", file=sys.stderr)
    sys.exit(1)


def swift_blocks(page, section, lines):
    """The Swift blocks of `page`, or of one `section` of it, each as (line
    number, lines)."""
    blocks = []
    in_section = section is None
    current = None
    for number, line in enumerate(lines, 1):
        if current is not None:
            if line.rstrip() == "```":
                blocks.append(current)
                current = None
            else:
                current[1].append(line)
        elif section is not None and line.startswith("## "):
            in_section = line.rstrip() == section
        elif in_section and line.rstrip() == "```swift":
            current = (number + 1, [])
    if current is not None:
        fail(f"{page}:{current[0] - 1}: a ```swift block never closes")
    return blocks


def find_run(lines, run):
    """Where `run` sits in `lines` as consecutive lines, or None."""
    for start in range(len(lines) - len(run) + 1):
        if lines[start:start + len(run)] == run:
            return start
    return None


def nearest(sample, block):
    """The stretch of `sample` that `block` is closest to, and where it starts.

    Bounded by the substantial runs the two share, so the diff shows the block's
    own region and not the rest of the file.
    """
    matcher = difflib.SequenceMatcher(None, sample, block, autojunk=False)
    shared = [m for m in matcher.get_matching_blocks() if m.size >= 3]
    if not shared:
        longest = matcher.find_longest_match(0, len(sample), 0, len(block))
        if longest.size == 0:
            return [], 0
        shared = [longest]
    first, last = shared[0], shared[-1]
    start = max(0, first.a - first.b)
    end = min(len(sample), last.a + len(block) - last.b)
    return sample[start:end], start


def closest(samples, block):
    """The sample `block` is most like, its stretch nearest the block, and where
    that stretch starts: the diff a failing block is shown against."""
    best = None
    for path, lines in samples.items():
        stretch, start = nearest(lines, block)
        score = difflib.SequenceMatcher(None, stretch, block, autojunk=False).ratio()
        if best is None or score > best[0]:
            best = (score, path, stretch, start)
    return best[1:]


def check(page, section, paths):
    """Compares one page's blocks with its sample files. Fails, or says what
    matched."""
    place = f"'{section}' in {page}" if section else page
    try:
        lines = (ROOT / page).read_text(encoding="utf-8").split("\n")
        samples = {path: path.read_text(encoding="utf-8").split("\n") for path in paths}
    except OSError as error:
        fail(str(error))

    blocks = swift_blocks(page, section, lines)
    if not blocks:
        fail(f"no ```swift block in {place}; the check would compare nothing")

    failed = False
    shown = {path: 0 for path in paths}
    for number, block in blocks:
        source = next(
            (path for path, code in samples.items() if block and find_run(code, block) is not None),
            None,
        )
        if source is not None:
            shown[source] += 1
            continue
        failed = True
        path, stretch, start = closest(samples, block)
        name = path.relative_to(ROOT)
        print(
            f"check-readme-sample: {page}:{number}: this block isn't a run of any sample "
            f"file's lines, word for word. Diff from the nearest lines of {name}, the file "
            "it is closest to, to the page's:",
            file=sys.stderr,
        )
        diff = difflib.unified_diff(
            stretch,
            block,
            fromfile=f"{name}:{start + 1}",
            tofile=f"{page}:{number}",
            lineterm="",
        )
        print("\n".join(diff), file=sys.stderr)
    if failed:
        fail(
            f"change {page}'s block or the file so they match; the file is the one "
            "the package's tests compile"
        )
    unshown = [path for path, count in shown.items() if count == 0]
    if unshown:
        fail(
            f"no ```swift block in {place} comes from "
            f"{', '.join(str(path.relative_to(ROOT)) for path in unshown)}; "
            "show its code there, or take it out of PAGES in this script"
        )
    counts = ", ".join(f"{count} from {path.name}" for path, count in shown.items())
    print(f"check-readme-sample: {len(blocks)} blocks of {page} match: {counts}", file=sys.stderr)


def main():
    for page, section, paths in PAGES:
        check(page, section, paths)
    return 0


if __name__ == "__main__":
    sys.exit(main())
