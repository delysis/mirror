"""Compare matched Hatha trials without dropping rejected scans or swapping seeds."""
import argparse
import csv
import math
import statistics
from pathlib import Path

SETUP = ("path", "build", "outfit", "yaw", "offset", "mac_pitch", "phone_pitch",
         "mac_focal", "phone_focal", "mac_fps", "phone_fps", "jitter_px", "occlusion",
         "seed", "scan", "reframing", "lens_bias")
SCORES = ("world_pck100", "frame_pck100", "frame_coverage", "triangulated_pck100")
PEAKS = ("worst_mm", "longest_failure_s", "planted_step_max_mm", "velocity_error_max_mm_s", "thorax_failure_s",
         "knee_max_mm", "knee_failure_s", "view_failure_s", "hip_failure_s", "shoulder_failure_s",
         "mac_rib_crossings", "phone_rib_crossings")


def read_trials(path):
    rows = {}
    with path.open(newline="") as source:
        for row in csv.DictReader(source):
            name = row["course"]
            if not name or name in rows or None in row or None in row.values():
                raise ValueError(f"malformed or duplicate trial in {path} at {name!r}")
            if int(row["frames"]) < 0:
                raise ValueError(f"negative frame count in {name}")
            for metric in SCORES:
                score = float(row[metric])
                if not 0 <= score <= 1 or (int(row["frames"]) == 0 and score != 0):
                    raise ValueError(f"invalid {metric} in {name}")
            rows[name] = row
    if not rows:
        raise ValueError(f"no trials in {path}")
    return rows


def compare(old, new):
    if old.keys() != new.keys():
        raise ValueError(f"different trials: {sorted(old.keys() ^ new.keys())}")
    for name, a in old.items():
        b = new[name]
        changed = [key for key in SETUP if a[key] != b[key]]
        if changed:
            raise ValueError(f"changed conditions in {name}: {changed}")
        if a["frames"] != b["frames"]:
            if 0 not in (int(a["frames"]), int(b["frames"])):
                raise ValueError(f"changed duration in {name}")
            print(name, "frames", a["frames"], "->", b["frames"])

    print(f"{len(old)} matched trials")
    for metric in SCORES + ("knee_min_pck400",) + PEAKS:
        rates = metric not in PEAKS
        # A lost scan has zero hits but no measured peak. Never award
        # it a decrease in maximum error. Skip unavailable comparisons.
        pairs = [(key, float(a[metric]), float(new[key][metric]))
                 for key, a in old.items()
                 if a.get(metric) and new[key].get(metric) and
                 (rates or (int(a["frames"]) and int(new[key]["frames"])))]
        if not pairs:
            continue
        if any(not math.isfinite(x) for _, a, b in pairs for x in (a, b)):
            raise ValueError(f"non-finite {metric}")
        better = [(key, (b - a) if rates else (a - b)) for key, a, b in pairs]
        up = sum(delta > 0 for _, delta in better)
        down = sum(delta < 0 for _, delta in better)
        print(f"{metric:24} {len(pairs):4} matched  {up:4} better  {down:4} worse", end="")
        if rates:
            before = statistics.mean(a for _, a, _ in pairs)
            after = statistics.mean(b for _, _, b in pairs)
            print(f"  {before:.2%} -> {after:.2%}", end="")
        print()
        for direction in (-1, 1):
            key, delta = max(better, key=lambda item: direction * item[1])
            if direction * delta > 0:
                print(f"    {key}  {old[key][metric]} -> {new[key][metric]}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("before", type=Path)
    parser.add_argument("after", type=Path)
    args = parser.parse_args()
    try:
        compare(read_trials(args.before), read_trials(args.after))
    except (OSError, KeyError, ValueError, csv.Error) as exc:
        parser.error(str(exc))
