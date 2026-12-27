"""Calder Warden: rebuilds the saloon model from an empty Blender scene.

The Warden is an invented car for this project: a big, slightly dated three-box
executive saloon sold off from a police fleet. Nothing here is traced, scanned
or copied from a real vehicle or from any game; every curve below is a number
chosen for this design.

Run it in Blender 5.x (it needs only bpy and the numpy Blender ships with):

    blender --background --python warden.py -- --glb warden.glb --blend warden.blend

or paste it into Blender's Python console / a hosted Blender runner and call
build_scene(). Everything above the "Blender side" marker is plain numpy and
can be imported without Blender for checks.

How the body is made: each solid (lower body, greenhouse) is an implicit
function F(x, y, z) <= 0 built from a few profile curves joined by rounded
intersections. Panels are meshed as projected patches (side, top, front, rear,
bottom): a constrained Delaunay triangulation in the patch's 2D view, lifted
on to F = 0 along the view axis, with normals taken from the gradient of F.
Lamps, glass, shut lines and so on are polygons in those 2D views, so they sit
flush in the surface. Patches share their seam vertices exactly.

Axes (Blender): nose +Y, up +Z, right-hand side of the car +X, so LEFT is -X.
Origin on the ground at the middle of the wheelbase. Metres.
"""

import math
import sys

import numpy as np

try:  # Blender is optional: the geometry core runs without it
    import bpy
    from mathutils import Vector
    from mathutils import geometry as mu_geometry
except ImportError:  # pragma: no cover
    bpy = None

# --------------------------------------------------------------------------
# Contract numbers (the physics uses these)
# --------------------------------------------------------------------------
WHEELBASE = 2.90
AXLE_F = WHEELBASE / 2.0          # +1.45
AXLE_R = -WHEELBASE / 2.0         # -1.45
TRACK = 1.58
TYRE_R = 0.34
TYRE_W = 0.245
NOSE_Y = 2.35                     # front overhang 0.90
TAIL_Y = -2.55                    # rear overhang 1.10
HALF_W = 0.93                     # body width 1.86
ROOF_Z = 1.46
ARCH_R = 0.445                    # clears the tyre at +0.09 m bump and 35 degrees of lock
GAP = 0.005                       # half the width of a shut line: wide enough not to break up on screen
WELL_IN_F = 0.44                  # inner wall of the front wheel housing (x)
WELL_IN_R = 0.56

MATERIALS = {
    # name: (base colour, metallic, roughness, alpha)
    'paint': ((0.58, 0.60, 0.62), 0.60, 0.32, 1.0),
    'paint_ghost': ((0.66, 0.68, 0.70), 0.60, 0.40, 1.0),
    'glass': ((0.04, 0.06, 0.07), 0.0, 0.06, 0.45),
    'trim_black': ((0.018, 0.018, 0.02), 0.0, 0.60, 1.0),
    'rim': ((0.03, 0.03, 0.034), 0.35, 0.45, 1.0),
    'tyre': ((0.014, 0.014, 0.014), 0.0, 0.90, 1.0),
    'headlight': ((0.88, 0.90, 0.92), 0.0, 0.12, 1.0),
    'taillight': ((0.20, 0.008, 0.012), 0.0, 0.22, 1.0),    # a deep red lens, so it shows when it lights
    'indicator_front': ((0.90, 0.46, 0.05), 0.0, 0.20, 1.0),
    'indicator_rear': ((0.85, 0.38, 0.04), 0.0, 0.22, 1.0),
    'reverse_light': ((0.86, 0.86, 0.84), 0.0, 0.20, 1.0),
    'plate_white': ((0.90, 0.90, 0.87), 0.0, 0.45, 1.0),
    'plate_yellow': ((0.93, 0.74, 0.05), 0.0, 0.45, 1.0),
    'interior': ((0.028, 0.028, 0.032), 0.0, 0.85, 1.0),
    'badge': ((0.80, 0.80, 0.82), 1.0, 0.16, 1.0),
}
MAT_ORDER = list(MATERIALS)

LOCAL = bpy is None               # no Blender: unconstrained Delaunay stand-in, denser constraints
MAXSEG = 0.016 if LOCAL else 0.07  # longest constraint segment in a patch (m)
DENS = 1.0                        # scales every patch's grid spacing


# --------------------------------------------------------------------------
# Small numeric tools
# --------------------------------------------------------------------------
def smoothstep(e0, e1, x):
    t = np.clip((x - e0) / (e1 - e0), 0.0, 1.0)
    return t * t * (3.0 - 2.0 * t)


class Curve:
    """Monotone cubic (PCHIP) through knots, straight beyond the ends."""

    def __init__(self, *pts):
        p = np.array(sorted(pts), float)
        self.x, self.y = p[:, 0], p[:, 1]
        h = np.diff(self.x)
        d = np.diff(self.y) / h
        m = np.zeros(len(p))
        for i in range(1, len(p) - 1):
            if d[i - 1] * d[i] > 0.0:
                w1 = 2.0 * h[i] + h[i - 1]
                w2 = h[i] + 2.0 * h[i - 1]
                m[i] = (w1 + w2) / (w1 / d[i - 1] + w2 / d[i])
        m[0], m[-1] = d[0], d[-1]
        self.m, self.h = m, h

    def __call__(self, t):
        t = np.asarray(t, float)
        tc = np.clip(t, self.x[0], self.x[-1])
        i = np.clip(np.searchsorted(self.x, tc, side='right') - 1, 0, len(self.x) - 2)
        h = self.h[i]
        s = (tc - self.x[i]) / h
        v = (self.y[i] * (1 + 2 * s) * (1 - s) ** 2 + h * self.m[i] * s * (1 - s) ** 2
             + self.y[i + 1] * s * s * (3 - 2 * s) + h * self.m[i + 1] * s * s * (s - 1))
        return v + np.where(t < self.x[0], self.m[0], self.m[-1]) * (t - tc)


def fil(a, b, r):
    """Intersection of a <= 0 and b <= 0 with a rounded edge of radius r."""
    return np.minimum(-r, np.maximum(a, b)) + np.hypot(np.maximum(a + r, 0.0), np.maximum(b + r, 0.0))


def filn(parts, r):
    m = parts[0]
    s = np.maximum(parts[0] + r, 0.0) ** 2
    for a in parts[1:]:
        m = np.maximum(m, a)
        s = s + np.maximum(a + r, 0.0) ** 2
    return np.minimum(-r, m) + np.sqrt(s)


def bisect(fun, lo, hi, n=40):
    """Root of fun between lo (fun > 0) and hi (fun <= 0), elementwise."""
    lo = np.array(lo, float)
    hi = np.array(hi, float)
    for _ in range(n):
        mid = 0.5 * (lo + hi)
        pos = fun(mid) > 0.0
        lo = np.where(pos, mid, lo)
        hi = np.where(pos, hi, mid)
    return 0.5 * (lo + hi)


def pip(pts, poly):
    """Even-odd point-in-polygon for an (N, 2) array."""
    x, y = pts[:, 0], pts[:, 1]
    inside = np.zeros(len(pts), bool)
    px, py = poly[:, 0], poly[:, 1]
    j = len(poly) - 1
    with np.errstate(divide='ignore', invalid='ignore'):
        for i in range(len(poly)):
            if py[i] != py[j]:
                c = ((py[i] > y) != (py[j] > y)) & (x < (px[j] - px[i]) * (y - py[i]) / (py[j] - py[i]) + px[i])
                inside ^= c
            j = i
    return inside


def densify(poly, maxlen, closed):
    poly = np.asarray(poly, float)
    out = []
    n = len(poly)
    for i in range(n if closed else n - 1):
        a, b = poly[i], poly[(i + 1) % n]
        k = max(1, int(math.ceil(np.linalg.norm(b - a) / maxlen)))
        for s in range(k):
            out.append(a + (b - a) * (s / k))
    if not closed:
        out.append(poly[-1])
    return np.array(out)


def rect(u0, u1, v0, v1):
    return np.array([[u0, v0], [u1, v0], [u1, v1], [u0, v1]], float)


def circle(cu, cv, r, n, a0=0.0):
    a = a0 + np.arange(n) * (2.0 * math.pi / n)
    return np.stack([cu + r * np.cos(a), cv + r * np.sin(a)], 1)


def strip(line, w):
    """Thin polygon of width w around an open polyline."""
    line = np.asarray(line, float)
    d = np.diff(line, axis=0)
    d /= np.linalg.norm(d, axis=1, keepdims=True)
    t = np.vstack([d[:1], 0.5 * (d[1:] + d[:-1]), d[-1:]])
    t /= np.linalg.norm(t, axis=1, keepdims=True)
    nrm = np.stack([-t[:, 1], t[:, 0]], 1) * (0.5 * w)
    return np.vstack([line + nrm, (line - nrm)[::-1]])


def seg_dist(pts, a, b):
    """Distance from each point to its nearest segment a[i]-b[i]."""
    best = np.full(len(pts), 1e9)
    ab = b - a
    l2 = np.maximum((ab ** 2).sum(1), 1e-18)
    for s in range(0, len(pts), 2000):
        p = pts[s:s + 2000]
        ap = p[:, None, :] - a[None, :, :]
        t = np.clip((ap * ab[None]).sum(2) / l2[None], 0.0, 1.0)
        d = np.linalg.norm(ap - t[:, :, None] * ab[None], axis=2)
        best[s:s + 2000] = d.min(1)
    return best


