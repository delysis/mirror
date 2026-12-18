"""Compare a bilateral Hatha trace with an otherwise identical one-arm lift.

For each view, measure how far the reconstruction of each *unchanged*
anchor moves when the other arm takes a different path. These are absolute
world positions. Support and noise can change along with the silhouette.
"""
import argparse
import csv
import math
from pathlib import Path
import sys

from audit_motion import traces


def intervention(control, variant):
    side = None
    ticks = []
    if len(control) != len(variant):
        raise ValueError("unequal trace lengths")
    for i, (a, b) in enumerate(zip(control, variant)):
        if a[:3] != b[:3]:
            raise ValueError(f"time, pose or camera changed at frame {i+1}")
        moved = [j for j in a[3] if a[3][j] != b[3][j]]
        if not moved:
            continue
        for joint in moved:
            hand, part = joint.split("_")
            if part not in ("elbow", "wrist") or side not in (None, hand):
                raise ValueError(f"unrelated motion of {joint} at frame {i+1}")
            side = hand
        if max(math.dist(a[3][j], b[3][j]) for j in moved) > 100:
            ticks.append(i)
    if not ticks:
        raise ValueError("no unilateral motion greater than 100 mm")
    return side, ticks


def compare(first, second):
    a, control = first
    b, variant = second
    held, ticks = intervention(control, variant)
    for (lens, joint), track in a.items():
        other = b[lens, joint]
        if joint in (held+"_elbow", held+"_wrist"):
            continue
        missing_a = missing_b = changed = 0
        distances = []
        for i in ticks:
            p, q = track[i], other[i]
            missing_a += p.world is None
            missing_b += q.world is None
            changed += p.support != q.support
            if p.world is not None and q.world is not None:
                distances.append((math.dist(p.world, q.world), p.frame))
        distances.sort()
        n = len(distances)
        peak, frame = distances[-1] if n else (None, None)
        yield dict(held=held, lens=lens, joint=joint, ticks=len(ticks), paired=n,
                   missing_both_lift=missing_a, missing_one_lift=missing_b,
                   support_changes=changed, over100=sum(x > 100 for x, _ in distances),
                   p95_mm=distances[math.ceil(.95*n)-1][0] if n else None,
                   peak_mm=peak, peak_frame=frame)


def read(path):
    with path.open(newline="") as stream:
        return traces(csv.DictReader(stream))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("control", type=Path)
    parser.add_argument("variants", type=Path, nargs="+")
    args = parser.parse_args()
    control = read(args.control)
    rows = [dict(variant=path.name, **row) for path in args.variants
            for row in compare(control, read(path))]
    writer = csv.DictWriter(sys.stdout, list(rows[0]), lineterminator="\n")
    writer.writeheader()
    writer.writerows(rows)


if __name__ == "__main__":
    main()
