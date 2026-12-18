"""Score both arms during Chair or Cat across camera exposure offsets.

Vary phone exposure from 0 to 32 ms before the Mac. Keep the full approach
to each hold and use the same world time for adjacent-lead comparisons.
HathaMatrix also checks the default 8 ms case frame by frame.
"""
import argparse
import csv
import math
import os
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
from itertools import islice
from pathlib import Path

from audit_motion import JOINTS, LENSES, traces, velocity, report

CHAIR = (
    ("211266", "712483", "mac-center-phone-sensor26-l-stress"),
    ("217912", "984251", "mac-1080-phone-main26-l-stress"),
)
CAT = (("216513", "671503", "mac-720-phone-crop-l-stress"),)


def run(check, test, lead, first, last):
    seed, noise, course = test
    label = f"{course}-lead-{lead}"
    with tempfile.TemporaryDirectory() as tmp:
        subprocess.run([check, "--hatha", tmp, "0", "1", seed, label], check=True,
                       env=dict(os.environ, MIRROR_HATHA_NOISE_SEED=noise), stdout=subprocess.DEVNULL)
        with (Path(tmp) / (label + ".csv")).open(newline="") as source:
            # Include the tick just before the window to score the first step.
            count = last * len(JOINTS) * len(LENSES)
            tracks, identity = traces(islice(csv.DictReader(source), count))
    if len(identity) != last:
        raise ValueError(f"Short trace in {label}")
    arms = {k: points[first-2:] for k, points in tracks.items()
            if k[1].endswith(("_elbow", "_wrist"))}
    # Occlusion may change with exposure time. The pose, optics and reference
    # trajectory at each display tick must stay the same.
    return arms, [sample[:4] for sample in identity[first-2:]]


def score(points, prior):
    errors, speeds, deltas = {}, {}, {}
    jumps = quiet = 0
    prefix = 0
    for i, p in enumerate(points[1:], 1):
        if p.world is None:
            continue
        errors[p.frame] = math.dist(p.world, p.truth)
        if i == prefix + 1:
            prefix = i
        if prior and prior[i].world is not None:
            deltas[p.frame] = math.dist(p.world, prior[i].world)
        q = points[i-1]
        if q.world is None:
            continue
        speeds[p.frame] = math.hypot(*velocity(q, p)) / 1000
        jumps += math.dist(p.error, q.error) >= 100
        quiet += math.dist(p.world, q.world) >= 100 and math.dist(p.truth, q.truth) < 20
    row = dict(ticks=len(points)-1, located=len(errors), prefix=prefix, under100=sum(e < 100 for e in errors.values()),
               steps=len(speeds), jumps100=jumps, quiet100=quiet,
               compared=len(deltas) if prior else None,
               splits100=sum(d >= 100 for d in deltas.values()) if prior else None)
    for name, data in (("mm", errors), ("m_s", speeds), ("split_mm", deltas)):
        peak = max(data, key=data.get, default=None)
        row["peak_" + name] = round(data[peak], 4) if peak else None
        row["frame_" + name] = peak
    motion = report(points)
    row["extra_mm"] = motion["extra_path_mm"]
    row["peak_dv_m_s"] = motion["dv_m_s"]
    return row


def sweep(check, workers, cat):
    first, last = (639, 658) if cat else (976, 1002)
    with ThreadPoolExecutor(workers) as pool:
        for test in (CAT if cat else CHAIR):
            previous = reference = None
            runs = pool.map(lambda lead: run(check, test, lead, first, last), range(33))
            for lead, (tracks, identity) in enumerate(runs):
                if reference is not None and reference != identity:
                    raise ValueError(f"Reference changed for {test} at {lead} ms")
                for key, points in tracks.items():
                    yield dict(seed=test[0], noise=test[1], course=test[2], lead_ms=lead,
                               lens=key[0], joint=key[1], **score(points, previous and previous[key]))
                previous, reference = tracks, identity


def verify(rows, cat):
    target = "right_wrist" if cat else "left_wrist"
    for row in rows:
        if row["joint"] != target:
            continue
        if cat:
            if (row["steps"] != row["ticks"] or row["under100"] != row["ticks"] or
                    row["peak_m_s"] > 1 or row["extra_mm"] is None or row["extra_mm"] > 75 or
                    (row["lead_ms"] and (row["compared"] != row["ticks"] or row["peak_split_mm"] > 50))):
                raise SystemExit(f"Cat wrist regression at {row['lead_ms']} ms on {row['lens']}: {row}")
            continue
        # In the second Chair course both cameras lose the left wrist.
        # Require the entire lead-in and the short inferred tail.
        interrupted = row["seed"] == CHAIR[1][0]
        required = 16 if interrupted else row["ticks"]
        if (row["prefix"] < required or row["steps"] < required or
                row["peak_mm"] > 250 or row["peak_m_s"] > (2 if interrupted else 6) or
                (row["lead_ms"] and (row["compared"] < required or
                                     row["peak_split_mm"] > (100 if interrupted else 175)))):
            raise SystemExit(f"Chair wrist regression in {row['course']} "
                             f"at {row['lead_ms']} ms on {row['lens']}: {row}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("check", type=Path, help="Combined checker from scripts/test-render.sh")
    parser.add_argument("--workers", type=int, default=3)
    parser.add_argument("--cat", action="store_true", help="score the Cat hold instead of Chair")
    parser.add_argument("--verify", action="store_true",
                        help="check target wrist coverage, position, velocity and timing sensitivity")
    args = parser.parse_args()
    rows = list(sweep(args.check.resolve(), args.workers, args.cat))
    writer = csv.DictWriter(sys.stdout, list(rows[0]), lineterminator="\n")
    writer.writeheader()
    writer.writerows(rows)
    if args.verify:
        verify(rows, args.cat)
