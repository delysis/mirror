"""Compare per-joint Hatha traces. Distinguish regained coverage from accuracy."""
import argparse
import csv
import math
import sys
from itertools import zip_longest
from pathlib import Path

FIELDS = ("samples", "gained_hits", "lost_hits", "recovered", "recovered_hits",
          "recovered_ge400", "peak_recovered_mm", "lost", "peak_increase_mm",
          "peak_frame", "peak_joint")
IDENTITY = ("frame", "time_s", "pose", "lens", "joint", "range_mm", "focal_px",
            "truth_x", "truth_y", "truth_z", "support")
JOINTS = {side + "_" + part for side in ("left", "right")
          for part in ("shoulder", "elbow", "wrist", "hip", "knee", "ankle")}


def samples(path):
    with path.open(newline="") as source:
        frame = 0
        seen = set()
        for row in csv.DictReader(source):
            if None in row or None in row.values():
                raise ValueError(f"malformed sample in {path}")
            number = int(row["frame"])
            if number == frame + 1 and (frame == 0 or len(seen) == 24):
                seen.clear()
                frame = number
            key = row["lens"], row["joint"]
            if (frame != number or number < 1 or key in seen
                    or key[0] not in ("mac", "phone") or key[1] not in JOINTS):
                raise ValueError(f"missing or duplicate sample in {path} at {number}, {key}")
            seen.add(key)
            error = float(row["error_mm"]) if row["error_mm"] else None
            if error is not None and (not math.isfinite(error) or error < 0):
                raise ValueError(f"invalid error in {path} at {number}, {key}")
            yield tuple(row[k] for k in IDENTITY), error
        if len(seen) != 24:
            raise ValueError(f"incomplete last frame in {path}")


def compare(before, after):
    out = {name: dict.fromkeys(FIELDS, 0) for name in ("mac", "phone")}
    for a, b in zip_longest(samples(before), samples(after)):
        if a is None or b is None:
            raise ValueError("different trace durations")
        (key, old), (other, new) = a, b
        if key != other:
            raise ValueError(f"different motion or evidence at {key} versus {other}")
        frame, _, _, lens, joint = key[:5]
        c = out[lens]
        c["samples"] += 1
        old_hit = old is not None and old < 100
        new_hit = new is not None and new < 100
        c["gained_hits"] += new_hit and not old_hit
        c["lost_hits"] += old_hit and not new_hit
        if old is None and new is not None:
            c["recovered"] += 1
            c["recovered_hits"] += new < 100
            c["recovered_ge400"] += new >= 400
            c["peak_recovered_mm"] = max(c["peak_recovered_mm"], new)
        elif new is None and old is not None:
            c["lost"] += 1
        elif old is not None and new is not None and new - old > c["peak_increase_mm"]:
            c["peak_increase_mm"] = new - old
            c["peak_frame"] = frame
            c["peak_joint"] = joint
    return out


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("before", type=Path)
    parser.add_argument("after", type=Path)
    args = parser.parse_args()
    try:
        report = compare(args.before, args.after)
    except (OSError, KeyError, ValueError, csv.Error) as exc:
        parser.error(str(exc))
    writer = csv.writer(sys.stdout, lineterminator="\n")
    writer.writerow(["lens", *FIELDS])
    for lens, row in report.items():
        writer.writerow([lens, *[row[k] for k in FIELDS]])
