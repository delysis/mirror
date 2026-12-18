#!/usr/bin/env python3
"""Summarize check --ankles FILE, counting both rigs after each exposure."""

import argparse
import csv
import math
import sys
from collections import Counter, defaultdict


def read(path):
    trials = defaultdict(list)
    with open(path, newline="") as source:
        for row in csv.DictReader(source):
            key = row["setup"], row["pose"], int(row["angle_deg"])
            trials[key].append(row)
    return trials


def verify(trials, split=False):
    expected = {"cobra": [0, 20, 45, 75, 105, 130], "plank": [0, 35, 75, 110],
                "lunge": [0, 20, 45], "tuck": [0, 20], "lift": [15, 30],
                "pigeon": [0], "raisedPigeon": [0]}
    if split:
        expected = {"sweep": [-15, 0, 15, 25], "kick": [15, 30, 45]}
    setups = {"field", "ideal", "mirror", "oblique"}
    if set(trials) != {(s, p, a) for s in setups for p in expected for a in expected[p]}:
        raise SystemExit("Incomplete ankle trials")
    for key, rows in trials.items():
        setup, pose, angle = key
        rate = 30 if setup == "oblique" else 15
        times = [("mac", t / 30) for t in range(22)]
        times += [("phone", t / rate - 0.008) for t in range(1, int(0.708 * rate) + 1)]
        counts = Counter((r["event"], r["view"], round(float(r["ms"]))) for r in rows)
        if counts != Counter((e, v, round(t * 1000)) for e, t in times for v in ("mac", "phone")):
            raise SystemExit(f"Incomplete exposures in {key}")
        if any(not math.isfinite(float(r[k])) for r in rows for k in ("ankle_mm", "knee_mm") if r[k]):
            raise SystemExit(f"Nonfinite distance in {key}")
        if split:
            if any(not r[k] for r in rows if float(r["ms"]) >= 400 for k in ("ankle_mm", "knee_mm")):
                raise SystemExit(f"Missing joint after full return in {key}")
        # Allow censored samples only in configurations with measured gaps.
        # A missing ankle cannot substitute for choosing the correct depth.
        if pose == "kick" and angle in (15, 30) and setup in ("ideal", "mirror"):
            limit, missing = 100, 22
        elif pose == "sweep" and angle == 15 and setup == "oblique":
            limit, missing = 100, 28
        elif pose == "kick" and angle == 45 and setup in ("ideal", "mirror"):
            limit, missing = 120, 10
        elif pose == "lift" and angle == 30 and setup in ("ideal", "mirror"):
            limit, missing = 125, 0
        elif pose == "sweep" and angle == 25 and setup == "oblique":
            limit, missing = 180, 28
        elif pose == "sweep" and angle == 25 and setup == "field":
            limit, missing = 450, 12
        elif pose == "pigeon":
            limit, missing = 500, {"field": 12, "oblique": 4}.get(setup, 0)
        elif pose == "raisedPigeon":
            limit, missing = 200, 48 if setup == "oblique" else 36
        elif pose == "cobra" and angle == 0 and setup != "field":
            limit, missing = 110, 0
        elif pose == "cobra" and angle == 20 and setup in ("ideal", "mirror"):
            limit, missing = 125, 0
        elif pose == "cobra" and angle == 20 and setup == "field":
            limit, missing = 250, 12
        else:
            continue
        for joint in ("ankle_mm", "knee_mm"):
            values = [float(r[joint]) for r in rows if r[joint]]
            if len(rows) - len(values) > missing or max(values) >= limit:
                raise SystemExit(f"Failed {key} {joint}: {len(rows)-len(values)} absent, "
                                 f"peak {max(values, default=0):.1f} mm")


def summary(rows):
    errors = [float(r["ankle_mm"]) for r in rows if r["ankle_mm"]]
    knees = [float(r["knee_mm"]) for r in rows if r["knee_mm"]]
    peaks = [round(max(a), 1) if a else "" for a in (errors, knees)]
    return [len(rows), len(rows)-len(errors), sum(e < 100 for e in errors), *peaks]


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("file")
    parser.add_argument("--verify", action="store_true")
    parser.add_argument("--split", action="store_true", help="audit --ankles FILE --split")
    args = parser.parse_args()
    trials = read(args.file)
    if args.verify:
        verify(trials, args.split)
    output = csv.writer(sys.stdout, lineterminator="\n")
    output.writerow(["setup", "pose", "angle_deg", "phase", "samples", "ankle_missing",
                     "ankle_under100", "ankle_peak_mm", "knee_peak_mm"])
    for key, rows in trials.items():
        # First phone frame with a knee follows the 200 ms Mac exposure.
        # The 400 ms Mac frame restores both landmarks in the frontal view.
        phases = [("mono", 0, 400), ("return", 400, math.inf)]
        if args.split:
            knee = min(float(r["ms"]) for r in rows if r["event"] == "phone" and float(r["ms"]) >= 200)
            phases[:1] = [("mono", 0, knee), ("split", knee, 400)]
        for phase, start, end in phases:
            window = [r for r in rows if start <= float(r["ms"]) < end]
            output.writerow([*key, phase, *summary(window)])