def alongside(line, a, b, tol):
    """True for the points of a polyline that run within tol of, and roughly along, a segment a[i]-b[i]."""
    tan = np.gradient(line, axis=0)
    tan /= np.maximum(np.linalg.norm(tan, axis=1, keepdims=True), 1e-12)
    ab = b - a
    l = np.maximum(np.linalg.norm(ab, axis=1), 1e-12)
    out = np.zeros(len(line), bool)
    for s in range(0, len(line), 500):
        ap = line[s:s + 500, None, :] - a[None]
        t = np.clip((ap * ab[None]).sum(2) / (l * l)[None], 0.0, 1.0)
        d = np.linalg.norm(ap - t[:, :, None] * ab[None], axis=2)
        out[s:s + 500] = ((d < tol) & (np.abs(tan[s:s + 500] @ (ab / l[:, None]).T) > 0.7)).any(1)
    return out


def simplify_loop(p, tol):
    """Douglas-Peucker on a closed loop."""
    p = np.asarray(p, float)
    if len(p) < 8:
        return p
    k = int(np.argmax(((p - p[0]) ** 2).sum(1)))

    def dp(q):
        if len(q) < 3:
            return q
        a, b = q[0], q[-1]
        ab = b - a
        l = max(np.linalg.norm(ab), 1e-12)
        d = np.abs(ab[0] * (q[:, 1] - a[1]) - ab[1] * (q[:, 0] - a[0])) / l
        i = int(np.argmax(d))
        if d[i] <= tol:
            return np.array([a, b])
        return np.vstack([dp(q[:i + 1])[:-1], dp(q[i:])])

    return np.vstack([dp(p[:k + 1])[:-1], dp(np.vstack([p[k:], p[:1]]))[:-1]])


def contour_loops(g, us, vs):
    """Closed zero-level loops of a grid g[v, u]; the region is g < 0."""
    ins = g < 0.0
    c = (ins[:-1, :-1].astype(int) | (ins[:-1, 1:].astype(int) << 1)
         | (ins[1:, 1:].astype(int) << 2) | (ins[1:, :-1].astype(int) << 3))
    link = {}

    def join(a, b):
        link.setdefault(a, []).append(b)
        link.setdefault(b, []).append(a)

    for i, j in zip(*np.nonzero((c != 0) & (c != 15))):
        i, j, k = int(i), int(j), int(c[i, j])
        b, r, t, l = ('h', i, j), ('v', i, j + 1), ('h', i + 1, j), ('v', i, j)
        if k in (1, 14):
            join(l, b)
        elif k in (2, 13):
            join(b, r)
        elif k in (3, 12):
            join(l, r)
        elif k in (4, 11):
            join(r, t)
        elif k in (6, 9):
            join(b, t)
        elif k in (7, 8):
            join(l, t)
        else:  # saddle: split by the cell's mean
            mid = 0.25 * (g[i, j] + g[i, j + 1] + g[i + 1, j + 1] + g[i + 1, j]) < 0.0
            if (k == 5) == mid:
                join(l, t)
                join(b, r)
            else:
                join(l, b)
                join(r, t)

    def point(key):
        kind, i, j = key
        if kind == 'h':
            s = g[i, j] / (g[i, j] - g[i, j + 1])
            return (us[j] + s * (us[j + 1] - us[j]), vs[i])
        s = g[i, j] / (g[i, j] - g[i + 1, j])
        return (us[j], vs[i] + s * (vs[i + 1] - vs[i]))

    loops, seen = [], set()
    for start in link:
        if start in seen or len(link[start]) != 2:
            continue
        loop, prev, cur = [start], None, start
        while True:
            seen.add(cur)
            nxt = [k for k in link[cur] if k != prev]
            if not nxt:
                break
            prev, cur = cur, nxt[0]
            if cur == start or len(link.get(cur, ())) != 2:
                break
            loop.append(cur)
        if cur == start and len(loop) >= 8:
            loops.append(np.array([point(k) for k in loop]))
    return loops


def triangulate(pts, edges):
    """Constrained Delaunay. Returns (verts2d, triangles, input index -> output index)."""
    if not LOCAL:
        vc, _ed, fc, ov, _oe, _of = mu_geometry.delaunay_2d_cdt([Vector(p) for p in pts.tolist()],
                                                               [tuple(e) for e in edges.tolist()], [], 0, 1e-8)
        vmap = np.full(len(pts), -1, int)
        for o, src in enumerate(ov):
            for i in src:
                vmap[i] = o
        return np.array([tuple(v) for v in vc], float), np.array([tuple(f) for f in fc], int), vmap
    from scipy.spatial import Delaunay  # stand-in outside Blender (constraints are only approximated)
    key = np.round(pts / 1e-7).astype(np.int64)
    _u, first, inv = np.unique(key, axis=0, return_index=True, return_inverse=True)
    v = pts[first]
    return v, Delaunay(v).simplices.astype(int), inv.reshape(-1)


# --------------------------------------------------------------------------
# Implicit solids
# --------------------------------------------------------------------------
class Solid:
    """A body described as F(P) <= 0, symmetric in x, made of a waisted wall
    ('band': side, front and rear with rounded plan corners) closed by a top
    cap and, for the lower body, a bottom cap."""

    CORNER_T = 0.45

    def grad(self, f, P, h=2e-4):
        g = np.empty(P.shape)
        for k in range(3):
            d = np.zeros(3)
            d[k] = h
            g[:, k] = (f(P + d) - f(P - d)) / (2.0 * h)
        return g

    def normal(self, P):
        g = self.grad(self.F, P)
        return g / np.maximum(np.linalg.norm(g, axis=1, keepdims=True), 1e-12)

    def root(self, f, O, D, tmax, n=40):
        D = np.broadcast_to(np.asarray(D, float), O.shape)
        t = bisect(lambda t: f(O + t[:, None] * D), np.zeros(len(O)), np.full(len(O), float(tmax)), n)
        return O + t[:, None] * D

    def newton2(self, fa, fb, P, i, j, n=18, h=1e-6):
        P = P.copy()
        ei = np.zeros(3)
        ei[i] = h
        ej = np.zeros(3)
        ej[j] = h
        for _ in range(n):
            A, B = fa(P), fb(P)
            Ai, Aj = (fa(P + ei) - A) / h, (fa(P + ej) - A) / h
            Bi, Bj = (fb(P + ei) - B) / h, (fb(P + ej) - B) / h
            det = Ai * Bj - Aj * Bi
            det = np.where(np.abs(det) < 1e-9, 1e-9, det)
            P[:, i] += np.clip((-A * Bj + B * Aj) / det, -0.05, 0.05)
            P[:, j] += np.clip((-Ai * B + Bi * A) / det, -0.05, 0.05)
        return P

    def band(self, P):
        return self.band_of(self.parts(P))

    def cap(self, P, which):
        return self.parts(P)[which]

    def top_end(self, P):
        """Positive inside the rounded edge between the walls and the top; zero where it ends on a wall."""
        return self.cap(P, 't') + self.rtop(P)

    def crease_z(self, end, zt):
        """Height on a plan corner's seam at which the rounded top edge begins."""
        return float(bisect(lambda z: self.top_end(self.corner_mid(z, end)), [zt], [zt - 0.2])[0])

    def corner_mid(self, z, end):
        """Middle of the rounded plan corner at heights z (on band = 0)."""
        E = self.sharp(np.atleast_1d(np.asarray(z, float)), end)
        g = self.grad(lambda P: self.parts(P)['s'], E) + self.grad(lambda P: self.parts(P)[end], E)
        g[:, 2] = 0.0
        return self.root(self.band, E, -g / np.linalg.norm(g, axis=1, keepdims=True), self.CORNER_T)

    def settle(self, M, which, fix=None):
        """Slide points of band = 0 along the band/cap bisector on to F = 0 (one coordinate may be held)."""
        out = M.copy()
        act = self.F(M) > 1e-10
        if act.any():
            Q = M[act]
            g = self.grad(self.band, Q) + self.grad(lambda P: self.cap(P, which), Q)
            g[np.abs(Q[:, 0]) < 1e-12, 0] = 0.0
            if fix is not None:
                g[:, fix] = 0.0
            out[act] = self.root(self.F, Q, -g / np.linalg.norm(g, axis=1, keepdims=True), 0.25)
        return out

    def triple_z(self, end, which, zlo, zhi):
        s = -1.0 if which == 't' else 1.0
        return float(bisect(lambda z: s * self.cap(self.corner_mid(z, end), which), [zlo], [zhi])[0])

    def edge_y(self, which, ys):
        """Seam along the rounded wall/cap edge: one point for each y."""
        ys = np.atleast_1d(np.asarray(ys, float))
        k = np.ones(len(ys))
        z = self.zcap(which, 0.9 * k, ys)
        for _ in range(2):
            P = self.root(self.band, np.stack([1.3 * k, ys, z], 1), (-1.0, 0.0, 0.0), 1.3)
            z = self.zcap(which, P[:, 0], ys)
        P[:, 2] = z
        return self.settle(self.newton2(self.band, lambda Q: self.cap(Q, which), P, 0, 2), which, fix=1)

    def edge_x(self, which, xs, end, z0):
        """Seam along the rounded nose (end 'f') or tail ('r') cap edge: one point for each x."""
        xs = np.atleast_1d(np.asarray(xs, float))
        k = np.ones(len(xs))
        y0, d = (3.0, -1.0) if end == 'f' else (-3.2, 1.0)
        z = z0 * k
        for _ in range(3):
            P = self.root(self.band, np.stack([xs, y0 * k, z], 1), (0.0, d, 0.0), 1.4)
            z = self.zcap(which, xs, P[:, 1])
        P[:, 2] = z
        return self.settle(self.newton2(self.band, lambda Q: self.cap(Q, which), P, 1, 2), which, fix=0)


