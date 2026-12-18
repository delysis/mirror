"""Run the leg regressions at each integer phone lead from 0 to 32 ms."""
import argparse
import csv
import os
import statistics
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

# The Swift suite selects the regression windows and checks every exposure.
CASES = ((23, "mac-center-phone-sensor26-r-stress", "left", None),
         (21, "mac-center-phone-sensor-r-stress", "left", None),
         (20261217, "mac-720-phone-crop-r-stress", "left", None))
RECOVERY = ((218901, "mac-720-phone-crop-r-field", "right", 97462),
            (214137, "mac-1080-phone-sensor26-l-stress", "right", None),
            (172313, "mac-center-phone-crop-l-stress", "left", None))
EXTENSION = ((4050290423, "mac-center-phone-crop-r-field", "left", 174236390),
             (3630361793, "mac-1080-phone-crop-r-field", "left", 2637904321))
COURSE = ("worst_mm", "unlocated", "world_pck100", "hip_axis_p95_deg", "thorax_p95_deg",
          "scale_p95", "planted_step_max_mm", "velocity_error_max_mm_s")


def score(check, seed, course, side, noise, lead):
    label = f"{course}-lead-{lead}"
    env = os.environ.copy()
    if noise is not None:
        env["MIRROR_HATHA_NOISE_SEED"] = str(noise)
    with tempfile.TemporaryDirectory() as folder:
        command = [check, "--hatha", folder, "0", "1", str(seed), label]
        result = subprocess.run(command, check=True, stdout=subprocess.PIPE, text=True, env=env)
        with (Path(folder) / "part-0.csv").open(newline="") as source:
            summary, = csv.DictReader(source)
        reports = list(csv.DictReader(s for s in result.stdout.splitlines() if s.startswith("HathaLeg,")))
        first, last = int(reports[0]["from_frame"]), int(reports[0]["to_frame"])
        if first <= 1 or summary["course"] != label or len(reports) != 8 or any(
            r["course"] != course or int(r["lead_ms"]) != lead or
            int(r["mac_n"]) != last-first+1 or int(r["phone_n"]) < 1 for r in reports
        ):
            raise ValueError(f"Incomplete exposure audit for {label}")
        output = dict(seed=seed, course=course, lead_ms=lead, first=first, last=last)
        detailed = noise is not None
        if detailed:
            output.update(side=side, noise=noise)
        output.update((key, summary[key]) for key in COURSE)
        with (Path(folder) / (label + ".csv")).open(newline="") as source:
            rows = [row for row in csv.DictReader(source) if first <= int(row["frame"]) <= last]
        for lens in ("mac", "phone"):
            for joint, link in (("ankle", "shin"), ("knee", "thigh")):
                samples = [r for r in rows if r["lens"] == lens and r["joint"] == side + "_" + joint]
                if [int(r["frame"]) for r in samples] != list(range(first, last+1)):
                    raise ValueError(f"Incomplete {lens} {joint} trace for {label}")
                prefix = f"{lens}_{joint}_"
                errors = [float(r["error_mm"]) for r in samples if r["error_mm"]]
                output[prefix+"missing"] = len(samples) - len(errors)
                output[prefix+"mean_mm"] = round(statistics.mean(errors), 2) if errors else ""
                output[prefix+"peak_mm"] = round(max(errors), 2) if errors else ""
                # Only score changes where both endpoints are inside this window.
                for key, name in (("velocity_error_mm_s", "speed"), ("planted_step_mm", "step_mm")):
                    changes = [float(r[key]) for r in samples[1:] if r[key]]
                    output[prefix+name] = round(max(changes), 2) if changes else ""
                report, = (r for r in reports if (r["lens"], r["side"], r["link"]) == (lens, side, link))
                for key in ("missing_n", "over45_n", "over90_n", "angle_max_deg", "step_max_mm"):
                    output[prefix+key] = round(float(report[key]), 2) if report[key] else ""
                if detailed and joint == "knee":
                    for key in ("axis_missing_n", "axis_max_deg"):
                        output[lens+"_"+key] = round(float(report[key]), 2) if report[key] else ""
        return output


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("check", type=Path, help="test executable from scripts/test-render.sh")
    parser.add_argument("--workers", type=int, default=3)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--recovery", action="store_const", dest="suite", const=RECOVERY,
                      help="exercise the crop, chair and lunge handoffs")
    mode.add_argument("--extension", action="store_const", dest="suite", const=EXTENSION,
                      help="exercise foreshortened legs and genuine bends")
    parser.set_defaults(suite=CASES)
    args = parser.parse_args()
    if "MIRROR_HATHA_NOISE_SEED" in os.environ:
        parser.error("these windows set the noise sequence per case")
    cases = [(args.check.resolve(), *case, lead) for lead in range(33)
             for case in args.suite]
    with ThreadPoolExecutor(args.workers) as pool:
        writer = None
        for row in pool.map(lambda case: score(*case), cases):
            if writer is None:
                writer = csv.DictWriter(sys.stdout, list(row), lineterminator="\n")
                writer.writeheader()
            writer.writerow(row)
