"""Audit Hatha world joints per pane, using only truth and rendered coordinates.

All distances are in mm. Signed Z errors are drawn minus truth, positive away
from the Mac. Peaks retain the sign of the largest magnitude. Velocity is the
change of position error over replay time, including platform motion in both
trajectories. Return velocities span the entire gap, separately from adjacent
display ticks. Planted excursion measures the displacement over each
stationary interval of up to 200 ms, counting incomplete intervals as
missing. World locations inherit the trace's paired chest anchor.
With both sides and both lenses, the paired torso step is the smallest
common displacement of all eight shoulder and hip errors along their mean
direction. The over_100mm mean is the fraction of complete steps over 100 mm.
With --build, compare rendered arm segments against the mannequin's torso
in world space, independently of the solver's fitted rib ellipsoid.
"""
import argparse
import csv
import math
import sys
from itertools import groupby
from pathlib import Path

LENSES = ("mac", "phone")
SIDES = ("right", "left")
JOINTS = {side + "_" + part for side in SIDES
          for part in ("hip", "knee", "ankle", "shoulder", "elbow", "wrist")}
# Shoulder span and girth from HathaChecks.Build. Check the requested
# build against every frame before using its occlusion volumes.
BUILDS = {"standard": (320, 1), "compact": (291.2, 0.96),
          "tall": (339.2, 0.99), "broad": (390.4, 1.22)}


def vector(row, prefix):
    fields = [row[prefix + "_" + a] for a in "xyz"]
    if prefix == "world" and fields == ["", "", ""]:
        return None
    point = tuple(map(float, fields))
    if not all(map(math.isfinite, point)):
        raise ValueError(f"invalid {prefix} at frame {row['frame']}")
    return point


def frames(rows):
    previous = 0
    for frame, batch in groupby(rows, lambda r: int(r["frame"])):
        if frame != previous + 1:
            raise ValueError(f"nonconsecutive frame {frame} after {previous}")
        previous = frame
        truth = {}
        panes = {lens: {} for lens in LENSES}
        time = None
        for row in batch:
            joint, lens = row["joint"], row["lens"]
            if joint not in JOINTS:
                continue
            if lens not in panes or joint in panes[lens]:
                raise ValueError(f"unexpected or duplicate {lens} {joint} at frame {frame}")
            point = vector(row, "truth")
            t = float(row["time_s"])
            if point != truth.setdefault(joint, point) or (time is not None and time != t):
                raise ValueError(f"inconsistent ground truth at frame {frame}")
            time = t
            panes[lens][joint] = vector(row, "world")
        if any(pane.keys() != JOINTS for pane in panes.values()):
            raise ValueError(f"incomplete trace at frame {frame}, use blank coordinates for a missing joint")
        yield frame, time, truth, panes


def delta(a, b):
    return tuple(x - y for x, y in zip(a, b))


def midpoint(body):
    a, b = body["right_hip"], body["left_hip"]
    if a and b:
        return tuple((x + y) / 2 for x, y in zip(a, b))


def angle(a, b):
    length = math.hypot(*a) * math.hypot(*b)
    if length:
        dot = sum(x * y for x, y in zip(a, b)) / length
        return math.degrees(math.acos(max(-1, min(1, dot))))


def along(a, direction, t):
    return tuple(x + u * t for x, u in zip(a, direction))


def segment_distance(a, b, c, d):
    """Minimum on two closed 3D segments, including parallel and point cases."""
    def dot(u, v):
        return sum(x * y for x, y in zip(u, v))

    def boundary(x, y, v, norm2):
        t = dot(delta(x, y), v) / norm2 if norm2 else 0
        return math.dist(x, along(y, v, min(1, max(0, t))))

    u, v, w = delta(b, a), delta(d, c), delta(a, c)
    uu, vv, uv = dot(u, u), dot(v, v), dot(u, v)
    det = uu * vv - uv * uv
    if det > 1e-12 * uu * vv:
        uw, vw = dot(u, w), dot(v, w)
        s, t = (uv * vw - vv * uw) / det, (uu * vw - uv * uw) / det
        if 0 <= s <= 1 and 0 <= t <= 1:
            return math.dist(along(a, u, s), along(c, v, t))
    return min(boundary(a, c, v, vv), boundary(b, c, v, vv),
               boundary(c, a, u, uu), boundary(d, a, u, uu))