class Body(Solid):
    """Lower body: sills to shoulder, nose to tail."""

    ZIN, ZIN_B, YIN_F, YIN_R = 0.55, 0.50, 1.80, -1.90
    RF, RR = 0.28, 0.22          # plan corner radii, front and rear
    BF, BR = 0.10, 0.07          # plan bow of nose and tail
    RBOT = 0.04
    # nose and tail profiles on the centreline: y of the skin at height z
    # (the nose stops 6 mm short of NOSE_Y: the front number plate is the foremost point of the car)
    Y1 = Curve(*[(z, y - 0.006) for z, y in (
        (0.10, 2.20), (0.17, 2.275), (0.22, 2.305), (0.28, 2.330), (0.36, 2.345), (0.46, NOSE_Y),
        (0.545, NOSE_Y), (0.575, 2.336), (0.65, 2.318), (0.72, 2.298), (0.78, 2.275), (0.90, 2.22),
        (1.20, 2.10))])
    Y0 = Curve((0.20, -2.38), (0.27, -2.455), (0.33, -2.505), (0.42, -2.542), (0.50, TAIL_Y), (0.60, TAIL_Y),
               (0.635, -2.548), (0.665, -2.522), (0.72, -2.512), (0.85, -2.497), (0.98, -2.478),
               (1.04, -2.468), (1.10, -2.455), (1.30, -2.40))
    # top of the lower body on the centreline (bonnet, hidden cowl-to-shelf run, boot deck) and its crown
    T = Curve((-2.70, 1.035), (-2.46, 1.056), (-2.20, 1.064), (-1.95, 1.068), (-1.00, 1.035), (0.00, 1.000),
              (1.00, 0.982), (1.20, 0.966), (1.60, 0.925), (2.00, 0.858), (2.20, 0.808), (2.30, 0.775),
              (2.40, 0.730))
    CR = Curve((-2.60, 0.035), (-1.90, 0.040), (0.00, 0.045), (1.00, 0.045), (1.60, 0.050), (2.30, 0.040))
    ZB = Curve((-2.60, 0.300), (-2.45, 0.265), (-2.20, 0.205), (-1.95, 0.158), (-1.80, 0.150), (1.90, 0.150),
               (2.10, 0.158), (2.30, 0.185), (2.40, 0.200))
    RSH = Curve((-2.70, 0.018), (-2.45, 0.020), (-2.20, 0.030), (-1.80, 0.035), (0.50, 0.035), (1.20, 0.045),
                (2.00, 0.055), (2.40, 0.060))

    def W(self, z):
        return HALF_W - 0.030 * ((z - 0.58) / 0.40) ** 2 - 0.005 * smoothstep(0.805, 0.835, z)

    def ztop(self, x, y):
        return self.T(y) - self.CR(y) * (x / HALF_W) ** 2

    def zcap(self, which, x, y):
        return self.ztop(x, y) if which == 't' else self.ZB(y) + 0.0 * x

    def parts(self, P):
        x, y, z = np.abs(P[:, 0]), P[:, 1], P[:, 2]
        q = (x / HALF_W) ** 2
        return {'s': x - self.W(z), 'f': y - (self.Y1(z) - self.BF * q), 'r': (self.Y0(z) + self.BR * q) - y,
                't': z - (self.T(y) - self.CR(y) * q), 'b': self.ZB(y) - z}

    def band_of(self, p):
        return fil(fil(p['s'], p['f'], self.RF), p['r'], self.RR)

    def rtop(self, P):
        return self.RSH(P[:, 1])

    def F(self, P):
        p = self.parts(P)
        return fil(fil(self.band_of(p), p['t'], self.rtop(P)), p['b'], self.RBOT)

    def sharp(self, z, end):
        w = self.W(z)
        q = (w / HALF_W) ** 2
        y = self.Y1(z) - self.BF * q if end == 'f' else self.Y0(z) + self.BR * q
        return np.stack([w, y, z], 1)


class Greenhouse(Solid):
    """Cabin: side glass with tumblehome, raked screens, crowned roof. It is cut off at ZLOW,
    inside the lower body, so the two solids simply pass through each other at the belt line."""

    CORNER_T = 0.25
    ZIN = ZLOW = 0.90
    KS, KW, KQ = 0.93, 0.5095, 0.419    # turn the wall functions into true distances
    RA, RC = 0.05, 0.085               # A and C pillar edge radii
    BWF, BWR = 0.11, 0.09              # plan bow of the screens
    WG = Curve((0.85, 0.892), (0.93, 0.872), (1.00, 0.853), (1.10, 0.823), (1.20, 0.787), (1.30, 0.745),
               (1.40, 0.695), (1.50, 0.640))
    ROOF = Curve((1.30, 1.260), (0.90, 1.335), (0.60, 1.385), (0.26, 1.420), (0.00, 1.444), (-0.35, ROOF_Z),
                 (-0.80, 1.452), (-1.20, 1.420), (-1.60, 1.360), (-2.30, 1.220))

    def yw(self, z):
        return 1.02 - 1.689 * (z - 0.97)

    def yq(self, z):
        return -1.98 + 2.167 * (z - 1.05)

    def zcap(self, which, x, y):
        return self.ROOF(y) - 0.03 * (x / 0.70) ** 2

    def parts(self, P):
        x, y, z = np.abs(P[:, 0]), P[:, 1], P[:, 2]
        q = (x / 0.85) ** 2
        return {'s': (x - self.WG(z)) * self.KS, 'f': (y - (self.yw(z) - self.BWF * q)) * self.KW,
                'r': ((self.yq(z) + self.BWR * q) - y) * self.KQ,
                't': z - (self.ROOF(y) - 0.03 * (x / 0.70) ** 2)}

    def band_of(self, p):
        return fil(fil(p['s'], p['f'], self.RA), p['r'], self.RC)

    def rtop(self, P, p=None):
        p = p or self.parts(P)
        return 0.06 - 0.03 * np.maximum(smoothstep(-0.12, -0.02, p['f']), smoothstep(-0.12, -0.02, p['r']))

    def F(self, P):
        p = self.parts(P)
        return fil(self.band_of(p), p['t'], self.rtop(P, p))

    def sharp(self, z, end):
        w = self.WG(z)
        q = (w / 0.85) ** 2
        y = self.yw(z) - self.BWF * q if end == 'f' else self.yq(z) + self.BWR * q
        return np.stack([w, y, z], 1)


# --------------------------------------------------------------------------
# Patches
# --------------------------------------------------------------------------
def proj(kind, P):
    return P[:, [1, 2]] if kind == 'X' else (P[:, [0, 1]] if kind in 'TB' else P[:, [0, 2]])


def lift(S, kind, uv):
    """Drop 2D patch points on to the solid along the patch's view axis."""
    u, v = uv[:, 0], uv[:, 1]
    k = np.ones(len(uv))
    if kind == 'X':
        return S.root(S.F, np.stack([1.5 * k, u, v], 1), (-1.0, 0.0, 0.0), 1.5)
    if kind == 'T':
        return S.root(S.F, np.stack([u, v, 2.0 * k], 1), (0.0, 0.0, -1.0), 2.0 - S.ZIN)
    if kind == 'B':
        return S.root(S.F, np.stack([u, v, -0.4 * k], 1), (0.0, 0.0, 1.0), 0.4 + S.ZIN_B)
    if kind == 'F':
        return S.root(S.F, np.stack([u, 3.0 * k, v], 1), (0.0, -1.0, 0.0), 3.0 - S.YIN_F)
    return S.root(S.F, np.stack([u, -3.2 * k, v], 1), (0.0, 1.0, 0.0), 3.2 + S.YIN_R)


def implicit_loops(S, kind, fn, box, cell=0.01):
    """Outline(s) of the surface region fn(P) < 0 inside box = (u0, u1, v0, v1)."""
    us = np.arange(box[0], box[1] + cell, cell)
    vs = np.arange(box[2], box[3] + cell, cell)
    uu, vv = np.meshgrid(us, vs)
    P = lift(S, kind, np.stack([uu.ravel(), vv.ravel()], 1))
    g = np.where(np.abs(S.F(P)) < 1e-6, fn(P), 1.0).reshape(uu.shape)
    g[0, :] = g[-1, :] = g[:, 0] = g[:, -1] = 1.0
    return [simplify_loop(l, 0.0004) for l in contour_loops(g, us, vs)]


def loop_area(p):
    return 0.5 * abs(np.sum(p[:, 0] * np.roll(p[:, 1], -1) - np.roll(p[:, 0], -1) * p[:, 1]))


def half_loop(loop):
    """The x >= 0 part of a closed loop that straddles the centreline: an open line between its two
    points on x = 0."""
    loop = np.stack([np.where(np.abs(loop[:, 0]) < 1e-9, 0.0, loop[:, 0]), loop[:, 1]], 1)
    out = []
    for a, b in zip(loop, np.roll(loop, -1, axis=0)):
        if a[0] >= 0.0:
            out.append(a)
        if a[0] * b[0] < 0.0:
            out.append(np.array([0.0, a[1] + a[0] / (a[0] - b[0]) * (b[1] - a[1])]))
    out = np.array(out)
    i = np.nonzero(out[:, 0] == 0.0)[0]
    return out if (i[0] == 0 and i[-1] == len(out) - 1) else np.roll(out, -i[-1], axis=0)


