import unittest

from audit_motion import traces
from audit_raises import compare
from test_motion import frame


def take(*changes):
    rows = frame() + frame(2)
    for tick, joint, key, value in changes:
        for r in rows:
            if r["joint"] == joint and r["frame"] == str(tick):
                r[key] = value
    return traces(rows)


class RaiseComparison(unittest.TestCase):
    arm = (2, "right_wrist", "truth_z", "250")

    def test_unmoved_targets(self):
        a = take()
        b = take(self.arm, (1, "left_wrist", "world_x", "600"),
                 (2, "left_wrist", "world_x", "202"))
        results = list(compare(a, b))
        self.assertEqual(len(results), 20)
        self.assertFalse(any(x["joint"] == "right_elbow" for x in results))
        for r in results:
            self.assertEqual(r["ticks"], 1)
            if r["joint"] == "left_wrist":
                self.assertEqual((r["peak_frame"], r["p95_mm"], r["over100"]), (2, 201, 1))

    def test_missing_is_unscored(self):
        b = take(self.arm, *((2, "right_hip", "world_"+k, "") for k in "xyz"))
        r = next(row for row in compare(take(), b) if row["joint"] == "right_hip")
        self.assertEqual((r["paired"], r["missing_one_lift"], r["peak_mm"]), (0, 1, None))

    def test_reject_mismatches(self):
        for changes in ((), (self.arm, (2, "right_hip", "truth_x", "1")),
                        (self.arm, (1, "left_wrist", "truth_x", "1"))):
            with self.assertRaises(ValueError):
                list(compare(take(), take(*changes)))
