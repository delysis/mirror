"""Compare joint depth failures as the phone exposure slides across one Mac tick.

One row per joint, view and lead. Distances are 3D unless marked px. Missing
positions count separately. Motion needs two samples inside the window.
step_error_mm measures change in chest-relative error. Velocity error and
planted travel include root motion. Planted travel requires a stationary
true foot. Each *_time gives the last display tick at the peak, in frames.
"""
import argparse
import csv
import math
import os
import statistics
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

# The unmodified Swift test also checks the default lead in both rigs.
CASES = (
    (213719, "mac-center-phone-main24-r-field", 881609, "left_wrist", 1734, 1754),
    (217019, "mac-720-phone-sensor26-r-field", None, "left_wrist", 324, 355),
    (211266, "mac-1080-phone-sensor26-r-stress", 712483, "left_ankle", 978, 1080),
)
# Joint disappearance and reacquisition during Low Cobra and a fold.
RECOVERY = (
    (216513, "mac-1080-phone-sensor26-l-stress", 671503, "right_wrist", 562, 580),
    (216513, "mac-1080-phone-sensor26-l-stress", 172607821, "right_wrist", 562, 590),
    (216513, "mac-1080-phone-sensor26-l-stress", 671503, "right_ankle", 1297, 1344),
    (211258, "mac-1080-phone-main24-r-stress", 639205, "left_ankle", 1590, 1608),
)
# Low Cobra and Downward Dog returns, including opposite-camera gaps.
SPLIT = (
    (2317029, "mac-720-phone-sensor-r-field", 8930145, "left_ankle", 1336, 1355),
    (2317029, "mac-720-phone-sensor-r-field", 8930145, "left_ankle", 1218, 1236),
    (211266, "mac-720-phone-sensor26-r-stress", 712483, "left_ankle", 1550, 1584),
    (213719, "mac-1080-phone-main24-r-stress", 11033915, "left_wrist", 1063, 1076),
)
# An ankle returning without a knee, plus two rapid wrist reversals.
REVERSAL = (
    (217356, "mac-center-phone-crop-r-stress", 851287, "left_ankle", 1325, 1353),
    (217356, "mac-center-phone-crop-r-field", 851287, "left_ankle", 1325, 1353),
    (217019, "mac-1080-phone-ultra13-r-stress", None, "left_wrist", 336, 356),
    (211266, "mac-1080-phone-main26-r-stress", 712483, "left_wrist", 1560, 1586),
)
# One missing elbow and a returning wrist, plus two fold controls.
CARRY = (
    (217019, "mac-center-phone-sensor-r-field", None, "left_wrist", 1734, 1754),
    (217912, "mac-center-phone-ultra13-l-stress", 984251, "right_wrist", 1830, 1848),
    (219203, "mac-720-phone-sensor26-r-field", 394529, "left_wrist", 1523, 1542),
    (218306, "mac-720-phone-sensor-r-field", 482671, "left_wrist", 1580, 1590),
    (218306, "mac-1080-phone-crop-r-field", 482671, "left_wrist", 327, 338),
    (217019, "mac-center-phone-main26-r-stress", None, "left_wrist", 336, 356),
)
# A cropped elbow, a far arm hidden in profile and an overhead depth ambiguity.
OCCLUSION = (
    (5620407, "mac-1080-phone-main24-r-stress", 7830119, "left_wrist", 345, 351),
    (191291093, "mac-1080-phone-main24-r-stress", 43702161, "left_wrist", 1735, 1754),
    (191291093, "mac-center-phone-sensor-r-field", 43702161, "left_wrist", 342, 360),
)
POSITION = ("error_mm", "error_px")
MOTION = ("step_error_mm", "velocity_error_mm_s", "planted_step_mm")


def score(check, case, lead):
    seed, course, noise, joint, start, end = case
    name = f"{course}-lead-{lead}"
    env = os.environ.copy()
    env.pop("MIRROR_HATHA_NOISE_SEED", None)
    if noise is not None:
        env["MIRROR_HATHA_NOISE_SEED"] = str(noise)
    views = {"mac": [], "phone": []}
    with tempfile.TemporaryDirectory() as folder:
        subprocess.run([check, "--hatha", folder, "0", "1", str(seed), name],
                       check=True, env=env, stdout=subprocess.DEVNULL)
        with (Path(folder) / (name + ".csv")).open(newline="") as source:
            for row in csv.DictReader(source):
                tick = int(row["frame"])
                if tick > end:
                    break
                if tick >= start and row["joint"] == joint:
                    views[row["lens"]].append(row)
    result = []
    for view, rows in views.items():
        if [int(row["frame"]) for row in rows] != list(range(start, end + 1)):
            raise ValueError(f"Incomplete {name} {view} {joint} trace")
        record = dict(seed=seed, course=course, noise=noise, lead_ms=lead, joint=joint,
                      start=start, end=end, view=view, missing=sum(not r["error_mm"] for r in rows))
        for key in POSITION + MOTION:
            samples = rows[1:] if key in MOTION else rows
            values = [(float(r[key]), int(r["frame"])) for r in samples if r[key]]
            if any(not math.isfinite(value) for value, _ in values):
                raise ValueError(f"Nonfinite {name} {view} {joint} {key}")
            record[key], record[key + "_time"] = max(values, default=(None, None))
            record[key + "_mean"] = statistics.mean(v for v, _ in values) if values else None
        result.append(record)
    return result


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("check", type=Path, help="executable from scripts/test-render.sh")
    parser.add_argument("--workers", type=int, default=3)
    parser.add_argument("--lead", type=int, choices=range(33), help="one phone lead in ms")
    selection = parser.add_mutually_exclusive_group()
    selection.add_argument("--split", action="store_true", help="test the split visibility windows")
    selection.add_argument("--recovery", action="store_true", help="test the limb recovery windows")
    selection.add_argument("--reversal", action="store_true", help="test depth reversals and rebound")
    selection.add_argument("--carry", action="store_true", help="test extended arms with one elbow")
    selection.add_argument("--occlusion", action="store_true", help="test near-arm overlap and profile returns")
    args = parser.parse_args()
    leads = range(33) if args.lead is None else [args.lead]
    cases = (OCCLUSION if args.occlusion else CARRY if args.carry else
             REVERSAL if args.reversal else
             SPLIT if args.split else RECOVERY if args.recovery else CASES)
    trials = [(case, lead) for case in cases for lead in leads]
    with ThreadPoolExecutor(args.workers) as pool:
        writer = None
        for pair in pool.map(lambda item: score(args.check.resolve(), *item), trials):
            if writer is None:
                writer = csv.DictWriter(sys.stdout, list(pair[0]), lineterminator="\n")
                writer.writeheader()
            writer.writerows(pair)