def crease(S, kind, seam, d, fn, smax=0.2):
    """Slide each seam vertex along d, in the patch's view, to where fn (positive at the seam) reaches
    zero. This marks where a rounded edge ends, so that the rounding is meshed as one even strip."""
    uv, d = proj(kind, np.asarray(seam, float)), np.asarray(d, float)
    s = bisect(lambda s: fn(lift(S, kind, uv + s[:, None] * d)), np.zeros(len(uv)), np.full(len(uv), smax))
    return uv + s[:, None] * d


def top_crease(S, box):
    """Where the rounded edge round the top face ends, on that face: x >= 0 half, centreline to centreline."""
    return half_loop(max(implicit_loops(S, 'T', lambda P: S.band(P) + S.rtop(P), box), key=loop_area))


def lattice(u0, u1, v0, v1, h):
    rows = []
    for k, v in enumerate(np.arange(v0 + 0.5 * h, v1, h * 0.866)):
        u = np.arange(u0 + (0.25 + 0.5 * (k % 2)) * h, u1, h)
        rows.append(np.stack([u, np.full(len(u), v)], 1))
    return np.vstack(rows) if rows else np.zeros((0, 2))


def build_patch(S, kind, loop3, regions=(), creases=(), h=0.06, fine=(), default='paint'):
    """Mesh one projected patch.

    loop3: closed boundary on the surface (3D, shared with the neighbouring patches).
    regions: dicts with 'mat' (None cuts a hole) and either 'polys' (2D loops) or 'fn' + 'box'.
    Later regions win. Returns positions, normals, triangles, material names."""
    h = h * DENS
    loop3 = np.asarray(loop3, float)
    loop2 = proj(kind, loop3)
    polys = []
    for r in regions:
        loops = r['polys'] if 'polys' in r else implicit_loops(S, kind, r['fn'], r['box'], r.get('cell', 0.01))
        polys.append((r['mat'], [np.asarray(p, float) for p in loops]))
    pts, edges, n = [loop2], [np.stack([np.arange(len(loop2)), np.roll(np.arange(len(loop2)), -1)], 1)], len(loop2)
    for _mat, loops in polys:
        for p in loops:
            p = densify(p, MAXSEG, True)
            i = np.arange(len(p)) + n
            pts.append(p)
            edges.append(np.stack([i, np.roll(i, -1)], 1))
            n += len(p)
    outl = (np.vstack(pts[1:]), np.vstack(edges[1:]) - len(loop2)) if len(pts) > 1 else None
    for c in creases:                                 # a crease gives way where a region's outline runs alongside
        c = densify(c, MAXSEG, False)
        keep = np.ones(len(c), bool)
        if outl is not None:
            keep = ~alongside(c, outl[0][outl[1][:, 0]], outl[0][outl[1][:, 1]], 0.012)
        for run in np.split(np.arange(len(c)), np.nonzero(~keep)[0]):
            run = run[keep[run]]
            if len(run) > 1:
                i = np.arange(len(run)) + n
                pts.append(c[run])
                edges.append(np.stack([i[:-1], i[1:]], 1))
                n += len(run)
    cpts, cedges = np.vstack(pts), np.vstack(edges)
    u0, v0 = loop2.min(0)
    u1, v1 = loop2.max(0)
    grid = lattice(u0, u1, v0, v1, h)
    for (a0, a1, b0, b1, h2) in fine:
        inz = (grid[:, 0] > a0) & (grid[:, 0] < a1) & (grid[:, 1] > b0) & (grid[:, 1] < b1)
        grid = np.vstack([grid[~inz], lattice(max(a0, u0), min(a1, u1), max(b0, v0), min(b1, v1), h2 * DENS)])
    ok = pip(grid, loop2)
    for mat, loops in polys:
        if mat is None:
            for p in loops:
                ok &= ~pip(grid, p)
    grid = grid[ok]
    grid = grid[seg_dist(grid, cpts[cedges[:, 0]], cpts[cedges[:, 1]]) > (0.25 if LOCAL else 0.42) * h]
    V, tri, vmap = triangulate(np.vstack([cpts, grid]), cedges)
    cen = V[tri].mean(1)
    keep = pip(cen, loop2)
    mats = np.full(len(tri), MAT_ORDER.index(default))
    for mat, loops in polys:
        ins = np.zeros(len(tri), bool)
        for p in loops:
            ins |= pip(cen, p)
        if mat is None:
            keep &= ~ins
        else:
            mats[ins] = MAT_ORDER.index(mat)
    tri, mats = tri[keep], mats[keep]
    used = np.unique(tri)
    back = np.full(len(V), -1, int)
    back[used] = np.arange(len(used))
    P = lift(S, kind, V[used])
    onb = np.zeros(len(used), bool)
    for k in range(len(loop2)):                       # seam vertices keep their shared coordinates
        o = back[vmap[k]] if vmap[k] >= 0 else -1
        if o >= 0:
            P[o] = loop3[k]
            onb[o] = True
    a2, b2 = loop2, np.roll(loop2, -1, axis=0)        # vertices the triangulation added on the boundary
    a3, b3 = loop3, np.roll(loop3, -1, axis=0)
    isnew = np.ones(len(V), bool)
    isnew[vmap[vmap >= 0]] = False
    for o in np.nonzero(isnew[used])[0]:
        p = V[used[o]]
        ab = b2 - a2
        t = np.clip(((p - a2) * ab).sum(1) / np.maximum((ab ** 2).sum(1), 1e-18), 0.0, 1.0)
        d = np.linalg.norm(a2 + t[:, None] * ab - p, axis=1)
        k = int(np.argmin(d))
        if d[k] < 1e-6:
            P[o] = a3[k] + t[k] * (b3[k] - a3[k])
    N = S.normal(P)
    tri = back[tri]
    flip = (np.cross(P[tri[:, 1]] - P[tri[:, 0]], P[tri[:, 2]] - P[tri[:, 0]]) * N[tri].sum(1)).sum(1) < 0.0
    tri[flip] = tri[flip][:, ::-1]
    return P, N, tri, mats


class Mesh:
    """Triangle soup with one normal per vertex (hard edges are duplicated vertices)."""

    def __init__(self):
        self.P, self.N, self.T, self.M, self.n = [], [], [], [], 0

    def add(self, P, N, T, mats):
        self.P.append(np.asarray(P, float))
        self.N.append(np.asarray(N, float))
        self.T.append(np.asarray(T, int) + self.n)
        if isinstance(mats, str):
            mats = MAT_ORDER.index(mats)
        m = np.asarray(mats)
        self.M.append(np.full(len(T), int(m)) if m.ndim == 0 else m)
        self.n += len(P)

    def add_flat(self, P, faces, mat, away=None):
        """Faces (triangles or convex polygons) with their own face normals.
        With `away` (a point inside the part) every face is turned to look away from it."""
        P = np.asarray(P, float)
        for f in faces:
            q = P[list(f)]
            nrm = np.cross(q[1] - q[0], q[2] - q[0])
            nrm /= max(np.linalg.norm(nrm), 1e-12)
            if away is not None and np.dot(nrm, q.mean(0) - np.asarray(away, float)) < 0.0:
                q, nrm = q[::-1], -nrm
            t = [(0, k, k + 1) for k in range(1, len(f) - 1)]
            self.add(q, np.tile(nrm, (len(f), 1)), t, mat)

    def add_mesh(self, other, mirror=False):
        P, N, T, M = other.arrays()
        if mirror:
            P, N, T = P * (-1.0, 1.0, 1.0), N * (-1.0, 1.0, 1.0), T[:, ::-1]
        self.add(P, N, T, M)

    def arrays(self):
        if not self.P:
            return np.zeros((0, 3)), np.zeros((0, 3)), np.zeros((0, 3), int), np.zeros(0, int)
        return np.vstack(self.P), np.vstack(self.N), np.vstack(self.T), np.concatenate(self.M)

    def welded(self):
        """Merge vertices that share a position and a normal; drop degenerate triangles."""
        P, N, T, M = self.arrays()
        key = np.hstack([np.round(P / 1e-6), np.round(N / 2e-3)]).astype(np.int64)
        _u, first, inv = np.unique(key, axis=0, return_index=True, return_inverse=True)
        T = inv.reshape(-1)[T]
        good = (T[:, 0] != T[:, 1]) & (T[:, 1] != T[:, 2]) & (T[:, 0] != T[:, 2])
        out = Mesh()
        out.add(P[first], N[first], T[good], M[good])
        return out


def oriented(P, N, T):
    """Turn triangles so that they face the way their vertex normals point."""
    P, N, T = np.asarray(P, float), np.asarray(N, float), np.array(T, int)
    flip = (np.cross(P[T[:, 1]] - P[T[:, 0]], P[T[:, 2]] - P[T[:, 0]]) * N[T].sum(1)).sum(1) < 0.0
    T[flip] = T[flip][:, ::-1]
    return P, N, T


# --------------------------------------------------------------------------
# Seams: the curves the patches share
# --------------------------------------------------------------------------
def samples(a, b, step, extra=()):
    """Sorted values from a to b, at most `step` apart, passing exactly through the extras."""
    keys = sorted({float(a), float(b)} | {float(e) for e in extra if a + 1e-6 < e < b - 1e-6})
    out = []
    for p, q in zip(keys[:-1], keys[1:]):
        n = max(1, int(math.ceil((q - p) / step - 1e-9)))
        out.extend(p + (q - p) * k / n for k in range(n))
    out.append(keys[-1])
    return np.array(out)


def join(*parts):
    """Closed loop from polylines that each start where the one before ended."""
    return np.vstack([p[:-1] for p in parts])


def corner_seam(S, end, zs):
    """Seam up the middle of a rounded plan corner, from zs[0] to zs[-1]."""
    C = S.corner_mid(zs, end)
    top = S.settle(C, 't')
    if 'b' not in S.parts(C[:1]):
        return top
    return np.where((zs > 0.5 * (zs[0] + zs[-1]))[:, None], top, S.settle(C, 'b'))


