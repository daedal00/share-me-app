#!/usr/bin/env python3
"""Prints the xcodebuild arguments for one part of the iPhone tests, so the parts can run at the same time.

    ui_test_parts.py pictures-1 | pictures-2 | rest-1 | rest-2

The pictures are the UI tests called testDesign. rest-2 runs everything the other parts don't name, the unit tests
included, so a test can't be left out.
"""
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
PARTS = ["pictures-1", "pictures-2", "rest-1", "rest-2"]
# Seconds measured on CI, for an even split. They needn't be exact, and a test missing here counts as USUAL.
USUAL = 35
SECONDS = {
    "testDesignDark": 310, "testDesignLight": 290, "testDesignThreeDark": 230, "testDesignThreeLight": 225,
    "testDesignTwoDark": 125, "testDesignTwoLight": 125, "testDesignCollectionsDark": 107,
    "testDesignCollectionsLight": 87, "testDesignCollectionsLargeText": 82, "testPlanningAndPlaying": 109,
    "testOnboardingThenPaywallAfterFiveSavesThenOfferOnce": 90, "testLibraryAndDetails": 85,
    "testProScalesAndCombinesGroceries": 78, "testFinishingARecipe": 74, "testNothingIsReadByAIWithoutPermission": 70,
    "testAddingWhatIsAlreadySaved": 61, "testDailyPickIsOfferedOnceAfterFirstUse": 61, "testCollections": 55,
    "testBringingSavesNamingThemAndUndo": 75, "testDesignBringingDark": 60, "testDesignBringingLight": 60,
    "testDesignBringingLargeText": 75, "testStartingACollection": 52, "testForgottenSavesComeBack": 48,
}


def split(tests, already=0):
    """Two lists that take about as long. The second starts with `already` seconds of other work."""
    lists, totals = ([], []), [0, already]
    for test in sorted(tests, key=lambda t: (-SECONDS.get(t, USUAL), t)):
        shorter = 0 if totals[0] <= totals[1] else 1
        lists[shorter].append(test)
        totals[shorter] += SECONDS.get(test, USUAL)
    return lists


def parts():
    found = []
    for file in sorted((ROOT / "ShareMeUITests").glob("*.swift")):
        suite = None
        for line in file.read_text().splitlines():
            if match := re.match(r"\s*(?:final )?class (\w+): XCTestCase", line):
                suite = match[1]
            elif suite and (match := re.match(r"\s*func (test\w+)\(", line)):
                found.append((suite, match[1]))
    suites = {test: suite for suite, test in found}
    if not found or len(suites) != len(found):
        sys.exit("No UI tests found, or two with the same name.")
    pictures = split([t for t in suites if t.startswith("testDesign")])
    rest = split([t for t in suites if not t.startswith("testDesign")])
    return {name: [f"ShareMeUITests/{suites[t]}/{t}" for t in tests] for name, tests in zip(PARTS, [*pictures, *rest])}


if __name__ == "__main__":
    if len(sys.argv) != 2 or sys.argv[1] not in PARTS:
        sys.exit(__doc__)
    chosen, all_parts = sys.argv[1], parts()
    if chosen == "rest-2":
        print("\n".join(f"-skip-testing:{t}" for name in PARTS[:3] for t in all_parts[name]))
    else:
        print("\n".join(f"-only-testing:{t}" for t in all_parts[chosen]))
