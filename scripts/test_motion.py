import unittest
from audit_motion import Point, JOINTS, LENSES, traces, report, reversals


def sample(f, x, truth=0, support="both", anchor=False, parent="mac"):
    return Point(f, f/10, .1, (truth, 0, 0), (x, 0, 0) if x is not None else None, anchor, support, parent)


def frame(f=1):
    return [dict(frame=str(f), time_s=str(f/10), pose="hold", lens=l, joint=j, range_mm="2500",
                 focal_px="600", truth_x="0", truth_y="0", truth_z="0", world_x="1",
                 world_y="0", world_z="0", support="local", relative_mm="0")
            for l in LENSES for j in JOINTS]


class Motion(unittest.TestCase):
    def test_score(self):
        p = [sample(1, 0), sample(2, 100), sample(3, None), sample(4, None, anchor=True)]
        r = report(p)
        self.assertEqual((r["ticks"], r["unlocated"], r["anchor_only"]), (4, 2, 1))
        self.assertAlmostEqual(r["score"], 1.5/4)
        # Equal confidence stays close across the old threshold.
        self.assertLess(abs(report([sample(1,99)])["score"] - report([sample(1,101)])["score"]), .011)
        self.assertEqual(report([sample(1, None)])["score"], 0)
        self.assertIsNone(report(p, "hidden")["score"])

    def test_velocity(self):
        # Arbitrary actual motion cancels. A +200 mm spike riding on it
        # produces a 4 m/s reversal, with zero net end-to-end displacement.
        p = [sample(1,0), sample(2,280,80), sample(3,0)]
        r = report(p)
        self.assertAlmostEqual(r["dv_m_s"], 4)
        self.assertEqual(r["extra_path_mm"], 400)
        p[1] = sample(2,80,80)
        self.assertEqual(report(p)["dv_m_s"], 0)
        self.assertEqual(report(p)["extra_path_mm"], 0)
        # Nonuniform sampling with constant error velocity.
        p = [sample(1,0), sample(2,100), sample(3,300)._replace(t=.4, dt=.2)]
        self.assertAlmostEqual(report(p)["dv_m_s"], 0)

    def test_gap(self):
        p = [sample(1,30), sample(2,None), sample(3,350,50)]
        r = report(p)
        self.assertIsNone(r["dv_m_s"])
        self.assertIsNone(r["extra_path_mm"])
        self.assertEqual((r["triples_missing"], r["paths_missing"]), (1,1))
        self.assertEqual((r["returns"], r["return_delta_mm"]), (1,270))
        self.assertAlmostEqual(r["return_span_s"], .2)
        # No renewed input evidence after a mere reconstruction gap.
        self.assertEqual(report(p, "recovery")["ticks"], 0)

    def test_support(self):
        p = [sample(1,0,support="hidden"), sample(2,None,support="phone"),
             sample(3,0), sample(4,0,support="hidden"), sample(5,0,support="hidden")]
        r = report(p, "recovery")
        self.assertEqual((r["ticks"], r["unlocated"]), (3,1))
        self.assertAlmostEqual(r["score"], 2/3)
        self.assertEqual(report(p,"phone")["score"], 0)
        self.assertEqual(report(p,"both")["return_delta_mm_support"], "hidden/mac>both/mac")

    def test_reversals(self):
        a = [sample(i, -50,50) for i in range(1,6)]
        b = [sample(i, 50,-50) for i in range(1,6)]
        b[2] = sample(3,None,-50)
        b[4] = sample(5,-50,-50)
        r = reversals(a,b)
        self.assertEqual((r["pair_missing"],r["reversed_ticks"],r["first"],r["last"]), (1,3,1,2))
        self.assertAlmostEqual(r["integral_mm_s"], 30)
        self.assertEqual(reversals(a,a)["reversed_ticks"], 0)

    def test_backward_reach(self):
        # A common translation preserves extension. A sideways reach is
        # orthogonal to truth. Only the last 80 mm point backward.
        root = [sample(i, 200) for i in range(1,4)]
        tip = [sample(1,300,100), sample(2,200,100)._replace(world=(200,100,0)), sample(3,120,100)]
        r = reversals(tip,root,True)
        self.assertEqual((r["reversed_ticks"],r["peak_mm"],r["integral_mm_s"]), (1,80,8))

    def test_data_checks(self):
        rows = frame()
        rows[0]["support"] = "partner"
        data, identity = traces(rows)
        self.assertEqual(data["mac","left_shoulder"][0].support, "phone")
        self.assertEqual(data["mac","left_elbow"][0].parent, "phone")
        self.assertEqual(traces(rows[::-1])[1], identity)
        for invalid in ([], rows[:-1], rows + [rows[0]], rows + frame(3),
                        [dict(rows[0], world_x="nan")] + rows[1:],
                        [dict(rows[0], time_s="0")] + rows[1:],
                        [dict(rows[0], truth_x="2")] + rows[1:],
                        [dict(rows[0], world_x="")] + rows[1:]):
            with self.assertRaises(ValueError):
                traces(invalid)


if __name__ == "__main__":
    unittest.main()
