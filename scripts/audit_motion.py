"""Audit Hatha display ticks from world and truth vectors, with no tracker code.

Default: joint accuracy, changes in residual velocity, excess 200 ms travel
and reappearance after missing reconstruction. --pairs: bilateral reversals.
--links: backward reach relative to the true shoulder or hip direction.
--match requires the same inputs in every trace. See docs/hatha.md for units.
"""
import argparse
import csv
import math
import sys
from collections import defaultdict
from itertools import groupby
from pathlib import Path
from typing import NamedTuple, Optional

PARTS = ("shoulder", "elbow", "wrist", "hip", "knee", "ankle")
PARENT = dict(elbow="shoulder", wrist="elbow", knee="hip", ankle="knee")
JOINTS = tuple(side + "_" + part for part in PARTS for side in ("left", "right"))
ENDS = {side+"_"+end: side+"_"+root for side in ("left","right")
        for end, root in (("wrist","shoulder"), ("ankle","hip"))}
LENSES = ("mac", "phone")
SUPPORT = {("local", "local"): "both", ("local", "partner"): "mac",
           ("partner", "local"): "phone", ("hidden", "hidden"): "hidden"}


class Point(NamedTuple):
    frame: int
    t: float
    dt: float
    truth: tuple
    world: Optional[tuple]
    anchor_only: bool
    support: str
    parent: str

    @property
    def error(self):
        return None if self.world is None else tuple(a-b for a, b in zip(self.world, self.truth))

    @property
    def source(self):
        return self.support + ("/" + self.parent if self.parent else "")


def vector(row, key):
    fields = [row[key + "_" + axis] for axis in "xyz"]
    if key == "world" and fields == [""] * 3:
        return None
    values = tuple(map(float, fields))
    if not all(map(math.isfinite, values)):
        raise ValueError("nonfinite coordinate")
    return values


def traces(rows):
    out, identity = defaultdict(list), []
    last = 0.
    for frame, batch in groupby(rows, lambda r: int(r["frame"])):
        if frame != len(identity) + 1:
            raise ValueError(f"missing frame before {frame}")
        rows_by_key = {}
        for r in batch:
            key = r["lens"], r["joint"]
            if None in r or None in r.values() or key in rows_by_key:
                raise ValueError(f"malformed or duplicate row at {frame}, {key}")
            rows_by_key[key] = r
        if set(rows_by_key) != {(lens, j) for lens in LENSES for j in JOINTS}:
            raise ValueError(f"incomplete frame {frame}")
        stamps = {(float(r["time_s"]), r["pose"]) for r in rows_by_key.values()}
        if len(stamps) != 1:
            raise ValueError(f"inconsistent timestamps or poses at {frame}")
        t, pose = stamps.pop()
        if not math.isfinite(t) or t <= last:
            raise ValueError(f"nonincreasing timestamp at {frame}")
        support = {j: SUPPORT[tuple(rows_by_key[l, j]["support"] for l in LENSES)] for j in JOINTS}
        truth = {j: vector(rows_by_key["mac", j], "truth") for j in JOINTS}
        optics = []
        for lens in LENSES:
            cameras = {(float(rows_by_key[lens, j]["range_mm"]), float(rows_by_key[lens, j]["focal_px"])) for j in JOINTS}
            if len(cameras) != 1 or not all(math.isfinite(x) and x > 0 for x in next(iter(cameras))):
                raise ValueError(f"invalid camera at {frame}")
            optics.append(cameras.pop())
            for j in JOINTS:
                r = rows_by_key[lens, j]
                if truth[j] != vector(r, "truth"):
                    raise ValueError(f"truth mismatch at {frame}, {j}")
                side, part = j.split("_")
                parent = support[side + "_" + PARENT[part]] if part in PARENT else ""
                world = vector(r, "world")
                only = world is None and bool(r["relative_mm"])
                out[lens, j].append(Point(frame, t, t-last, truth[j], world, only, support[j], parent))
        identity.append((t, pose, optics, truth, support))
        last = t
    if not identity:
        raise ValueError("empty trace")
    return out, identity


def velocity(a, b):
    return tuple((y-x) / (b.t-a.t) for x, y in zip(a.error, b.error))