def torso(truth, build):
    # Reconstruct the two torso capsules in HathaVisibility.hidden. Never
    # align either capsule to the rendered body before measuring intrusion.
    span, girth = BUILDS[build]
    right, left = (truth[s + "_shoulder"] for s in SIDES)
    if abs(math.dist(right, left) - span) > 0.1:
        raise ValueError("wrong build or inconsistent truth shoulder span")
    chest, hip = along(right, delta(left, right), 0.5), midpoint(truth)
    return [(along(chest, delta(truth[s + "_shoulder"], chest), 0.41),
             along(hip, delta(truth[s + "_hip"], hip), 0.66), 103 * girth) for s in SIDES]


def excess(a, b, truth, drawn, volumes):
    if drawn[a] is None or drawn[b] is None:
        return None

    def penetration(pose):
        return max(0, max(r - segment_distance(pose[a], pose[b], x, y) for x, y, r in volumes))

    # Some oracle arm segments already touch the occlusion volume.
    return max(0, penetration(drawn) - penetration(truth))


def shared_step(before, after):
    """Coherent movement of the reconstructed torso after removing true motion."""
    if before is None or after is None:
        return None
    shifts = [delta(b, a) for a, b in zip(before, after)]
    total = tuple(map(sum, zip(*shifts)))
    length = math.hypot(*total)
    if not length:
        return 0.0
    along_mean = (sum(x * y for x, y in zip(d, total)) / length for d in shifts)
    return max(0.0, min(along_mean))


def torso_errors(truth, panes):
    errors = []
    for lens in LENSES:
        for side in SIDES:
            for part in ("hip", "shoulder"):
                key = side + "_" + part
                actual = panes[lens][key]
                if actual is None:
                    return None
                errors.append(delta(actual, truth[key]))
    return errors


class Metric:
    def __init__(self):
        self.samples = self.missing = self.total = 0
        self.peak = self.start = self.end = self.seconds = None

    def add(self, value, frame, start=None, seconds=None):
        self.samples += 1
        if value is None:
            self.missing += 1
            return
        self.total += value
        if self.peak is None or abs(value) > abs(self.peak):
            self.peak, self.start, self.end, self.seconds = value, start, frame, seconds