def body_seams(B, zfeat=(), yfeat=(), xfeat=()):
    st = MAXSEG
    q, sharp = {}, {}
    for end, lim in (('f', (0.05, 0.40, 0.60, 0.95)), ('r', (0.05, 0.50, 0.80, 1.20))):
        zb, zt = B.triple_z(end, 'b', lim[0], lim[1]), B.triple_z(end, 't', lim[2], lim[3])
        zc = B.crease_z(end, zt)
        zs = samples(zb, zt, st, tuple(zfeat) + ((zc,) if end == 'r' else ()))
        q['S' + end] = corner_seam(B, end, zs)
        sharp[end] = B.corner_mid([zb, zt], end)
        if end == 'r':                    # the vertex where the creases of the flank and of the tail meet
            knee = q['Sr'][int(np.argmin(np.abs(zs - zc)))]

    def ends(E, a, b):
        E[0], E[-1] = a, b
        return E

    q['SB'] = ends(B.edge_y('b', samples(sharp['r'][0, 1], sharp['f'][0, 1], st, yfeat)), q['Sr'][0], q['Sf'][0])
    q['ST'] = ends(B.edge_y('t', samples(sharp['r'][1, 1], sharp['f'][1, 1], st, yfeat)), q['Sr'][-1], q['Sf'][-1])
    for end, zb0, zt0 in (('f', 0.19, 0.78), ('r', 0.27, 1.05)):
        q['B' + end] = B.edge_x('b', samples(0.0, sharp[end][0, 0], st, xfeat), end, zb0)
        q['B' + end][-1] = q['S' + end][0]
        q['T' + end] = B.edge_x('t', samples(0.0, sharp[end][1, 0], st, xfeat), end, zt0)
        q['T' + end][-1] = q['S' + end][-1]

    def centre(kind, a, b, ax, extra=()):
        v = samples(a[ax], b[ax], st, extra)
        return ends(lift(B, kind, np.stack([np.zeros(len(v)), v], 1)), a, b)

    # creases: where the rounded shoulder ends, on the top, on the flank and on the tail (the lamp band
    # does the same job on the nose)
    down = (0.0, -1.0)
    ct = top_crease(B, (-0.06, 1.0, TAIL_Y - 0.07, NOSE_Y + 0.07))
    cx = np.vstack([proj('X', knee[None]), crease(B, 'X', q['ST'][1:-1], down, B.top_end)])
    cr = np.vstack([crease(B, 'R', q['Tr'][:-1], down, B.top_end), proj('R', knee[None])])
    cr[0, 0] = 0.0
    q['CT'] = centre('T', q['Tr'][0], q['Tf'][0], 1, (ct[0, 1], ct[-1, 1]))
    q['CB'] = centre('B', q['Br'][0], q['Bf'][0], 1)
    q['CF'] = centre('F', q['Bf'][0], q['Tf'][0], 2, zfeat)
    q['CR'] = centre('R', q['Br'][0], q['Tr'][0], 2, tuple(zfeat) + (cr[0, 1],))
    loops = {
        'X': join(q['SB'], q['Sf'], q['ST'][::-1], q['Sr'][::-1]),
        'T': join(q['CT'], q['Tf'], q['ST'][::-1], q['Tr'][::-1]),
        'B': join(q['CB'], q['Bf'], q['SB'][::-1], q['Br'][::-1]),
        'F': join(q['CF'], q['Tf'], q['Sf'][::-1], q['Bf'][::-1]),
        'R': join(q['CR'], q['Tr'], q['Sr'][::-1], q['Br'][::-1]),
    }
    return q, loops, {'X': [cx], 'T': [ct], 'R': [cr]}


# --------------------------------------------------------------------------
# Lower body
# --------------------------------------------------------------------------
def region(mat, *polys):
    return {'mat': mat, 'polys': list(polys)}


def add_well(mesh, rim, arc, yc, x_in):
    """Black wheel housing: a tunnel from the arch lip inwards, and its end wall."""
    n = len(arc)
    inner = np.stack([np.full(n, x_in), arc[:, 0], arc[:, 1]], 1)
    nrm = np.stack([np.zeros(n), yc - arc[:, 0], TYRE_R - arc[:, 1]], 1) / ARCH_R
    k = np.arange(n - 1)
    T = np.vstack([np.stack([k, k + 1, k + n], 1), np.stack([k + 1, k + n + 1, k + n], 1)])
    mesh.add(*oriented(np.vstack([rim, inner]), np.vstack([nrm, nrm]), T), 'trim_black')
    k = np.arange(n)
    wall = np.vstack([inner, [[x_in, yc, TYRE_R]]])
    T = np.stack([np.full(n, n), k, (k + 1) % n], 1)
    mesh.add(*oriented(wall, np.tile([1.0, 0.0, 0.0], (n + 1, 1)), T), 'trim_black')


def build_body(B, G):
    """Outer skin of the lower body, x >= 0 half."""
    def cross(yc, sgn):                   # where an arch circle meets the sill seam
        y = yc + sgn * 0.40
        for _ in range(5):
            y = yc + sgn * math.sqrt(ARCH_R ** 2 - (B.edge_y('b', [y])[0, 2] - TYRE_R) ** 2)
        return y

    arch_y = {yc: (cross(yc, -1.0), cross(yc, 1.0)) for yc in (AXLE_F, AXLE_R)}
    zfeat = (0.37, 0.572, 0.579, 0.607, 0.615, 0.668, 0.675, 0.735, 0.742, 0.749, 0.75, 0.822, 0.93, 0.938)
    q, loops, creases = body_seams(B, zfeat, [y for pair in arch_y.values() for y in pair],
                                   (0.597, 0.604, 0.698, 0.705))
    half = Mesh()
    holes, notches = [], []
    for yc, x_in in ((AXLE_F, WELL_IN_F), (AXLE_R, WELL_IN_R)):
        pa, pb = (q['SB'][np.argmin(np.abs(q['SB'][:, 1] - y))] for y in arch_y[yc])
        a0 = math.atan2(pb[2] - TYRE_R, pb[1] - yc)
        a1 = math.atan2(pa[2] - TYRE_R, pa[1] - yc) % (2.0 * math.pi)
        a = np.linspace(a0, a1, 41)
        arc = np.stack([yc + ARCH_R * np.cos(a), TYRE_R + ARCH_R * np.sin(a)], 1)
        arc[0], arc[-1] = pb[1:], pa[1:]
        holes.append(np.vstack([arc, [pa[1], pa[2] - 0.3], [pb[1], pb[2] - 0.3]]))
        rim = lift(B, 'X', arc)
        rim[0], rim[-1] = pb, pa
        add_well(half, rim, arc, yc, x_in)
        notches.append(rect(x_in, 1.3, pa[1], pb[1]))

    side = [
        region('paint_ghost', rect(-2.05, 1.90, 0.48, 0.70)),            # where the livery band was
        region('trim_black',
               rect(0.86 - GAP, 0.86 + GAP, 0.0, 1.1),                   # front door, leading edge
               rect(-0.25 - GAP, -0.25 + GAP, 0.0, 1.1),                 # between the doors
               strip([(-1.145, 0.658), (-1.385, 1.01)], 2.0 * GAP),      # rear door, trailing edge
               rect(-1.03, 1.03, 0.24 - GAP, 0.24 + GAP),                # door bottoms
               rect(1.75, 2.6, 0.5755 - GAP, 0.5755 + GAP),              # front bumper joint
               rect(-2.8, -1.70, 0.6715 - GAP, 0.6715 + GAP),            # rear bumper joint
               rect(-2.8, -2.30, 0.0, 0.37),                             # rear valance
               rect(2.01, 2.6, 0.607, 0.749), rect(-2.8, -2.24, 0.742, 0.938)),   # ends of the lamp bands
        region('indicator_front', rect(2.02, 2.6, 0.615, 0.735), rect(1.01, 1.07, 0.745, 0.765)),
        region('taillight', rect(-2.8, -2.25, 0.75, 0.93)),
        region('indicator_rear', rect(-2.8, -2.25, 0.75, 0.822)),
        region(None, *holes),
    ]
    box = (-0.06, 1.0, -2.4, 1.5)

    def cabin(P, margin):                 # the footprint of the greenhouse on the body top, grown by a margin
        return np.maximum(G.F(P) - margin, 0.88 - P[:, 2])

    pit = implicit_loops(B, 'T', lambda P: cabin(P, -0.03), box)
    top = [
        region('trim_black',
               strip([(0.7015, 2.6), (0.7015, 2.12), (0.80, 0.93)], 2.0 * GAP),                  # bonnet
               # the boot lid's sides run into the seal under the rear screen; a line across the lid
               # there would be too thin to draw cleanly from behind and low down, where the camera sits
               strip([(0.6005, -2.8), (0.6005, -2.38), (0.66, -2.05), (0.66, -1.93)], 2.0 * GAP),
               rect(0.80, 1.0, 0.86 - GAP, 0.86 + GAP), rect(0.80, 1.0, -0.25 - GAP, -0.25 + GAP)),
        {'mat': 'trim_black', 'box': box,                                # scuttle and window seals
         'fn': lambda P: cabin(P, 0.012 + 0.028 * smoothstep(0.75, 0.95, P[:, 1])
                              * smoothstep(0.84, 0.74, np.abs(P[:, 0])))},
        region(None, *pit),
    ]
    front = [
        region('trim_black',
               rect(-0.05, 1.0, 0.5755 - GAP, 0.5755 + GAP),             # bumper joint
               rect(-0.05, 1.0, 0.607, 0.749),                           # the band that carries grille and lamps
               rect(-0.05, 0.50, 0.255, 0.385), rect(0.58, 0.76, 0.275, 0.365),   # lower intakes
               rect(0.7015 - GAP, 0.7015 + GAP, 0.742, 0.90)),           # bonnet edge
        region('paint', rect(-0.05, 0.40, 0.645, 0.653), rect(-0.05, 0.40, 0.695, 0.703)),   # grille bars
        region('headlight', rect(0.435, 0.555, 0.615, 0.735), rect(0.567, 0.695, 0.615, 0.735)),   # twin lamps
        region('indicator_front', rect(0.705, 1.0, 0.615, 0.735)),
    ]
    rear = [
        region('trim_black', rect(-0.05, 1.0, 0.0, 0.37), rect(-0.05, 1.0, 0.6715 - GAP, 0.6715 + GAP),
               rect(-0.05, 1.0, 0.742, 0.938)),                          # valance, bumper joint, lamp band
        region('taillight', rect(0.30, 1.0, 0.75, 0.93)),
        region('reverse_light', rect(0.30, 0.45, 0.75, 0.822)),
        region('indicator_rear', rect(0.45, 1.0, 0.75, 0.822)),
        region('trim_black', rect(0.6005 - GAP, 0.6005 + GAP, 0.675, 1.2)),   # boot lid edge
    ]
    for kind, regions, h in (('X', side, 0.06), ('T', top, 0.07), ('F', front, 0.05), ('R', rear, 0.05)):
        half.add(*build_patch(B, kind, loops[kind], regions, creases.get(kind, ()), h=h))
    half.add(*build_patch(B, 'B', loops['B'], [region(None, *notches)], h=0.16, default='trim_black'))
    return half, pit


