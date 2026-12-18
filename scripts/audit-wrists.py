"""Score both rendered wrists after every submission. Run with the combined test executable.

One CSV row per trial, then one per condition. Rates are percentages of opportunities.
World and ray errors measure reconstruction even offscreen. The view score requires
an in-frame target, a live exposure, an in-frame estimate, no rib contact and <100 mm
world error. Each movement direction uses the depth change over six Mac ticks.
A rejected scan has no samples. The gap challenge repeats seven rigs on both sides,
omitting the cropped rig whose six reach scans were rejected in the original study.
"""
import argparse
import csv
import math
import statistics
import subprocess
import sys
import tempfile
from collections import defaultdict, deque
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path


def rate(hits, count):
    return round(100 * hits / count, 3) if count else None


def p95(values):
    if len(values) < 2:
        return values[0] if values else None
    return round(statistics.quantiles(values, n=100, method="inclusive")[94], 2)


class Score:
    def __init__(self):
        self.n = self.hits = self.rays = self.jumps = self.static = self.flips = 0
        self.in_frame = self.view_hits = self.stale = self.contacts = 0
        self.moving = self.correct = self.rejected = 0
        self.world, self.pixel, self.depth = [], [], []
        self.peak = 0

    def add(self, world, ray, px, depth, step, still, velocity, flip, moving, correct, target, drawn, live, contact):
        self.in_frame += target
        self.view_hits += target and drawn and live and not contact and world < 100
        self.stale += not live
        self.contacts += contact
        self.n += 1
        self.hits += world < 100
        self.rays += ray < 100
        self.jumps += step > 100
        self.static += step > 100 and still
        self.flips += flip
        self.moving += moving
        self.correct += correct
        self.peak = max(self.peak, velocity)
        if math.isfinite(world):
            self.world.append(world)
            self.depth.append(depth)
        if math.isfinite(px):
            self.pixel.append(px)

    def row(self, course, group):
        return dict(course=course, group=group, rejected=self.rejected, samples=self.n,
                    in_frame=self.in_frame, view100_pct=rate(self.view_hits, self.in_frame),
                    unavailable=self.stale, contacts=self.contacts,
                    missing=self.n - len(self.world), world100_pct=rate(self.hits, self.n),
                    ray100_pct=rate(self.rays, self.n), world_p95_mm=p95(self.world),
                    world_max_mm=round(max(self.world), 2) if self.world else None,
                    depth_p95_mm=p95(self.depth), pixel_p95=p95(self.pixel),
                    jumps100=self.jumps, static_jumps100=self.static,
                    velocity_max_mm_s=round(self.peak, 2) if self.n else None,
                    depth_flips=self.flips, moving=self.moving,
                    direction_pct=rate(self.correct, self.moving))


def groups(course, i, segment, ms, view, direction):
    yield "all"
    if direction:
        yield direction
    if course == "gap":
        # Relative to the first nominal return, including any residual occlusion.
        if math.isfinite(ms):
            yield "masked" if ms < 0 else "first250ms" if ms <= 250 else "later"
    else:
        variant = i // 2 % 3
        yield ("base", "elbow-loss", "label-swap")[variant]
        if 2 <= segment <= 6:
            yield "press"
            if not variant and not view and direction:
                yield "press-" + direction + "-front"
        elif 7 <= segment <= 13:
            yield "behind-hip"
        elif 14 <= segment <= 19:
            yield "cross-retrieve"
        elif 20 <= segment <= 23:
            yield "stagger"
        elif 24 <= segment <= 29:
            yield "low-shelf"