def report(points, scope="all"):
    # An event belongs to its final tick. Retain context for the first tick
    # of renewed evidence, even if previous support was hidden.
    n = missing = anchor = triplets = turns = paths = complete = returns = 0
    total = credit = 0.
    peaks = {}
    last = resume = None
    start = 0

    def observe(metric, value, a, b, source):
        if metric not in peaks or value > peaks[metric][0]:
            peaks[metric] = value, a.frame, b.frame, source, b.t-a.t

    for i, p in enumerate(points):
        if i and points[i-1].support == "hidden" and p.support != "hidden":
            resume = p.t
        recovering = resume is not None and p.t - resume < .25 - 1e-5
        old = last
        if p.world is not None:
            last = p
        if scope not in ("all", p.support) and not (scope == "recovery" and recovering):
            continue
        n += 1
        total += p.dt
        if p.world is None:
            missing += 1
            anchor += p.anchor_only
        else:
            d = math.dist(p.world, p.truth)
            credit += p.dt / (1 + (d/100)**2)
            observe("error_mm", d, p, p, p.source)
            if old and old.frame + 1 < p.frame:
                returns += 1
                observe("return_delta_mm", math.dist(p.error, old.error), old, p, old.source + ">" + p.source)
        if i >= 2:
            triplets += 1
            a, b = points[i-2:i]
            if all(q.world is not None for q in (a, b, p)):
                turns += 1
                change = math.dist(velocity(a, b), velocity(b, p)) / 1000
                observe("dv_m_s", change, a, p, ">".join(q.source for q in (a, b, p)))
        # Every 20/30 Hz Hatha trace has exact 200 ms spans modulo Float rounding.
        while p.t - points[start].t > .20001:
            start += 1
        if p.t - points[start].t >= .19999:
            paths += 1
            window = points[start:i+1]
            if all(q.world is not None for q in window):
                complete += 1
                extra = sum(math.dist(a.world, b.world) - math.dist(a.truth, b.truth)
                            for a, b in zip(window, window[1:]))
                observe("extra_path_mm", max(0., extra), window[0], p, window[0].source + ">" + p.source)
    row = dict(ticks=n, unlocated=missing, anchor_only=anchor, score=credit/total if total else None,
               triples=triplets, triples_missing=triplets-turns, paths=paths,
               paths_missing=paths-complete, returns=returns)
    for m in ("error_mm", "dv_m_s", "extra_path_mm", "return_delta_mm"):
        value, a, b, source, dt = peaks.get(m, (None,) * 5)
        row.update({m: value, m+"_from": a, m+"_to": b, m+"_support": source})
        if m == "return_delta_mm":
            row["return_span_s"] = dt
    return row


def reversals(left, right, link=False):
    missing = count = 0
    seconds = longest = duration = area = 0.
    peak = None
    first = end = support = None
    for a, b in zip(left, right):
        span = math.dist(a.truth, b.truth)
        if a.world is None or b.world is None or span == 0:
            missing += 1
            duration = 0.
            continue
        if link:
            # Only the component of predicted reach pointing opposite to truth.
            margin = -sum((x-y)*(u-v) for x,y,u,v in zip(a.world,b.world,a.truth,b.truth))/span
        else:
            margin = min(math.dist(a.world, a.truth) - math.dist(a.world, b.truth),
                         math.dist(b.world, b.truth) - math.dist(b.world, a.truth))
        peak = max(peak or 0., margin)
        if margin <= 0:
            duration = 0.
            continue
        if not duration:
            start = a.frame
            sources = a.support + "/" + b.support
        count += 1
        seconds += a.dt
        duration += a.dt
        area += a.dt * margin
        if duration > longest:
            longest, first, end = duration, start, a.frame
            support = sources + ">" + a.support + "/" + b.support
    return dict(ticks=len(left), pair_missing=missing, reversed_ticks=count, reversed_s=seconds,
                peak_mm=peak, integral_mm_s=area, longest_s=longest, first=first, last=end, support=support)


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("trace", type=Path, nargs="+")
    ap.add_argument("--match", action="store_true", help="require identical scene, optics and support labels")
    ap.add_argument("--start", type=int, default=1)
    ap.add_argument("--end", type=int)
    ap.add_argument("--lens", choices=LENSES)
    mode = ap.add_mutually_exclusive_group()
    mode.add_argument("--scope", choices=["all", "recovery", *SUPPORT.values()])
    mode.add_argument("--pairs", action="store_true")
    mode.add_argument("--links", action="store_true")
    args = ap.parse_args()
    baseline = None
    results = []
    for path in args.trace:
        try:
            with path.open(newline="") as stream:
                data, identity = traces(csv.DictReader(stream))
            if args.match and baseline is not None and identity != baseline:
                raise ValueError("different scene, optics or support")
            if args.match:
                baseline = identity
            if not 1 <= args.start <= (args.end if args.end is not None else len(identity)) <= len(identity):
                raise ValueError("invalid window")
            window = slice(args.start-1, args.end)
            for lens in LENSES:
                if args.lens and lens != args.lens:
                    continue
                for name in PARTS if args.pairs else ENDS if args.links else JOINTS:
                    row = dict(trace=str(path), lens=lens, joint=name)
                    if args.pairs:
                        row.update(reversals(data[lens, "left_"+name][window], data[lens, "right_"+name][window]))
                    elif args.links:
                        row.update(reversals(data[lens, name][window], data[lens, ENDS[name]][window], True))
                    else:
                        row.update(scope=args.scope or "all", **report(data[lens, name][window], args.scope or "all"))
                    results.append(row)
        except (OSError, TypeError, ValueError, KeyError, csv.Error) as e:
            ap.error(f"{path}: {e}")
    writer = csv.DictWriter(sys.stdout, list(results[0]), lineterminator="\n")
    writer.writeheader()
    for row in results:
        writer.writerow({k: round(v, 7) if isinstance(v, float) else v for k, v in row.items()})


if __name__ == "__main__":
    main()