# --------------------------------------------------------------------------
# Greenhouse
# --------------------------------------------------------------------------
def build_greenhouse(G, B):
    """Cabin skin with its glass, plus a coarse dark lining inside the opaque parts. x >= 0 half."""
    st = MAXSEG
    zA, zC = G.triple_z('f', 't', 1.0, 1.5), G.triple_z('r', 't', 1.0, 1.5)
    SA = corner_seam(G, 'f', samples(G.ZLOW, zA, st))
    SC = corner_seam(G, 'r', samples(G.ZLOW, zC, st))
    rail = G.edge_y('t', samples(G.corner_mid([zC], 'r')[0, 1], G.corner_mid([zA], 'f')[0, 1], st))
    rail[0], rail[-1] = SC[-1], SA[-1]
    v = samples(SC[0, 1], SA[0, 1], st)
    base_s = lift(G, 'X', np.stack([v, np.full(len(v), G.ZLOW)], 1))
    base_s[0], base_s[-1] = SC[0], SA[0]

    def base(corner, y0, d):
        x = samples(0.0, corner[0], st)
        P = G.root(G.band, np.stack([x, np.full(len(x), y0), np.full(len(x), G.ZLOW)], 1), (0.0, d, 0.0), 2.2)
        P[-1] = corner
        return P

    base_f, base_r = base(SA[0], 3.0, -1.0), base(SC[0], -4.2, 1.0)
    bx, bt = (-2.4, 1.3, 0.88, 1.5), (-0.06, 0.95, -2.5, 1.4)
    # creases: where the rounded roof edge ends on the roof; and on the side, where the rounded edge of
    # the C pillar and then of the roof end (further forward the window frame's outline does that job)
    ct = top_crease(G, bt)
    behind = lambda P: G.parts(P)['r'] + G.RC
    cp = crease(G, 'X', SC[1:-1], (1.0, 0.0), behind, 0.4)
    cr = crease(G, 'X', rail[1:-1], (0.0, -1.0), G.top_end)
    cx = np.vstack([cp[G.top_end(lift(G, 'X', cp)) < -0.005], cr[behind(lift(G, 'X', cr)) < -0.005]])
    v = samples(base_r[0, 1], base_f[0, 1], st, (ct[0, 1], ct[-1, 1]))
    centre = lift(G, 'T', np.stack([np.zeros(len(v)), v], 1))
    centre[0], centre[-1] = base_r[0], base_f[0]
    loop_x = join(base_s, SA, rail[::-1], SC[::-1])
    loop_t = join(centre, base_f, SA, rail[::-1], SC[::-1], base_r[::-1])

    def dlo(P):                           # the whole side window opening
        p = G.parts(P)
        c = -0.7927 * (P[:, 1] + 1.36) + 0.6098 * (P[:, 2] - 0.97)
        return filn([p['t'] + 0.085, p['f'] + 0.085, 0.014 - B.F(P), c], 0.03)

    def side_glass(P):                    # two panes: the B pillar and the mirror plate stay black
        d, y = dlo(P), P[:, 1]
        return np.minimum(filn([d, y - 0.62, -0.21 - y], 0.03), filn([d, y + 0.29], 0.03))

    def screens(P):
        p = G.parts(P)
        return filn([p['t'] + 0.034, p['s'] + np.where(P[:, 1] > -0.5, 0.075, 0.11), 0.02 - B.F(P)], 0.03)

    gx, fx = implicit_loops(G, 'X', side_glass, bx), implicit_loops(G, 'X', lambda P: dlo(P) - 0.025, bx)
    gt, ft = implicit_loops(G, 'T', screens, bt), implicit_loops(G, 'T', lambda P: screens(P) - 0.025, bt)
    half = Mesh()
    half.add(*build_patch(G, 'X', loop_x, [region('trim_black', *fx), region('glass', *gx)], [cx], h=0.055))
    half.add(*build_patch(G, 'T', loop_t, [region('trim_black', *ft), region('glass', *gt)], [ct], h=0.065))
    for kind, loop, glass in (('X', loop_x, gx), ('T', loop_t, gt)):
        P, N, T, M = build_patch(G, kind, loop, [region(None, *glass)], h=0.16, default='interior')
        half.add(P - 0.012 * N, -N, T[:, ::-1], M)
    return half


# --------------------------------------------------------------------------
# Simple solids for the fittings
# --------------------------------------------------------------------------
HEXA = [(0, 1, 2, 3), (4, 5, 6, 7), (0, 1, 5, 4), (1, 2, 6, 5), (2, 3, 7, 6), (3, 0, 4, 7)]


def add_hexa(mesh, c, mat):
    """Eight corners: the bottom four in order, then the top four above them."""
    c = np.asarray(c, float)
    mesh.add_flat(c, HEXA, mat, away=c.mean(0))


def add_box(mesh, lo, hi, mat):
    (x0, y0, z0), (x1, y1, z1) = lo, hi
    add_hexa(mesh, [(x0, y0, z0), (x1, y0, z0), (x1, y1, z0), (x0, y1, z0),
                    (x0, y0, z1), (x1, y0, z1), (x1, y1, z1), (x0, y1, z1)], mat)


def add_prism(mesh, poly, z0, z1, mat):
    """Convex outline in plan, pulled up from z0 to z1 (z1 may differ for each corner). No underside."""
    poly = np.asarray(poly, float)
    n = len(poly)
    P = np.vstack([np.c_[poly, np.full(n, z0)], np.c_[poly, np.broadcast_to(z1, n)]])
    faces = [tuple(range(n, 2 * n))] + [(k, (k + 1) % n, n + (k + 1) % n, n + k) for k in range(n)]
    mesh.add_flat(P, faces, mat, away=P.mean(0))


def add_plaque(mesh, c, r, u, polys, mat, lift_by=0.0):
    """Flat convex outlines drawn in the plane through c spanned by r (right) and u (up)."""
    c, r, u = (np.asarray(v, float) for v in (c, r, u))
    n = np.cross(r, u)
    for p in polys:
        p = np.asarray(p, float)
        P = c + lift_by * n + p[:, :1] * r + p[:, 1:] * u
        mesh.add_flat(P, [tuple(range(len(p)))], mat, away=P.mean(0) - n)


def lathe(mesh, pts, n, mat, origin=(0.0, 0.0, 0.0), axis=(1.0, 0.0, 0.0), up=(0.0, 0.0, 1.0),
          normals=None, pattern=None):
    """One smooth strip of a surface of revolution. pts are (distance along the axis, radius), ordered
    so that the outside is to the left of the direction of travel."""
    pts = np.asarray(pts, float)
    ax = np.asarray(axis, float) / np.linalg.norm(axis)
    v = np.asarray(up, float) - np.dot(up, ax) * ax
    v /= np.linalg.norm(v)
    u = np.cross(v, ax)
    if normals is None:
        d = np.diff(pts, axis=0)
        d /= np.linalg.norm(d, axis=1, keepdims=True)
        tn = np.vstack([d[:1], d[1:] + d[:-1], d[-1:]])
        tn /= np.linalg.norm(tn, axis=1, keepdims=True)
        normals = np.stack([-tn[:, 1], tn[:, 0]], 1)
    normals = np.asarray(normals, float)
    th = np.arange(n) * (2.0 * math.pi / n)
    ring = np.cos(th)[:, None] * u + np.sin(th)[:, None] * v
    m = len(pts)
    P = (np.asarray(origin, float) + pts[:, 0, None, None] * ax + pts[:, 1, None, None] * ring[None]).reshape(-1, 3)
    N = normals[:, 0, None, None] * ax + normals[:, 1, None, None] * ring[None]
    N[pts[:, 1] < 1e-9] = np.sign(normals[pts[:, 1] < 1e-9, 0])[:, None, None] * ax
    T, M = [], []
    for i in range(m - 1):
        for j in range(n):
            a, b, c, d = i * n + j, i * n + (j + 1) % n, (i + 1) * n + (j + 1) % n, (i + 1) * n + j
            mi = MAT_ORDER.index(pattern(i, j) if pattern else mat)
            if pts[i, 1] > 1e-9:
                T.append((a, b, d))
                M.append(mi)
            if pts[i + 1, 1] > 1e-9:
                T.append((b, c, d))
                M.append(mi)
    mesh.add(*oriented(P, N.reshape(-1, 3), T), np.array(M))


