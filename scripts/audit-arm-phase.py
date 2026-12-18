"""Measure arm sensitivity to one millisecond of phone exposure timing.

Compare adjacent runs at identical world times. A stable but misplaced wrist
can still fail the absolute error and direction checks in HathaMatrix.swift.
"""

import argparse
import csv
import math
import os
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

SCENE = "3388549661"
NOISE = "237551890"
COURSE = "mac-720-phone-sensor26-r-field"
WINDOW = range(1537, 1581)
HISTORIES = ("right-low", "left-low", "both")
JOINTS = ("right_elbow", "right_wrist", "left_elbow", "left_wrist")


def xyz(row, name):
    values = [row[f"{name}_{axis}"] for axis in "xyz"]
    if name == "world" and not any(values):
        return None
    point = tuple(map(float, values))
    if not all(map(math.isfinite, point)):
        raise ValueError(f"Invalid {name} at frame {row['frame']}")
    return point


def collect(check, history, lead):
    suffix = "" if history == "both" else "-" + history
    label = f"{COURSE}-lead-{lead}{suffix}"
    data = {(view, joint): {} for view in ("mac", "phone") for joint in JOINTS}
    with tempfile.TemporaryDirectory() as folder:
        subprocess.run([check, "--hatha", folder, "0", "1", SCENE, label], check=True,
                       env=dict(os.environ, MIRROR_HATHA_NOISE_SEED=NOISE), stdout=subprocess.DEVNULL)
        with (Path(folder) / (label + ".csv")).open(newline="") as source:
            for row in csv.DictReader(source):
                frame = int(row["frame"])
                if frame > WINDOW[-1]:
                    break
                if frame in WINDOW and row["joint"] in JOINTS:
                    samples = data[row["lens"], row["joint"]]
                    if frame in samples:
                        raise ValueError(f"Duplicate frame {frame} in {label}")
                    samples[frame] = (row["time_s"], xyz(row, "truth"), xyz(row, "world"))
    if any(sorted(samples) != list(WINDOW) for samples in data.values()):
        raise ValueError(f"Incomplete motion in {label}")
    return data


def compare(history, lead, previous, current):
    for (view, joint), samples in current.items():
        shifts = {}
        mismatched = 0
        for frame, (time, truth, world) in samples.items():
            old_time, old_truth, old_world = previous[view, joint][frame]
            if time != old_time or truth != old_truth:
                raise ValueError(f"Different reference motion at {history} {lead} {frame}")
            if old_world is None or world is None:
                mismatched += old_world != world
            else:
                shifts[frame] = math.dist(old_world, world)
        peak = max(shifts, key=shifts.get, default=None)
        yield dict(history=history, view=view, joint=joint, start_ms=lead-1, end_ms=lead,
                   compared=len(shifts), one_missing=mismatched,
                   both_missing=len(WINDOW)-len(shifts)-mismatched,
                   above100=sum(d > 100 for d in shifts.values()),
                   above300=sum(d > 300 for d in shifts.values()),
                   peak_frame=peak, peak_mm=shifts.get(peak), frame1561_mm=shifts.get(1561))


def sweep(check, workers, histories):
    with ThreadPoolExecutor(workers) as pool:
        for history in histories:
            runs = pool.map(lambda ms: collect(check, history, ms), range(33))
            previous = next(runs)
            for lead, current in enumerate(runs, 1):
                yield from compare(history, lead, previous, current)
                previous = current


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("check", type=Path, help="test executable from scripts/test-render.sh")
    parser.add_argument("--workers", type=int, default=3)
    parser.add_argument("--history", choices=HISTORIES, help="run one approach to the floor pose")
    parser.add_argument("--verify", action="store_true",
                        help="require both arms, limit shifts to 150 mm and the two regression windows to 100 mm")
    args = parser.parse_args()
    rows = list(sweep(args.check.resolve(), args.workers, [args.history] if args.history else HISTORIES))
    writer = csv.DictWriter(sys.stdout, list(rows[0]), lineterminator="\n")
    writer.writeheader()
    writer.writerows(rows)
    if args.verify:
        failures = []
        for row in rows:
            # Check the entire transition. A change in the forearm can
            # move the peak to an earlier frame or to the opposite side.
            limit = 100 if row["start_ms"] in (2, 14) else 150
            if row["compared"] != len(WINDOW) or row["peak_mm"] > limit:
                failures.append(f"{row['history']} {row['view']} {row['joint']} at "
                                f"{row['start_ms']}–{row['end_ms']} ms "
                                f"(peak {row['peak_mm']} mm at {row['peak_frame']}, "
                                f"{row['compared']}/{len(WINDOW)} compared)")
        if failures:
            sys.exit("Arm depth lost or unstable in " + ", ".join(failures))