def audit(stream, sides, lenses, start, end, build=None):
    results, last, stance = {}, {}, {}
    previous = None
    clock = -math.inf
    for frame, time, truth, panes in stream:
        if not math.isfinite(time) or time <= clock:
            raise ValueError(f"invalid time at frame {frame}")
        dt = time - clock
        clock = time
        if frame < start:
            continue
        if end and frame > end:
            break
        if len(lenses) == 2 and len(sides) == 2:
            current = torso_errors(truth, panes)
            if frame > start:
                step = shared_step(previous, current)
                for name, value in (("step_mm", step),
                                    ("step_mm_s", step / dt if step is not None else None),
                                    ("over_100mm", int(step > 100) if step is not None else None)):
                    key = "paired", "torso", name
                    if key not in results:
                        results[key] = Metric()
                    results[key].add(value, frame, frame - 1, dt)
            previous = current
        volumes = torso(truth, build) if build else None
        for lens in lenses:
            drawn = panes[lens]

            def report(part, name, value, prior=None, dt=None):
                key = lens, part, name
                if key not in results:
                    results[key] = Metric()
                results[key].add(value, frame, prior, dt)

            def position(part, target, actual):
                error = delta(actual, target) if actual else None
                report(part, "error_mm", math.hypot(*error) if error else None)
                report(part, "z_error_mm", error[2] if error else None)
                key = lens, part
                # Every adjacent tick counts even when a bone goes missing.
                # A return additionally has a separate last-seen interval.
                if error and key in last:
                    f, t, old = last[key]
                    kind = "step" if f + 1 == frame else "return"
                    report(part, kind + "_mm_s", math.dist(old, error) / (time - t), f, time - t)
                if frame > start and (not error or key not in last or last[key][0] != frame - 1):
                    report(part, "step_mm_s", None)
                if error:
                    last[key] = frame, time, error

            position("pelvis", midpoint(truth), midpoint(drawn))
            for side in sides:
                if volumes:
                    for a, b in (("shoulder", "elbow"), ("elbow", "wrist")):
                        start_key, end_key = side + "_" + a, side + "_" + b
                        report(start_key, "excess_torso_mm",
                               excess(start_key, end_key, truth, drawn, volumes))
                hip, knee, ankle = (side + "_" + part for part in ("hip", "knee", "ankle"))
                for joint in (hip, knee, ankle):
                    position(joint, truth[joint], drawn[joint])
                # A smoother can split a large step across several ticks.
                # Keep the longest suffix with every pair of true positions
                # stationary. Allow 5 microseconds for Float timestamps.
                history = stance.setdefault((lens, ankle), [])
                complete = drawn[ankle] is not None
                for i in reversed(range(len(history))):
                    f, t, point, prior = history[i]
                    if time - t > 0.200005 or math.dist(point, truth[ankle]) >= 0.01:
                        del history[:i + 1]
                        break
                    complete = complete and prior is not None
                    distance = math.dist(prior, drawn[ankle]) if complete else None
                    report(ankle, "planted_200ms_mm", distance, f, time - t)
                history.append((frame, time, truth[ankle], drawn[ankle]))
                expected = delta(truth[ankle], truth[hip])
                actual = delta(drawn[ankle], drawn[hip]) if drawn[ankle] and drawn[hip] else None
                report(side, "hip_ankle_deg", angle(expected, actual) if actual else None)
                report(side, "hip_ankle_z_error_mm", actual[2] - expected[2] if actual else None)
                # Only a Hatha ankle at the known contact height establishes
                # the y=0 floor. Use the true shank to account for body size.
                clearance = 65 * math.dist(truth[ankle], truth[knee]) / 377
                if abs(truth[ankle][1] + clearance) < 0.02:
                    report(ankle, "below_floor_mm", max(0, drawn[ankle][1]) if drawn[ankle] else None)
    if not results or (end and frame < end):
        raise ValueError("requested frame range unavailable")
    return results