def score(path, course, i, totals):
    trial = Score()
    if path is None:
        trial.rejected = 1
        totals["all"].rejected += 1
        return trial
    previous, display = {}, {}
    history = defaultdict(lambda: deque(maxlen=6))
    ticks = defaultdict(int)
    with path.open(newline="") as stream:
        for row in csv.DictReader(stream):
            t, event, view, arm = (float(row[key]) for key in ("time", "event", "view", "arm"))
            key = view, arm

            def point(prefix):
                return tuple(float(row[prefix + "_" + axis]) for axis in "xyz")

            truth, output = point("truth"), point("world")
            error = tuple(x - y for x, y in zip(output, truth))
            world = math.hypot(*error)
            ray = math.dist(point("ray"), truth)
            px = math.hypot(float(row["render_u"]) - float(row["u"]),
                            float(row["render_v"]) - float(row["v"]))
            depth, rendered = float(row["depth"]), float(row["render_depth"])
            relative = truth[2] - float(row["shoulder_z"])
            flip = abs(relative) > 140 and relative * (output[2] - float(row["render_shoulder_z"])) < 0
            # Step uses adjacent submissions. Velocity uses consecutive 30 Hz Mac ticks.
            step, velocity, still = math.nan, math.nan, False
            if key in previous:
                start, before, old = previous[key]
                if start >= t:
                    raise ValueError(f"Nonmonotonic exposure in {path}")
                step, still = math.dist(old, error), math.dist(before, truth) < 0.01
            previous[key] = t, truth, error
            direction, correct = "", False
            if event == 0:
                ticks[key] += 1
                if key in display:
                    velocity = 30 * math.dist(error, display[key])
                display[key] = error
                samples = history[key]
                if len(samples) == 6:
                    delta = depth - samples[0][0]
                    if abs(delta) > 50:
                        direction = "toward" if delta < 0 else "away"
                        correct = delta * (rendered - samples[0][1]) > 0
                samples.append((depth, rendered))
            values = world, ray, px, abs(rendered - depth), step, still, velocity, flip, bool(direction), correct
            def inside(prefix):
                return 0 <= float(row[prefix + "u"]) < 1280 and 0 <= float(row[prefix + "v"]) < 720
            values += (inside(""), inside("render_"), float(row["live"]) == 1, float(row["contact"]) == 1)
            trial.add(*values)
            segment, ms = int(float(row["segment"])), float(row["return_ms"])
            for group in groups(course, i, segment, ms, view, direction):
                totals[group].add(*values)
    if len(ticks) != 4 or set(ticks.values()) != {1116} or trial.n not in (6696, 8928):
        raise ValueError(f"Incomplete wrist trajectory in {path}")
    return trial


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("check", type=Path, help="compiled by scripts/test-render.sh")
    parser.add_argument("--verify", action="store_true", help="check the full course against recovery limits")
    parser.add_argument("--gap", action="store_true", help="test arm loss and return")
    parser.add_argument("--trial", type=int, choices=range(48), help="one trial index")
    parser.add_argument("--workers", type=int, default=2)
    args = parser.parse_args()
    course = "gap" if args.gap else "reach"
    cases = [i for i in range(48) if not args.gap or (i % 6 < 2 and i // 6 != 4)]
    if args.trial is not None:
        if args.verify:
            parser.error("--verify requires the full course")
        if args.trial not in cases:
            parser.error("trial is not part of this course")
        cases = [args.trial]
    totals = defaultdict(Score)
    writer = csv.DictWriter(sys.stdout, fieldnames=Score().row(course, "").keys(), lineterminator="\n")
    writer.writeheader()
    with tempfile.TemporaryDirectory() as folder, ThreadPoolExecutor(args.workers) as pool:
        def run(i):
            path = Path(folder) / f"{i}.csv"
            status = subprocess.check_output([args.check.resolve(), "--wrists", path, course, str(i)], text=True)
            if status.startswith("Rejected neutral scan"):
                print(status.strip(), file=sys.stderr)
                return i, None
            if not path.is_file():
                raise ValueError(f"Missing wrist trace for trial {i}")
            return i, path

        for i, path in pool.map(run, cases):
            result = score(path, course, i, totals)
            if path is not None:
                path.unlink()
            writer.writerow(result.row(course, i))
            if args.verify and i == 22 and not args.gap:
                # A swapped wrist followed by a missing elbow once produced
                # a 19 m/s jump when the arm became drawable again.
                if not result.n or result.peak > 12000:
                    raise ValueError("Swapped wrist recovery failed on trial 22")
    for name, total in totals.items():
        writer.writerow(total.row(course, name))
    if args.verify:
        total = totals["all"]
        expected = 107136 if args.gap else 321408
        if total.n < expected or total.jumps > (650 if args.gap else 3400):
            raise ValueError("Lost wrist coverage or excessive steps")
        if total.hits / total.n < (0.66 if args.gap else 0.68):
            raise ValueError("Wrist accuracy regression")
        if not total.in_frame or total.view_hits / total.in_frame < (0.66 if args.gap else 0.68):
            raise ValueError("In-frame wrist display regression")
        if total.n - len(total.world) > (3500 if args.gap else 1900):
            raise ValueError("Missing wrist positions")
        if args.gap:
            window = totals["first250ms"]
            if window.n < 11000 or window.jumps > 260:
                raise ValueError("Unstable return after tracking loss")


if __name__ == "__main__":
    main()
