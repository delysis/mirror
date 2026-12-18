#!/usr/bin/env python3
"""Compare physical elbow and wrist placement across nearly identical exposure times."""

import argparse
import csv
import math
import os
from pathlib import Path
import subprocess
import sys
import tempfile


SEED = 43984107
WINDOW = range(93, 99)
JOINTS = ("right_elbow", "right_wrist")
KEYS = {(tick, lens, joint) for tick in WINDOW for lens in ("mac", "phone") for joint in JOINTS}


def sample(check, lead):
    course = f"sleeve-lead-{lead}"
    with tempfile.TemporaryDirectory() as folder:
        env = os.environ.copy()
        env.pop("MIRROR_HATHA_NOISE_SEED", None)
        subprocess.run(
            [check, "--hatha", folder, "0", "1", str(SEED), course],
            env=env, stdout=subprocess.DEVNULL, check=True,
        )
        rows = {}
        with (Path(folder) / (course + ".csv")).open(newline="") as stream:
            for row in csv.DictReader(stream):
                key = int(row["frame"]), row["lens"], row["joint"]
                if key not in KEYS:
                    continue
                if key in rows:
                    raise ValueError(f"Duplicate observation {key} at {lead} ms")
                truth = tuple(float(row["truth_" + axis]) for axis in "xyz")
                point = tuple(float(row["world_" + axis]) for axis in "xyz")
                velocity = float(row["velocity_error_mm_s"])
                if not all(map(math.isfinite, (*truth, *point, velocity))):
                    raise ValueError(f"Invalid observation {key} at {lead} ms")
                rows[key] = (truth, point, velocity)
        if rows.keys() != KEYS:
            raise ValueError(f"Missing observations at {lead} ms {KEYS - rows.keys()}")
        return rows


def compare(check, first, second):
    a, b = sample(check, first), sample(check, second)
    if any(a[k][0] != b[k][0] for k in KEYS):
        raise ValueError("Changing phase changed the reference trajectory")
    separation = max(math.dist(a[k][1], b[k][1]) for k in KEYS)
    absolute = max(math.dist(t, p) for run in (a, b) for t, p, _ in run.values())
    speed = max(v for run in (a, b) for _, _, v in run.values())
    return separation, absolute, speed


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("check", type=Path, help="Executable from scripts/test-render.sh")
    parser.add_argument("--verify", action="store_true")
    args = parser.parse_args()
    out = csv.writer(sys.stdout, lineterminator="\n")
    out.writerow(["lead_a_ms", "lead_b_ms", "peak_split_mm", "peak_error_mm", "velocity_error_mm_s"])
    failed = False
    for a, b, limit in (("6.75", "7", 5), ("6.906", "6.907", 1)):
        split, error, speed = compare(args.check.resolve(), a, b)
        out.writerow([a, b, round(split, 4), round(error, 2), round(speed, 2)])
        # Include velocity on the way into the window, from tick 92 to 93.
        failed |= split >= limit or error >= 135 or speed >= 2200
    if args.verify and failed:
        raise SystemExit("Unstable sleeve return")


if __name__ == "__main__":
    main()