def self_test():
    a, b = (-1, 0, 0), (1, 0, 0)
    assert segment_distance(a, b, (0, -3, 4), (0, 2, 4)) == 4
    assert segment_distance(a, b, (3, 0, 0), (5, 0, 0)) == 2
    assert segment_distance(a, a, b, b) == 2
    test = {"a": a, "b": b}
    volumes = [((0, -1, 0), (0, 1, 0), 3)]
    assert excess("a", "b", test, test, volumes) == 0
    assert excess("a", "b", {"a": (-1, 0, 2), "b": (1, 0, 2)}, test, volumes) == 2
    assert excess("a", "b", test, {"a": None, "b": b}, volumes) is None
    truth = {side + "_" + joint: (x, -65, z)
             for x, side in zip((-87, 87), SIDES)
             for joint, z in (("hip", 0), ("knee", 437), ("ankle", 814))}
    # A true translation, then a common 150 mm error, one missing
    # shoulder and a recovery. A unilateral jump must score zero.
    sequence = []
    for i in range(1, 7):
        target = {joint: (i * 180, 0, 0) for joint in JOINTS}
        draw = {joint: (i * 180, 0, 150 if i >= 3 else 0) for joint in JOINTS}
        mac = draw.copy()
        if i == 4:
            mac["right_shoulder"] = None
        if i == 6:
            mac["left_hip"] = (0, 0, 0)
        sequence.append((i, i * 0.1, target, {"mac": mac, "phone": draw}))
    paired = audit(sequence, SIDES, LENSES, 1, 6)
    spike = paired["paired", "torso", "step_mm"]
    assert (spike.samples, spike.missing, spike.peak, spike.total, spike.end) == (5, 2, 150, 150, 3)
    assert math.isclose(paired["paired", "torso", "step_mm_s"].peak, 1500)
    assert paired["paired", "torso", "over_100mm"].total == 1
    for side in SIDES:
        truth[side + "_shoulder"] = (0, -480, 0)
    sample = []
    for frame, time in enumerate((0.1, 0.2, 0.5, 0.6), 1):
        body = {key: (x, y, z + 200 * time) for key, (x, y, z) in truth.items()}
        mac = body.copy()
        if frame == 2:
            mac["right_ankle"] = None
        if frame >= 3:
            mac["right_ankle"] = (-87, 35, 200 * time)
            mac["left_hip"] = (87, -65, 200 * time - 60)
        sample.append((frame, time, body, {"mac": mac, "phone": body}))
    metrics = audit(sample, SIDES, LENSES, 1, 4)
    assert metrics["mac", "pelvis", "z_error_mm"].peak == -30
    direction = metrics["mac", "right", "hip_ankle_deg"]
    assert (direction.samples, direction.missing, direction.peak, direction.end) == (4, 1, 90, 3)
    assert metrics["mac", "right_ankle", "below_floor_mm"].peak == 35
    recovery = metrics["mac", "right_ankle", "return_mm_s"]
    assert (recovery.start, recovery.end) == (1, 3)
    assert math.isclose(recovery.peak, math.hypot(100, 814) / 0.4)
    step = metrics["mac", "right_ankle", "step_mm_s"]
    assert (step.samples, step.missing, step.peak) == (3, 2, 0)
    assert metrics["phone", "right_ankle", "error_mm"].peak == 0
    assert angle((0, 0, 1), (0, 0, -1)) == 180
    assert angle((0, 0, 1), (0, 0, 0)) is None
    raised = dict(truth, right_ankle=(-87, -240, 814))
    off_floor = audit([(1, 0.1, raised, {"mac": raised})], ["right"], ["mac"], 1, 1)
    assert ("mac", "right_ankle", "below_floor_mm") not in off_floor
    key = ("mac", "right_ankle", "planted_200ms_mm")
    assert key not in metrics  # moving platform
    sample = []
    for i, z in enumerate([0, 100, 200, 300, None, 900], 1):
        ankle = None if z is None else (-87, -65, z)
        sample.append((i, i * 0.1, truth, {"mac": dict(truth, right_ankle=ankle)}))
    drift = audit(sample, ["right"], ["mac"], 1, 6)[key]
    assert (drift.peak, drift.start, drift.end) == (200, 1, 3)
    # Two steps touch the gap. Both longer intervals including it are missing.
    assert (drift.samples, drift.missing) == (9, 4)
    sample[1] = (2, 0.2, raised, sample[1][3])
    assert key not in audit(sample, ["right"], ["mac"], 1, 3)
    print("PASS segment clearance, moving truth, shared torso step, planted excursion, signed depth, reversed leg, missing ankle and timed return")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("trace", type=Path, nargs="?")
    parser.add_argument("--start", type=int, default=1, help="first frame, inclusive")
    parser.add_argument("--end", type=int, help="last frame, inclusive")
    parser.add_argument("--side", choices=SIDES)
    parser.add_argument("--build", choices=BUILDS, help="also audit arm intrusion in the ground-truth torso")
    parser.add_argument("--lens", choices=LENSES)
    parser.add_argument("--self-test", action="store_true")
    args = parser.parse_args()
    if args.self_test:
        self_test()
        sys.exit()
    if not args.trace or args.start < 1 or (args.end is not None and args.end < args.start):
        parser.error("provide a trace and a valid frame range")
    try:
        with args.trace.open(newline="") as source:
            report = audit(frames(csv.DictReader(source)), [args.side] if args.side else SIDES,
                           [args.lens] if args.lens else LENSES, args.start, args.end, args.build)
    except (ValueError, TypeError, KeyError, OSError, csv.Error) as exc:
        parser.error(str(exc))
    writer = csv.writer(sys.stdout, lineterminator="\n")
    writer.writerow(("lens", "part", "metric", "samples", "missing", "peak", "from_frame", "frame", "dt_s", "mean"))
    for key, metric in sorted(report.items()):
        valid = metric.samples - metric.missing
        writer.writerow((*key, metric.samples, metric.missing,
                         round(metric.peak, 3) if metric.peak is not None else None,
                         metric.start, metric.end, round(metric.seconds, 6) if metric.seconds else None,
                         round(metric.total / valid, 3) if valid else None))