# --------------------------------------------------------------------------
# Cabin and fittings
# --------------------------------------------------------------------------
FLOOR_Z = 0.80                    # the dark cabin floor sits just above the wheel housings


def add_tub(mesh, B, pit):
    """Dark floor and walls hanging from the edge of the opening in the body top. x >= 0 half."""
    rim = densify(half_loop(max(pit, key=loop_area)), 0.07, False)
    n = len(rim)
    d = np.gradient(rim, axis=0)
    nrm = np.stack([-d[:, 1], d[:, 0]], 1)
    nrm /= np.linalg.norm(nrm, axis=1, keepdims=True)
    cen = rim.mean(0)
    nrm *= np.sign(((cen - rim) * nrm).sum(1))[:, None]
    N = np.c_[nrm, np.zeros(n)]
    low = np.c_[rim, np.full(n, FLOOR_Z)]
    k = np.arange(n - 1)
    T = np.vstack([np.stack([k, k + 1, k + n], 1), np.stack([k + 1, k + n + 1, k + n], 1)])
    mesh.add(*oriented(np.vstack([lift(B, 'T', rim), low]), np.vstack([N, N]), T), 'interior')
    T = np.stack([np.full(n - 1, n), k, k + 1], 1)
    mesh.add(*oriented(np.vstack([low, [[0.0, cen[1], FLOOR_Z]]]), np.tile([0.0, 0.0, 1.0], (n + 1, 1)), T),
             'interior')


def add_side_parts(mesh, B, G):
    """Fittings that exist once on each side (built for +X, mirrored later)."""
    # front seat back and head restraint
    add_hexa(mesh, [(0.14, -0.50, 0.78), (0.60, -0.50, 0.78), (0.60, -0.36, 0.78), (0.14, -0.36, 0.78),
                    (0.16, -0.64, 1.10), (0.58, -0.64, 1.10), (0.58, -0.52, 1.10), (0.16, -0.52, 1.10)], 'interior')
    add_box(mesh, (0.25, -0.69, 1.12), (0.49, -0.58, 1.27), 'interior')
    add_box(mesh, (0.24, -1.585, 1.08), (0.48, -1.48, 1.21), 'interior')        # rear head restraint
    # door mirror: black foot on the plate in the window corner, painted shell, bright glass facing back
    add_box(mesh, (0.85, 0.665, 0.985), (0.95, 0.735, 1.03), 'trim_black')
    add_hexa(mesh, [(0.94, 0.655, 0.985), (1.10, 0.655, 0.985), (1.05, 0.765, 1.005), (0.95, 0.765, 1.005),
                    (0.94, 0.655, 1.095), (1.10, 0.655, 1.095), (1.05, 0.765, 1.075), (0.95, 0.765, 1.075)], 'paint')
    add_plaque(mesh, (1.02, 0.655, 1.04), (1.0, 0.0, 0.0), (0.0, 0.0, 1.0),
               [rect(-0.068, 0.068, -0.043, 0.043)], 'badge', 0.001)
    # door handles
    for y0, y1 in ((-0.20, -0.06), (-1.24, -1.10)):
        add_box(mesh, (0.900, y0, 0.850), (0.925, y1, 0.878), 'trim_black')
    # blanking plug where a lightbar foot was bolted through the roof
    c = lift(G, 'T', np.array([[0.38, -0.15]]))
    nrm = G.normal(c)[0]
    r = np.cross((0.0, 1.0, 0.0), nrm)
    r /= np.linalg.norm(r)
    add_plaque(mesh, c[0], r, np.cross(nrm, r), [circle(0.0, 0.0, 0.021, 12)], 'trim_black', 0.002)


GLYPHS = {     # strokes of the plate lettering, in millimetres, on a 50 x 79 cell
    'L': [[(0, 0), (14, 0), (14, 79), (0, 79)], [(14, 0), (50, 0), (50, 14), (14, 14)]],
    'V': [[(18, 0), (32, 0), (14, 79), (0, 79)], [(18, 0), (32, 0), (50, 79), (36, 79)]],
    '0': [[(0, 0), (14, 0), (14, 79), (0, 79)], [(36, 0), (50, 0), (50, 79), (36, 79)],
          [(14, 0), (36, 0), (36, 14), (14, 14)], [(14, 65), (36, 65), (36, 79), (14, 79)]],
    '1': [[(18, 0), (32, 0), (32, 79), (18, 79)]],
}


def add_plate(mesh, c, r, u, mat, text='LV 001'):
    """Number plate, 520 x 111 mm, with its face centred on c. "LV 001" is not a registration
    that can exist: it is the project's stand-in."""
    c, r, u = (np.asarray(v, float) for v in (c, r, u))
    n = np.cross(r, u)
    f = [c + sx * 0.26 * r + sz * 0.0555 * u for sx, sz in ((-1, -1), (1, -1), (1, 1), (-1, 1))]
    add_hexa(mesh, [p - 0.02 * n for p in f] + f, mat)
    x = -158.0
    for ch in text:
        if ch == ' ':
            x += 33.0 - 11.0
            continue
        strokes = [(np.array(s, float) + (x, -39.5)) / 1000.0 for s in GLYPHS[ch]]
        add_plaque(mesh, c, r, u, strokes, 'trim_black', 0.001)
        x += 61.0


def add_badge(mesh, c, r, u):
    """The Calder mark, invented for this project: a square-cornered C with a square stud in its
    mouth. r is the viewer's right, so it reads the right way round at both ends of the car."""
    o, i, s = 0.037, 0.023, 0.0095          # outer and inner half-size of the C, half-size of the stud
    mark = [rect(-o, -i, -o, o),            # upright
            rect(-i, o, i, o),              # top arm
            rect(-i, o, -o, -i),            # bottom arm
            rect(0.016 - s, 0.016 + s, -s, s)]
    add_plaque(mesh, c, r, u, mark, 'badge', 0.002)


def add_centre_parts(mesh, B, G):
    """Fittings that are not mirrored."""
    # dashboard, instrument cowl in front of the driver (right-hand drive), rear seat back, parcel shelf
    add_prism(mesh, [(-0.78, 0.55), (0.78, 0.55), (0.78, 0.86), (0.45, 0.96), (-0.45, 0.96), (-0.78, 0.86)],
              FLOOR_Z - 0.02, [0.95, 0.95, 0.972, 0.978, 0.978, 0.972], 'interior')
    add_box(mesh, (0.20, 0.52, 0.94), (0.54, 0.70, 1.012), 'interior')
    add_hexa(mesh, [(-0.66, -1.42, 0.78), (0.66, -1.42, 0.78), (0.66, -1.28, 0.78), (-0.66, -1.28, 0.78),
                    (-0.64, -1.55, 1.07), (0.64, -1.55, 1.07), (0.64, -1.43, 1.07), (-0.64, -1.43, 1.07)], 'interior')
    add_plaque(mesh, (0.0, 0.0, 1.045), (1.0, 0.0, 0.0), (0.0, 1.0, 0.0),
               [[(-0.72, -1.46), (0.72, -1.46), (0.72, -1.88), (0.40, -1.95), (-0.40, -1.95), (-0.72, -1.88)]],
               'interior')
    # plates and badges follow the lean of the panel they sit on
    def lean(y_of_z, z, dz=0.04):
        t = np.array([0.0, float(y_of_z(z + dz) - y_of_z(z - dz)), 2.0 * dz])
        return t / np.linalg.norm(t)

    add_plate(mesh, (0.0, NOSE_Y - 0.001, 0.4805), (-1.0, 0.0, 0.0), (0.0, 0.0, 1.0), 'plate_white')
    u = lean(B.Y0, 0.83)
    add_plate(mesh, np.array([0.0, float(B.Y0(0.83)), 0.83]) + 0.007 * np.cross((1.0, 0.0, 0.0), u),
              (1.0, 0.0, 0.0), u, 'plate_yellow')
    u = lean(B.Y1, 0.6735)
    add_badge(mesh, (0.0, float(B.Y1(0.6735)), 0.6735), (-1.0, 0.0, 0.0), u)
    u = lean(B.Y0, 0.985)
    add_badge(mesh, (0.0, float(B.Y0(0.985)), 0.985), (1.0, 0.0, 0.0), u)
    # the extra aerial the force fitted, left of the boot lid, and the exhaust tail pipe
    z = float(B.ztop(0.35, -2.15))
    lathe(mesh, [(-0.004, 0.030), (0.010, 0.022), (0.020, 0.008), (0.085, 0.006), (0.085, 0.0)], 8, 'trim_black',
          origin=(-0.35, -2.15, z), axis=(0.0, 0.0, 1.0), up=(0.0, 1.0, 0.0))
    at = dict(origin=(0.55, -2.33, 0.245), axis=(0.0, -1.0, 0.0), up=(0.0, 0.0, 1.0))
    lathe(mesh, [(0.0, 0.032), (0.14, 0.032)], 10, 'badge', **at)
    lathe(mesh, [(0.14, 0.032), (0.14, 0.026)], 10, 'badge', **at)
    lathe(mesh, [(0.14, 0.026), (0.07, 0.026)], 10, 'trim_black', **at)
    lathe(mesh, [(0.07, 0.026), (0.07, 0.0)], 10, 'trim_black', **at)


