"""How far the street data has to be moved to lie on the survey, place by place.

The street data was drawn over aerial pictures, and each district was drawn over its own. The
survey is the better measured of the two, so the street data is moved onto it: by a metre or
so, and not by the same metre everywhere. The move is measured a square of the map at a time
(lidar.alignment_shift: where the drawn buildings fit the survey's tall things best), the
squares that disagree with all their neighbours are put right, and between the middles of the
squares the move is blended, so nothing is torn along the edge of a square.
"""
from __future__ import annotations

import math

import numpy as np
from shapely.geometry import box
from shapely.strtree import STRtree

import lidar as lidar_mod

STEP = 1024.0          # metres: the size of a square
FEWEST = 80            # buildings in a square, below which it is not measured
LIMIT = 4.0            # metres: a measured move larger than this is not believed


class ShiftField:
    """dx, dn [row north, column east]: the move at the middle of each square. x0, n0: the
    south-west corner of the first square, in the plan frame."""

    def __init__(self, x0: float, n0: float, step: float, dx, dn):
        self.x0, self.n0, self.step = float(x0), float(n0), float(step)
        self.dx = np.asarray(dx, dtype=np.float64)
        self.dn = np.asarray(dn, dtype=np.float64)

    def __call__(self, x, n):
        x = np.asarray(x, dtype=np.float64)
        n = np.asarray(n, dtype=np.float64)
        rows, cols = self.dx.shape
        fx = np.clip((x - self.x0) / self.step - 0.5, 0.0, cols - 1.0)
        fn = np.clip((n - self.n0) / self.step - 0.5, 0.0, rows - 1.0)
        i = np.minimum(np.floor(fx).astype(int), max(cols - 2, 0))
        j = np.minimum(np.floor(fn).astype(int), max(rows - 2, 0))
        i1 = np.minimum(i + 1, cols - 1)
        j1 = np.minimum(j + 1, rows - 1)
        tx = fx - i
        tn = fn - j

        def blend(g):
            return (g[j, i] * (1 - tx) + g[j, i1] * tx) * (1 - tn) + (g[j1, i] * (1 - tx) + g[j1, i1] * tx) * tn

        return blend(self.dx), blend(self.dn)

    def at(self, x: float, n: float) -> tuple:
        dx, dn = self(np.array([x]), np.array([n]))
        return float(dx[0]), float(dn[0])

    def to_dict(self) -> dict:
        return {"x0": self.x0, "n0": self.n0, "step": self.step,
                "dx": [[round(float(v), 3) for v in row] for row in self.dx],
                "dn": [[round(float(v), 3) for v in row] for row in self.dn]}

    @staticmethod
    def from_dict(d: dict) -> "ShiftField":
        return ShiftField(d["x0"], d["n0"], d["step"], d["dx"], d["dn"])


_JOB = None


def _square(job):
    row, col, rect = job
    store, footprints, tree = _JOB
    polys = [footprints[int(k)] for k in tree.query(box(*rect))]
    if len(polys) < FEWEST:
        return row, col, None
    win = store.window(*rect)
    if win.coverage < 0.5:
        return row, col, None
    dx, dn, best, zero = lidar_mod.alignment_shift(win, polys)
    return row, col, (dx, dn, best, zero, len(polys))


def measure(store, footprints, rect, workers: int = 4, log=None):
    """The field for a rectangle (x0, n0, x1, n1) of the plan frame. Returns (ShiftField, report)."""
    global _JOB
    import multiprocessing

    x0, n0, x1, n1 = rect
    cols = max(1, int(math.ceil((x1 - x0) / STEP)))
    rows = max(1, int(math.ceil((n1 - n0) / STEP)))
    jobs = [(r, c, (x0 + c * STEP, n0 + r * STEP, min(x0 + (c + 1) * STEP, x1), min(n0 + (r + 1) * STEP, n1)))
            for r in range(rows) for c in range(cols)]
    dx = np.full((rows, cols), np.nan)
    dn = np.full((rows, cols), np.nan)
    match = np.full((rows, cols), np.nan)
    match_unmoved = np.full((rows, cols), np.nan)
    _JOB = (store, footprints, STRtree(footprints))
    try:
        if workers > 1 and len(jobs) > 1:
            with multiprocessing.get_context("fork").Pool(workers) as pool:
                results = list(pool.imap_unordered(_square, jobs))
        else:
            results = [_square(job) for job in jobs]
    finally:
        _JOB = None
    for r, c, found in results:
        if found is None:
            continue
        if abs(found[0]) > LIMIT or abs(found[1]) > LIMIT or found[2] < 0.2:
            continue
        dx[r, c], dn[r, c], match[r, c], match_unmoved[r, c] = found[:4]
    measured = int(np.isfinite(dx).sum())
    if measured == 0:
        zero = np.zeros((rows, cols))
        return ShiftField(x0, n0, STEP, zero, zero), {"squares": rows * cols, "measured": 0}

    def settle(g):
        """Each square takes the middle value of itself and its neighbours; a square that could
        not be measured takes that of whichever neighbours could."""
        out = g.copy()
        for _ in range(rows + cols):
            pad = np.pad(out, 1, constant_values=np.nan)
            stack = np.stack([pad[r:r + rows, c:c + cols] for r in range(3) for c in range(3)])
            import warnings
            with warnings.catch_warnings():
                warnings.simplefilter("ignore", RuntimeWarning)
                mid = np.nanmedian(stack, axis=0)
            gaps = np.isnan(out)
            if not gaps.any():
                return mid
            out[gaps] = mid[gaps]
        return np.where(np.isnan(out), np.nanmedian(g), out)

    field = ShiftField(x0, n0, STEP, settle(dx), settle(dn))
    report = {
        "squares": rows * cols, "measured": measured, "square_m": STEP,
        "east_m": {"least": round(float(field.dx.min()), 2), "most": round(float(field.dx.max()), 2),
                   "middle": round(float(np.median(field.dx)), 2)},
        "north_m": {"least": round(float(field.dn.min()), 2), "most": round(float(field.dn.max()), 2),
                    "middle": round(float(np.median(field.dn)), 2)},
        "match_as_drawn": round(float(np.nanmean(match_unmoved)), 3),
        "match_once_moved": round(float(np.nanmean(match)), 3),
    }
    if log:
        log("alignment: %d of %d squares measured, east %.2f..%.2f m, north %.2f..%.2f m" % (
            measured, rows * cols, field.dx.min(), field.dx.max(), field.dn.min(), field.dn.max()))
    return field, report