# --------------------------------------------------------------------------
# Wheels and steering wheel
# --------------------------------------------------------------------------
WHEEL_SEGS = 32


def build_wheel():
    """Right-hand wheel: black steel wheel, small bright centre cap, plain tyre. The axle is the
    local X axis and the outer face looks towards +X; the origin is the hub centre."""
    w = Mesh()
    n = WHEEL_SEGS
    hw = TYRE_W / 2.0
    lathe(w, [(-0.106, 0.238), (-hw, 0.268), (-hw, 0.300), (-0.114, 0.326), (-0.092, 0.338), (-0.050, TYRE_R),
              (0.050, TYRE_R), (0.092, 0.338), (0.114, 0.326), (hw, 0.300), (hw, 0.268), (0.106, 0.238)], n, 'tyre')
    lathe(w, [(0.106, 0.238), (0.112, 0.236), (0.112, 0.226)], n, 'rim')                    # rim flange
    lathe(w, [(0.112, 0.226), (0.074, 0.212)], n, 'rim')                                    # rim well
    lathe(w, [(0.074, 0.212), (0.082, 0.196), (0.094, 0.150), (0.102, 0.092), (0.102, 0.050)], n, 'rim',
          pattern=lambda i, j: 'trim_black' if i == 1 and j % 4 in (1, 2) else 'rim')       # disc, eight vents
    lathe(w, [(0.102, 0.050), (0.118, 0.044), (0.124, 0.0)], n, 'badge')                    # centre cap
    for k in range(5):                                                                      # wheel nuts
        a = math.radians(90.0 + 72.0 * k)
        lathe(w, [(0.102, 0.011), (0.115, 0.011)], 6, 'badge', origin=(0.0, 0.071 * math.cos(a), 0.071 * math.sin(a)))
        lathe(w, [(0.115, 0.011), (0.115, 0.0)], 6, 'badge', origin=(0.0, 0.071 * math.cos(a), 0.071 * math.sin(a)))
    lathe(w, [(-0.085, 0.0), (-0.085, 0.212), (-0.112, 0.226)], n, 'trim_black')            # dark back of the wheel
    lathe(w, [(-0.112, 0.226), (-0.112, 0.236), (-0.106, 0.238)], n, 'rim')
    return w


STEER_AT = (0.36, 0.42, 0.985)                      # right-hand drive: the driver sits on +X
STEER_TILT = math.radians(68.0)                     # how far the column leans back from upright


def build_steering_wheel():
    """Steering wheel about its own centre, in its own frame: it turns about local Z. The object
    is tilted by STEER_TILT about X, which points local Z up the column towards the driver, so
    the game can turn the wheel about one axis of its node (local Y once exported Y-up)."""
    w = Mesh()
    at = dict(axis=(0.0, 0.0, 1.0), up=(0.0, 1.0, 0.0))
    ph = np.arange(7) * (2.0 * math.pi / 6)
    lathe(w, np.stack([0.016 * np.sin(ph), 0.185 + 0.016 * np.cos(ph)], 1), 18, 'interior',
          normals=np.stack([np.sin(ph), np.cos(ph)], 1), **at)
    lathe(w, [(-0.03, 0.055), (0.012, 0.045), (0.012, 0.0)], 10, 'interior', **at)
    ax = np.array([0.0, 0.0, 1.0])
    r = np.array([1.0, 0.0, 0.0])
    u = np.cross(ax, r)
    for d in (r, -r, -u):                                                # three flat spokes
        s = np.cross(ax, d)
        c = [0.04 * d + 0.016 * s - 0.008 * ax, 0.176 * d + 0.013 * s - 0.008 * ax,
             0.176 * d - 0.013 * s - 0.008 * ax, 0.04 * d - 0.016 * s - 0.008 * ax]
        add_hexa(w, c + [p + 0.014 * ax for p in c], 'interior')
    return w


def build_model():
    """Everything, as {object name: (Mesh, origin, tilt about X)}; mesh coordinates are relative to
    the origin. The two wheels on each side share one mesh."""
    B, G = Body(), Greenhouse()
    half, pit = build_body(B, G)
    half.add_mesh(build_greenhouse(G, B))
    add_tub(half, B, pit)
    add_side_parts(half, B, G)
    body = Mesh()
    body.add_mesh(half)
    body.add_mesh(half, mirror=True)
    add_centre_parts(body, B, G)
    right = build_wheel()
    left = Mesh()
    left.add_mesh(right, mirror=True)
    x = TRACK / 2.0
    return {
        'body': (body.welded(), (0.0, 0.0, 0.0), 0.0),
        'wheel_fl': (left, (-x, AXLE_F, TYRE_R), 0.0),
        'wheel_fr': (right, (x, AXLE_F, TYRE_R), 0.0),
        'wheel_rl': (left, (-x, AXLE_R, TYRE_R), 0.0),
        'wheel_rr': (right, (x, AXLE_R, TYRE_R), 0.0),
        # not "steering_wheel": Godot's importer reads a name ending in "wheel" as a physics wheel
        'steering': (build_steering_wheel(), STEER_AT, STEER_TILT),
    }


# --------------------------------------------------------------------------
# Blender side
# --------------------------------------------------------------------------
def make_material(name):
    """Plain Principled material: flat colour, no textures. The game switches the lamps on by
    raising emission on the light materials, so none of them emits here."""
    col, metallic, rough, alpha = MATERIALS[name]
    mat = bpy.data.materials.get(name) or bpy.data.materials.new(name)
    try:
        mat.use_nodes = True
    except Exception:
        pass
    nt = mat.node_tree
    nt.nodes.clear()
    out = nt.nodes.new('ShaderNodeOutputMaterial')
    bsdf = nt.nodes.new('ShaderNodeBsdfPrincipled')
    bsdf.location = (-300.0, 0.0)
    nt.links.new(bsdf.outputs['BSDF'], out.inputs['Surface'])
    bsdf.inputs['Base Color'].default_value = (col[0], col[1], col[2], 1.0)
    bsdf.inputs['Metallic'].default_value = metallic
    bsdf.inputs['Roughness'].default_value = rough
    bsdf.inputs['Alpha'].default_value = alpha
    mat.diffuse_color = (col[0], col[1], col[2], alpha)
    mat.metallic, mat.roughness = metallic, rough
    mat.use_backface_culling = True
    if alpha < 1.0:
        for attr, value in (('surface_render_method', 'BLENDED'), ('blend_method', 'BLEND')):
            try:
                setattr(mat, attr, value)
            except Exception:
                pass
    return mat


def make_mesh(name, mesh):
    P, N, T, M = mesh.arrays()
    area = np.linalg.norm(np.cross(P[T[:, 1]] - P[T[:, 0]], P[T[:, 2]] - P[T[:, 0]]), axis=1)
    T, M = T[area > 1e-11], M[area > 1e-11]
    used = [int(i) for i in np.unique(M)]
    slot = np.zeros(len(MAT_ORDER), int)
    slot[used] = np.arange(len(used))
    me = bpy.data.meshes.new(name)
    me.from_pydata(P.tolist(), [], T.tolist())
    for i in used:
        me.materials.append(make_material(MAT_ORDER[i]))
    me.polygons.foreach_set('material_index', slot[M].tolist())
    me.shade_smooth()
    me.update()
    me.normals_split_custom_set_from_vertices(N.tolist())
    return me


def make_object(name, data, origin, tilt=0.0):
    ob = bpy.data.objects.new(name, data)
    ob.location = origin
    ob.rotation_euler = (tilt, 0.0, 0.0)
    bpy.context.scene.collection.objects.link(ob)
    return ob


def build_scene(clear=True):
    """Build the car in the current scene. With clear, everything else in the file goes first."""
    if clear:
        for ob in list(bpy.data.objects):
            bpy.data.objects.remove(ob, do_unlink=True)
        for store in (bpy.data.meshes, bpy.data.cameras, bpy.data.lights, bpy.data.materials):
            for block in list(store):
                if block.users == 0:
                    store.remove(block)
    scene = bpy.context.scene
    scene.unit_settings.system = 'METRIC'
    scene.unit_settings.scale_length = 1.0
    made, objects = {}, {}
    shared = {'wheel_fl': 'wheel_left', 'wheel_fr': 'wheel_right'}
    for name, (mesh, origin, tilt) in build_model().items():
        if id(mesh) not in made:                # one mesh for the wheels on each side
            made[id(mesh)] = make_mesh(shared.get(name, name), mesh)
        objects[name] = make_object(name, made[id(mesh)], origin, tilt)
    return objects


def forget_folders():
    """A .blend keeps the folder its file browsers last showed, which starts out as the home folder
    of whoever runs this. The file goes into a public repository, so blank them before saving."""
    for screen in bpy.data.screens:
        for area in screen.areas:
            for space in area.spaces:
                if space.type == 'FILE_BROWSER' and space.params is not None:
                    space.params.directory = b''


def main(argv):
    build_scene()
    if '--blend' in argv:
        forget_folders()
        bpy.ops.wm.save_as_mainfile(filepath=argv[argv.index('--blend') + 1])
    if '--glb' in argv:        # +Y up: the nose ends up pointing along -Z, the left side on -X
        bpy.ops.export_scene.gltf(filepath=argv[argv.index('--glb') + 1], export_format='GLB', export_yup=True,
                                  export_apply=True, export_cameras=False, export_lights=False)


if bpy is not None and __name__ == '__main__':
    main(sys.argv[sys.argv.index('--') + 1:] if '--' in sys.argv else [])
