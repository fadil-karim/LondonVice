"""Test weapons: rebuilds the three on-foot weapon models from an empty Blender scene.

All three are invented for this project. They are archetypes, not replicas: each is
laid out the way its class of firearm has to be (a striker-fired service pistol, a
stamped-receiver 7.62 mm rifle with wooden furniture, a semi-automatic 12-bore with a
tube magazine), but every outline, proportion and detail below is a number chosen
here. Nothing is traced, scanned or copied from a real firearm or from any game, and
there are no maker's marks, names or engravings.

    pistol    Arlberg P9
    rifle     Volkhov 762
    shotgun   Corvara S12

Run it with Blender's Python module (pip install bpy==5.2.5 numpy) or Blender's own Python:

    python tools/blender/weapons.py -- --out assets/weapons [--only pistol|rifle|shotgun] [--renders out/weapons]

Each weapon is written to <out>/<key>/<key>.glb and <out>/<key>/source/<key>.blend. The
GLB comes out the same, byte for byte, every time. --renders draws check pictures of each
weapon (both sides, above, two quarters, over the shoulder, and the spent case) with the
lighting the vehicle checks use; they are not part of the model. Everything above the
"Blender side" marker is plain numpy and can be imported without Blender for checks.

Axes (Blender): muzzle +Y, up +Z, the shooter's right +X, metres, real size. Exported
Y-up, so in the game the barrel points along -Z. The origin is the middle of the pistol
grip, where the palm of the firing hand closes round it.

What the game relies on, for every weapon:

    frame        every part that does not move
    slide        the part that cycles, drawn forward; it slides straight back to slide_back
    magazine     the detachable magazine, seated (pistol and rifle); its origin is its top centre
    case         one spent case, parked 0.3 m to the right, its origin at its centre
    muzzle, eject, slide_back, support, sight_rear, sight_front   marker points (empties)
    stock        middle of the butt plate (rifle and shotgun)
    port         middle of the loading port underneath (shotgun)

Godot's importer reads the end of a node's name as a hint, so no name here ends in one.
"""

import math
import os
import sys

import numpy as np

try:  # Blender is optional: the geometry core runs without it
    import bpy
except ImportError:  # pragma: no cover
    bpy = None

MATERIALS = {
    # name: (base colour, linear; metallic; roughness)
    'steel_dark': ((0.030, 0.032, 0.036), 0.70, 0.46),      # parkerised or blued steel
    'steel_grey': ((0.072, 0.076, 0.082), 0.75, 0.42),      # phosphate-grey pressed steel
    'steel_bright': ((0.52, 0.53, 0.55), 1.00, 0.30),       # bare polished steel: bolts, barrel hood
    'alloy_black': ((0.024, 0.024, 0.027), 0.45, 0.38),     # satin anodised aluminium
    'polymer': ((0.020, 0.020, 0.022), 0.0, 0.62),          # matte moulded plastic
    'polymer_rough': ((0.013, 0.013, 0.014), 0.0, 0.88),    # the stippled parts a hand holds
    'wood': ((0.150, 0.058, 0.020), 0.0, 0.40),             # oiled hardwood, satin
    'rubber': ((0.011, 0.011, 0.011), 0.0, 0.95),
    'brass': ((0.72, 0.50, 0.17), 1.00, 0.28),
    'copper': ((0.62, 0.27, 0.15), 1.00, 0.34),             # bullet jackets
    'case_steel': ((0.090, 0.105, 0.065), 0.80, 0.40),      # lacquered steel cartridge case
    'hull_red': ((0.40, 0.018, 0.018), 0.0, 0.50),          # plastic shotgun hull
    'sight_white': ((0.82, 0.82, 0.78), 0.0, 0.60),
    'recess_black': ((0.003, 0.003, 0.003), 0.0, 1.00),     # bores, ports and other holes
}
MAT_ORDER = list(MATERIALS)
CASE_AT = (0.30, 0.0, 0.0)        # the spent case waits here, to the right of the weapon


# --------------------------------------------------------------------------
# Outlines (2D)
# --------------------------------------------------------------------------
def area2(p):
    """Twice the signed area of an outline: positive when it runs anticlockwise."""
    p = np.asarray(p, float)
    q = np.roll(p, -1, axis=0)
    return float((p[:, 0] * q[:, 1] - q[:, 0] * p[:, 1]).sum())


def inset(poly, d):
    """The outline moved inwards by d, one point for each point (mitred corners)."""
    p = np.asarray(poly, float)
    e = np.roll(p, -1, axis=0) - p
    e /= np.maximum(np.linalg.norm(e, axis=1, keepdims=True), 1e-12)
    nrm = np.stack([-e[:, 1], e[:, 0]], 1) * (1.0 if area2(p) > 0.0 else -1.0)   # inward normal of each edge
    n1, n2 = np.roll(nrm, 1, axis=0), nrm
    k = 1.0 + (n1 * n2).sum(1, keepdims=True)
    return p + d * (n1 + n2) / np.maximum(k, 0.25)


def arc(c, r, a0, a1, n):
    """n + 1 points on a circle from angle a0 to a1 (degrees)."""
    a = np.radians(np.linspace(a0, a1, n + 1))
    return np.stack([c[0] + r * np.cos(a), c[1] + r * np.sin(a)], 1)


def rrect(u0, u1, v0, v1, r, n=2):
    """Rounded rectangle, anticlockwise, n segments to a corner."""
    return np.vstack([arc((u1 - r, v0 + r), r, -90.0, 0.0, n), arc((u1 - r, v1 - r), r, 0.0, 90.0, n),
                      arc((u0 + r, v1 - r), r, 90.0, 180.0, n), arc((u0 + r, v0 + r), r, 180.0, 270.0, n)])


def superellipse(a, b, e, n, c=(0.0, 0.0)):
    """A squared-off oval: e = 2 is an ellipse, larger is squarer. n points, anticlockwise."""
    t = np.arange(n) * (2.0 * math.pi / n)
    ct, st = np.cos(t), np.sin(t)
    return np.stack([c[0] + a * np.sign(ct) * np.abs(ct) ** (2.0 / e),
                     c[1] + b * np.sign(st) * np.abs(st) ** (2.0 / e)], 1)


def fillet(poly, radii, n=3):
    """Round the corners of an outline. radii is one radius for each point (0 leaves it sharp)."""
    p = np.asarray(poly, float)
    out = []
    for i in range(len(p)):
        r = radii[i] if hasattr(radii, '__len__') else radii
        a, b, c = p[i - 1], p[i], p[(i + 1) % len(p)]
        u1, u2 = a - b, c - b
        l1, l2 = np.linalg.norm(u1), np.linalg.norm(u2)
        u1, u2 = u1 / l1, u2 / l2
        half = 0.5 * math.acos(float(np.clip(u1 @ u2, -1.0, 1.0)))
        if r <= 0.0 or half > math.radians(88.0):
            out.append(b)
            continue
        t = min(r / math.tan(half), 0.49 * l1, 0.49 * l2)
        r = t * math.tan(half)
        mid = (u1 + u2) / np.linalg.norm(u1 + u2)
        centre = b + mid * (r / math.sin(half))
        s, f = b + u1 * t - centre, b + u2 * t - centre
        a0 = math.atan2(s[1], s[0])
        da = (math.atan2(f[1], f[0]) - a0 + math.pi) % (2.0 * math.pi) - math.pi
        for k in range(n + 1):
            ang = a0 + da * k / n
            out.append(centre + r * np.array([math.cos(ang), math.sin(ang)]))
    kept = []
    for q in out:                             # two rounded corners can all but meet: one point there is enough
        if not kept or np.linalg.norm(q - kept[-1]) > 1e-4:
            kept.append(q)
    if len(kept) > 3 and np.linalg.norm(kept[0] - kept[-1]) <= 1e-4:
        kept.pop()
    return np.array(kept)


def earclip(poly):
    """Triangles of a simple anticlockwise outline, best-shaped ear first."""
    p = np.asarray(poly, float)
    idx = list(range(len(p)))
    tris = []

    def cross(a, b, c):
        return (b[0] - a[0]) * (c[1] - a[1]) - (b[1] - a[1]) * (c[0] - a[0])

    while len(idx) > 3:
        best, best_q = None, -1.0
        m = len(idx)
        for s in range(m):
            i0, i1, i2 = idx[s - 1], idx[s], idx[(s + 1) % m]
            a, b, c = p[i0], p[i1], p[i2]
            ar = cross(a, b, c)
            if ar <= 1e-13:
                continue
            if any(cross(a, b, p[j]) > 1e-12 and cross(b, c, p[j]) > 1e-12 and cross(c, a, p[j]) > 1e-12
                   for j in idx if j not in (i0, i1, i2)):
                continue
            q = ar / max(((a - b) ** 2).sum(), ((b - c) ** 2).sum(), ((c - a) ** 2).sum())
            if q > best_q:
                best, best_q = s, q
        if best is None:                      # only flat corners left: cut the flattest, so no gap is left
            best = min(range(m), key=lambda s: abs(cross(p[idx[s - 1]], p[idx[s]], p[idx[(s + 1) % m]])))
        tris.append((idx[best - 1], idx[best], idx[(best + 1) % m]))
        idx.pop(best)
    if len(idx) == 3:
        tris.append(tuple(idx))
    return tris


# --------------------------------------------------------------------------
# Meshes
# --------------------------------------------------------------------------
def shade(P, T, angle):
    """Give every triangle corner a normal: the mean, weighted by area and corner angle, of the
    faces round that point that lie within `angle` degrees of the corner's own face. Edges
    sharper than that stay hard. Returns points, normals and triangles, three points to a triangle."""
    P = np.asarray(P, float)
    T = np.asarray(T, int).reshape(-1, 3)
    _u, inv = np.unique(np.round(P / 1e-6).astype(np.int64), axis=0, return_inverse=True)
    V = inv.reshape(-1)[T]
    fn = np.cross(P[T[:, 1]] - P[T[:, 0]], P[T[:, 2]] - P[T[:, 0]])
    area = np.linalg.norm(fn, axis=1)
    keep = (area > 1e-13) & (V[:, 0] != V[:, 1]) & (V[:, 1] != V[:, 2]) & (V[:, 0] != V[:, 2])
    T, V, fn, area = T[keep], V[keep], fn[keep], area[keep]
    unit = fn / area[:, None]
    C = P[T]
    e1, e2 = C[:, [1, 2, 0]] - C, C[:, [2, 0, 1]] - C
    cosa = (e1 * e2).sum(2) / np.maximum(np.linalg.norm(e1, axis=2) * np.linalg.norm(e2, axis=2), 1e-18)
    w = np.arccos(np.clip(cosa, -1.0, 1.0)) * area[:, None]
    limit = math.cos(math.radians(angle)) - 1e-9
    N = np.zeros((len(T), 3, 3))
    flat = V.reshape(-1)
    order = np.argsort(flat, kind='stable')
    starts = np.flatnonzero(np.r_[True, flat[order][1:] != flat[order][:-1]])
    for s, e in zip(starts, np.r_[starts[1:], len(order)]):
        f, c = order[s:e] // 3, order[s:e] % 3
        u = unit[f]
        n = (((u @ u.T) >= limit) * w[f, c][None, :]) @ u
        N[f, c] = n / np.maximum(np.linalg.norm(n, axis=1, keepdims=True), 1e-18)
    return C.reshape(-1, 3), N.reshape(-1, 3), np.arange(len(T) * 3).reshape(-1, 3)


class Mesh:
    """Triangle soup with one normal per vertex (hard edges are duplicated vertices)."""

    def __init__(self):
        self.P, self.N, self.T, self.M, self.n = [], [], [], [], 0

    def add(self, P, T, mat, smooth=30.0):
        """Triangles over shared points, shaded smooth where they meet at less than `smooth` degrees."""
        P, N, T = shade(P, T, smooth)
        self.P.append(P)
        self.N.append(N)
        self.T.append(T + self.n)
        self.M.append(np.full(len(T), MAT_ORDER.index(mat)))
        self.n += len(P)

    def arrays(self):
        if not self.P:
            return np.zeros((0, 3)), np.zeros((0, 3)), np.zeros((0, 3), int), np.zeros(0, int)
        return np.vstack(self.P), np.vstack(self.N), np.vstack(self.T), np.concatenate(self.M)

    def welded(self, origin=(0.0, 0.0, 0.0)):
        """Points, normals, triangles and materials about `origin`, with vertices that share a
        position and a normal merged."""
        P, N, T, M = self.arrays()
        key = np.hstack([np.round(P / 1e-6), np.round(N / 2e-3)]).astype(np.int64)
        _u, first, inv = np.unique(key, axis=0, return_index=True, return_inverse=True)
        return P[first] - np.asarray(origin, float), N[first], inv.reshape(-1)[T], M

    def triangles(self):
        return sum(len(t) for t in self.T)

    def bounds(self):
        P = np.vstack(self.P)
        return P.min(0), P.max(0)


AXES = {'x': (0, 1, 2), 'y': (1, 0, 2), 'z': (2, 0, 1)}      # the axis, then where the outline's two numbers go


def place(poly, axis, at):
    """A 2D outline as a ring in the plane axis = at. Along x the outline is (y, z); along y, (x, z);
    along z, (x, y)."""
    poly = np.asarray(poly, float)
    k, i, j = AXES[axis]
    ring = np.zeros((len(poly), 3))
    ring[:, i], ring[:, j], ring[:, k] = poly[:, 0], poly[:, 1], at
    return ring


def ring_normal(ring):
    q = np.roll(ring, -1, axis=0)
    return np.array([((ring[:, 1] - q[:, 1]) * (ring[:, 2] + q[:, 2])).sum(),
                     ((ring[:, 2] - q[:, 2]) * (ring[:, 0] + q[:, 0])).sum(),
                     ((ring[:, 0] - q[:, 0]) * (ring[:, 1] + q[:, 1])).sum()])


def cap_triangles(ring):
    """Triangles filling a flat ring, anticlockwise about its normal."""
    n = ring_normal(ring)
    n /= np.linalg.norm(n)
    ref = np.eye(3)[int(np.argmin(np.abs(n)))]
    u = np.cross(ref, n)
    u /= np.linalg.norm(u)
    v = np.cross(n, u)
    return earclip(np.stack([ring @ u, ring @ v], 1))


def loft(mesh, rings, mat, caps=(True, True), smooth=30.0, inside=False, facing=None):
    """Skin a row of rings (each the same number of points) and close the ends. The surface faces
    outwards; `inside` turns it to face inwards, for a recess. A flat band between two rings in one
    plane has no outside, so it is given the way it looks as `facing`."""
    rings = [np.asarray(r, float) for r in rings]
    k = len(rings[0])
    P = np.vstack(rings)
    T = []
    for i in range(len(rings) - 1):
        a, b = i * k, (i + 1) * k
        for j in range(k):
            j2 = (j + 1) % k
            T += [(a + j, a + j2, b + j2), (a + j, b + j2, b + j)]
    if caps[0]:
        T += [(c, b, a) for a, b, c in cap_triangles(rings[0])]
    if caps[1]:
        base = (len(rings) - 1) * k
        T += [(base + a, base + b, base + c) for a, b, c in cap_triangles(rings[-1])]
    T = np.array(T, int)
    if facing is not None:
        sign = float(np.cross(P[T[:, 1]] - P[T[:, 0]], P[T[:, 2]] - P[T[:, 0]]).sum(0) @ np.asarray(facing, float))
    elif caps[0] and caps[1]:                 # closed: the enclosed volume says which way it faces
        sign = (P[T[:, 0]] * np.cross(P[T[:, 1]], P[T[:, 2]])).sum()
    else:                                     # open: an anticlockwise ring moving along its normal faces out
        sign = 1.0
        for r0, r1 in zip(rings[:-1], rings[1:]):
            step = r1.mean(0) - r0.mean(0)
            if np.linalg.norm(step) > 1e-9:
                sign = float(ring_normal(r0) @ step)
                break
    if (sign < 0.0) != inside:
        T = T[:, ::-1]
    mesh.add(P, T, mat, smooth)


def extrude(mesh, poly, axis, a0, a1, mat, bevel=0.0, steps=1, ends=(True, True), caps=(True, True), smooth=None):
    """An outline pulled along an axis from a0 to a1. With bevel, the rim of each end face is cut
    back: one step is a chamfer, more make a rounded edge."""
    poly = np.asarray(poly, float)
    lo, hi = min(a0, a1), max(a0, a1)
    rings = []
    turn = [(bevel * (1.0 - math.sin(math.radians(90.0 * t / steps))),
             bevel * (1.0 - math.cos(math.radians(90.0 * t / steps)))) for t in range(steps)]
    if bevel > 0.0 and ends[0]:
        rings += [place(inset(poly, d_in), axis, lo + depth) for d_in, depth in turn]
    rings += [place(poly, axis, lo + (bevel if bevel > 0.0 and ends[0] else 0.0)),
              place(poly, axis, hi - (bevel if bevel > 0.0 and ends[1] else 0.0))]
    if bevel > 0.0 and ends[1]:
        rings += [place(inset(poly, d_in), axis, hi - depth) for d_in, depth in reversed(turn)]
    loft(mesh, rings, mat, caps, (30.0 if steps == 1 else 50.0) if smooth is None else smooth)


def box(mesh, lo, hi, mat, bevel=0.0):
    """A block between two corners; with bevel, every edge is chamfered."""
    lo, hi = np.minimum(lo, hi), np.maximum(lo, hi)
    k = int(np.argmin(hi - lo))
    axis = 'xyz'[k]
    _k, i, j = AXES[axis]
    if bevel <= 0.0:
        extrude(mesh, rrect(lo[i], hi[i], lo[j], hi[j], 0.0, 1)[::2], axis, lo[k], hi[k], mat)
        return
    extrude(mesh, rrect(lo[i], hi[i], lo[j], hi[j], bevel, 1), axis, lo[k], hi[k], mat, bevel=bevel)


def frame_of(axis):
    ax = np.asarray(axis, float)
    ax = ax / np.linalg.norm(ax)
    ref = np.array([0.0, 0.0, 1.0]) if abs(ax[2]) < 0.9 else np.array([1.0, 0.0, 0.0])
    u = ref - (ref @ ax) * ax
    u /= np.linalg.norm(u)
    return ax, u, np.cross(ax, u)


def lathe(mesh, origin, axis, profile, n, mat, caps=(False, False), smooth=50.0, inside=False, phase=0.0):
    """Rings round an axis. profile is (distance along the axis, radius) from one end to the other;
    phase turns the first point of each ring round the axis (degrees)."""
    ax, u, v = frame_of(axis)
    th = math.radians(phase) + np.arange(n) * (2.0 * math.pi / n)
    circle = np.cos(th)[:, None] * u + np.sin(th)[:, None] * v
    rings = [np.asarray(origin, float) + d * ax + r * circle for d, r in profile]
    loft(mesh, rings, mat, caps, smooth, inside)


def tube(mesh, a, b, r, n, mat, caps=(True, True), r1=None):
    a, b = np.asarray(a, float), np.asarray(b, float)
    lathe(mesh, a, b - a, [(0.0, r), (float(np.linalg.norm(b - a)), r if r1 is None else r1)], n, mat, caps)


def stud(mesh, at, axis, r, h, n, mat):
    """A pin head, rivet or button standing h proud of the surface it is set on."""
    lathe(mesh, at, axis, [(-0.0005, r), (0.65 * h, r), (h, 0.78 * r)], n, mat, caps=(False, True))


def sweep(mesh, path, section, mat, caps=(True, True), smooth=40.0, scale=None):
    """Carry a section along a path drawn in the side view. path is (y, z) points; the section is
    (x, s) with s measured across the path, to its left. scale(i) may resize the section at point i."""
    path = np.asarray(path, float)
    section = np.asarray(section, float)
    rings = []
    for i in range(len(path)):
        d0 = path[i] - path[i - 1] if i > 0 else path[1] - path[0]
        d1 = path[i + 1] - path[i] if i < len(path) - 1 else path[-1] - path[-2]
        d0, d1 = d0 / np.linalg.norm(d0), d1 / np.linalg.norm(d1)
        t = d0 + d1
        t /= np.linalg.norm(t)
        nrm = np.array([-t[1], t[0]]) / max(float(t @ d0), 0.5)      # mitre: keeps the section's thickness
        sx, ss = scale(i) if scale else (1.0, 1.0)
        ring = np.zeros((len(section), 3))
        ring[:, 0] = section[:, 0] * sx
        ring[:, 1] = path[i, 0] + section[:, 1] * ss * nrm[0]
        ring[:, 2] = path[i, 1] + section[:, 1] * ss * nrm[1]
        rings.append(ring)
    loft(mesh, rings, mat, caps, smooth)


def patch(mesh, pts, facing, mat):
    """A flat face through 3D points, turned to look along `facing`."""
    pts = np.asarray(pts, float)
    T = np.array(cap_triangles(pts), int)
    if ring_normal(pts) @ np.asarray(facing, float) < 0.0:
        T = T[:, ::-1]
    mesh.add(pts, T, mat, 1.0)


def disc(mesh, at, axis, r, n, mat):
    """A flat round mark facing along `axis`."""
    ax, u, v = frame_of(axis)
    th = np.arange(n) * (2.0 * math.pi / n)
    patch(mesh, np.asarray(at, float) + r * (np.cos(th)[:, None] * u + np.sin(th)[:, None] * v), ax, mat)


def stripes(mesh, x, y0, pitch, count, width, z0, z1, lean, mat):
    """Slanted marks on a flat side at x (cocking grooves, vents), facing outwards."""
    for i in range(count):
        y = y0 + i * pitch
        patch(mesh, [(x, y, z0), (x, y + width, z0), (x, y + width + lean, z1), (x, y + lean, z1)],
              (math.copysign(1.0, x), 0.0, 0.0), mat)


def grip_loft(mesh, levels, mat, caps=(False, True), n=24):
    """A hand grip skinned from squared-off ovals lying flat. Each level is (z, half width, front y,
    back y, squareness), from the top down."""
    loft(mesh, [place(superellipse(a, 0.5 * (f - b), e, n, (0.0, 0.5 * (f + b))), 'z', z) for z, a, f, b, e in levels],
         mat, caps, 50.0)


def stock_rings(stations, e=3.5, n=24):
    """Rings of a butt stock: each station is (y, half width, top z, bottom z)."""
    return [place(superellipse(a, 0.5 * (t - b), e, n, (0.0, 0.5 * (t + b))), 'y', y) for y, a, t, b in stations]


def cartridge_case(mesh, profile, mat, n=12, head=None):
    """A spent case along +Y, parked beside the weapon: profile is (y, radius) from the base to the
    mouth, about the case's middle. With head = (y, material) the part behind that y is made of
    the other material."""
    profile = list(profile)
    lip = profile[-1]
    inner = [(lip[0], lip[1] - 0.0005), (lip[0] - 0.4 * (lip[0] - profile[0][0]), lip[1] - 0.0005)]
    if head is None:
        lathe(mesh, CASE_AT, (0.0, 1.0, 0.0), profile + inner, n, mat, caps=(True, True))
        return
    cut = [i for i, p in enumerate(profile) if p[0] <= head[0] + 1e-9][-1]
    lathe(mesh, CASE_AT, (0.0, 1.0, 0.0), profile[:cut + 1], n, head[1], caps=(True, False))
    lathe(mesh, CASE_AT, (0.0, 1.0, 0.0), profile[cut:] + inner, n, mat, caps=(False, True))


# --------------------------------------------------------------------------
# Arlberg P9: striker-fired 9 mm service pistol, polymer frame
# --------------------------------------------------------------------------
def build_pistol():
    BZ = 0.0815                                   # bore axis above the middle of the grip
    RAKE = math.tan(math.radians(17.0))           # the grip leans back this much as it goes down
    W = 0.0135                                    # half the slide's width
    frame, slide, mag, case = Mesh(), Mesh(), Mesh(), Mesh()

    # Slide: a faceted top, a narrower nose, the ejection port cut from the right and the top.
    def section(top, shoulder):
        return [(-W + 0.001, 0.0700), (W - 0.001, 0.0700), (W, 0.0710), (W, shoulder), (top, 0.0925),
                (-top, 0.0925), (-W, shoulder), (-W, 0.0710)]

    full, nose = section(0.0080, 0.0865), section(0.0052, 0.0838)
    port = [(-W + 0.001, 0.0700), (W - 0.001, 0.0700), (W, 0.0710), (W, 0.0805), (0.0010, 0.0805),
            (0.0010, 0.0925), (-0.0080, 0.0925), (-W, 0.0865), (-W, 0.0710)]
    loft(slide, [place(inset(full, 0.0012), 'y', -0.0340), place(full, 'y', -0.0328), place(full, 'y', 0.0440)],
         'steel_dark')
    loft(slide, [place(port, 'y', 0.0440), place(port, 'y', 0.0760)], 'steel_dark', caps=(False, False))
    loft(slide, [place(full, 'y', 0.0760), place(full, 'y', 0.1230), place(nose, 'y', 0.1300),
                 place(nose, 'y', 0.1578), place(inset(nose, 0.0012), 'y', 0.1590)], 'steel_dark')
    patch(slide, [(0.0013, 0.0445, 0.0808), (0.0132, 0.0445, 0.0808), (0.0132, 0.0755, 0.0808),
                  (0.0013, 0.0755, 0.0808)], (0, 0, 1), 'recess_black')
    patch(slide, [(0.0013, 0.0445, 0.0808), (0.0013, 0.0755, 0.0808), (0.0013, 0.0755, 0.0922),
                  (0.0013, 0.0445, 0.0922)], (1, 0, 0), 'recess_black')
    for side in (-1.0, 1.0):                      # six broad cocking grooves, leaning forward
        stripes(slide, side * (W + 0.0003), -0.0300, 0.0056, 6, 0.0026, 0.0718, 0.0858, 0.0048, 'recess_black')
    patch(slide, [(-0.0075, -0.0343, 0.0728), (0.0075, -0.0343, 0.0728), (0.0075, -0.0343, 0.0850),
                  (-0.0075, -0.0343, 0.0850)], (0, -1, 0), 'polymer')                  # striker cover plate
    disc(slide, (0.0, 0.1593, BZ), (0, 1, 0), 0.0078, 14, 'recess_black')             # the barrel's hole
    disc(slide, (0.0, 0.1594, 0.0738), (0, 1, 0), 0.0022, 8, 'recess_black')          # the spring's
    box(slide, (-0.0100, -0.0298, 0.0920), (0.0100, -0.0175, 0.0946), 'steel_dark', 0.0005)   # rear sight
    for side in (-1.0, 1.0):
        box(slide, (side * 0.0022, -0.0298, 0.0940), (side * 0.0100, -0.0190, 0.0970), 'steel_dark', 0.0005)
        disc(slide, (side * 0.0060, -0.0300, 0.0954), (0, -1, 0), 0.0008, 6, 'sight_white')
    extrude(slide, [(0.1440, 0.0920), (0.1550, 0.0920), (0.1510, 0.0970), (0.1440, 0.0970)], 'x', -0.0019, 0.0019,
            'steel_dark', bevel=0.0004)                                                # front sight
    disc(slide, (0.0, 0.1437, 0.0954), (0, -1, 0), 0.0012, 6, 'sight_white')

    # Frame: the block under the slide, then the grip skinned from squared-off ovals.
    block = [(-0.0355, 0.0700), (0.1550, 0.0700), (0.1550, 0.0570), (0.1510, 0.0525), (0.0920, 0.0525),
             (0.0860, 0.0580), (0.0420, 0.0580), (0.0350, 0.0500), (0.0300, 0.0420), (-0.0040, 0.0420),
             (-0.0160, 0.0470), (-0.0185, 0.0608), (-0.0360, 0.0640), (-0.0372, 0.0672)]
    block = fillet(block, [0.0] * 10 + [0.0040, 0.0090, 0.0022, 0.0020], 3)       # the tang curves over the hand
    extrude(frame, block, 'x', -0.0142, 0.0142, 'polymer', bevel=0.0016, smooth=40.0)
    foot = superellipse(0.0156, 0.0272, 3.2, 24, (0.0, -0.0100))
    grip_loft(frame, [(0.0560, 0.0134, 0.0370, -0.0150, 5.0), (0.0460, 0.0138, 0.0365, -0.0158, 4.0),
                      (0.0300, 0.0150, 0.0342, -0.0165, 3.2), (0.0100, 0.0152, 0.0293, -0.0228, 3.0),
                      (-0.0100, 0.0152, 0.0235, -0.0295, 3.0), (-0.0270, 0.0150, 0.0182, -0.0345, 3.0),
                      (-0.0330, 0.0156, 0.0172, -0.0372, 3.2)], 'polymer_rough', caps=(False, False))
    loft(frame, [place(foot, 'z', -0.0330), place(inset(foot, 0.0030), 'z', -0.0330)], 'polymer_rough',
         caps=(False, False), facing=(0, 0, -1))
    patch(frame, place(inset(foot, 0.0030), 'z', -0.0330), (0, 0, -1), 'recess_black')   # the magazine well

    guard = rrect(-0.0065, 0.0065, -0.0032, 0.0032, 0.0016, 1)
    sweep(frame, [(0.0890, 0.0560), (0.0895, 0.0400), (0.0875, 0.0320), (0.0820, 0.0272), (0.0500, 0.0258),
                  (0.0400, 0.0283), (0.0330, 0.0330)], guard, 'polymer')
    extrude(frame, [(0.0575, 0.0590), (0.0557, 0.0500), (0.0551, 0.0430), (0.0563, 0.0370), (0.0585, 0.0330),
                    (0.0557, 0.0318), (0.0517, 0.0360), (0.0501, 0.0430), (0.0505, 0.0500), (0.0520, 0.0590)],
            'x', -0.0035, 0.0035, 'polymer', bevel=0.0008, smooth=50.0)                 # trigger
    for y in (0.1030, 0.1160, 0.1290, 0.1420):                                          # accessory rail lugs
        box(frame, (-0.0105, y, 0.0495), (0.0105, y + 0.0078, 0.0530), 'polymer')
    extrude(frame, [(0.0360, 0.0630), (0.0600, 0.0630), (0.0660, 0.0655), (0.0660, 0.0685), (0.0360, 0.0685)],
            'x', -0.0156, -0.0140, 'steel_dark', bevel=0.0004)                          # slide stop, left side
    box(frame, (-0.0170, 0.0360, 0.0635), (-0.0150, 0.0460, 0.0680), 'steel_dark', 0.0004)
    stud(frame, (-0.0142, 0.0270, 0.0480), (-1, 0, 0), 0.0038, 0.0016, 8, 'polymer_rough')   # magazine release
    for side in (-1.0, 1.0):
        for y, z in ((0.0660, 0.0625), (-0.0120, 0.0600)):
            stud(frame, (side * 0.0142, y, z), (side, 0, 0), 0.0020, 0.0004, 8, 'steel_dark')
    lathe(frame, (0.0, 0.0, BZ), (0, 1, 0), [(0.0757, 0.0068), (0.1608, 0.0068), (0.1620, 0.0058), (0.1620, 0.0046)],
          14, 'steel_bright', caps=(True, False))                                       # barrel
    lathe(frame, (0.0, 0.0, BZ), (0, 1, 0), [(0.1620, 0.0046), (0.1560, 0.0046)], 14, 'recess_black',
          caps=(False, True), inside=True)
    extrude(frame, [(0.0016, 0.0810), (0.0123, 0.0810), (0.0123, 0.0858), (0.0072, 0.0913), (0.0016, 0.0913)],
            'y', 0.0445, 0.0757, 'steel_bright')                                        # chamber, seen in the port
    tube(frame, (0.0, 0.0700, 0.0738), (0.0, 0.1555, 0.0738), 0.0020, 8, 'steel_bright', caps=(False, True))

    # Magazine: a raked steel box, one round showing at the top, a plastic foot.
    def mag_y(z):
        return RAKE * z + 0.0020

    top = (0.0, mag_y(0.0660), 0.0660)
    loft(mag, [place(superellipse(a, 0.0172, 5.0, 16, (0.0, mag_y(z))), 'z', z)
               for z, a in ((-0.0335, 0.0112), (0.0580, 0.0112), (0.0660, 0.0078))], 'steel_dark', smooth=50.0)
    lathe(mag, (0.0, top[1], 0.0672), (0, 1, 0), [(-0.0120, 0.0049), (0.0060, 0.0049)], 8, 'brass', caps=(True, False))
    lathe(mag, (0.0, top[1], 0.0672), (0, 1, 0), [(0.0060, 0.0049), (0.0064, 0.0044), (0.0110, 0.0040),
                                                  (0.0145, 0.0026), (0.0158, 0.0008)], 8, 'copper', caps=(False, True))
    extrude(mag, superellipse(0.0158, 0.0296, 3.5, 24, (0.0, -0.0082)), 'z', -0.0415, -0.0335,
            'polymer', bevel=0.0015)

    cartridge_case(case, [(-0.00955, 0.0043), (-0.0090, 0.00495), (-0.0082, 0.00495), (-0.0080, 0.0043),
                          (-0.0072, 0.0043), (-0.0068, 0.00495), (0.00955, 0.00490)], 'brass', 10)

    slide_at = (0.0, 0.0440, BZ)                  # the breech face, on the bore
    return {
        'name': 'Arlberg P9',
        'objects': {'frame': (frame, (0.0, 0.0, 0.0)), 'slide': (slide, slide_at), 'magazine': (mag, top),
                    'case': (case, CASE_AT)},
        'empties': {'muzzle': (0.0, 0.1620, BZ), 'eject': (0.0100, 0.0600, 0.0865),
                    'slide_back': (slide_at[0], slide_at[1] - 0.0440, slide_at[2]),
                    'support': (-0.0220, 0.0140, -0.0040),
                    'sight_rear': (0.0, -0.0298, 0.0970), 'sight_front': (0.0, 0.1440, 0.0970)},
    }


# --------------------------------------------------------------------------
# Volkhov 762: pressed-steel 7.62 mm rifle, wooden furniture, curved 30-round magazine
# --------------------------------------------------------------------------
def build_rifle():
    BZ = 0.0850                                   # bore axis above the middle of the grip
    frame, slide, mag, case = Mesh(), Mesh(), Mesh(), Mesh()

    # Receiver: a folded steel box with one long pressed rib, and an arched cover on top that is cut
    # away on the right where the bolt carrier runs.
    extrude(frame, [(-0.0600, 0.0600), (-0.0480, 0.0450), (0.2000, 0.0450), (0.2000, 0.0970), (-0.0600, 0.0970)],
            'x', -0.0170, 0.0170, 'steel_grey', bevel=0.0022)
    arch = [(-0.0170, 0.0962), (0.0170, 0.0962), (0.0170, 0.1100), (0.0148, 0.1180), (0.0090, 0.1232),
            (0.0, 0.1250), (-0.0090, 0.1232), (-0.0148, 0.1180), (-0.0170, 0.1100)]
    cut = [(-0.0170, 0.0962), (0.0085, 0.0962), (0.0085, 0.1100), (0.0170, 0.1100), (0.0148, 0.1180),
           (0.0090, 0.1232), (0.0, 0.1250), (-0.0090, 0.1232), (-0.0148, 0.1180), (-0.0170, 0.1100)]
    loft(frame, [place(inset(arch, 0.0030), 'y', -0.0600), place(arch, 'y', -0.0560), place(arch, 'y', 0.0700)],
         'steel_grey', smooth=40.0)
    loft(frame, [place(cut, 'y', 0.0700), place(cut, 'y', 0.1920)], 'steel_grey', caps=(False, False), smooth=40.0)
    loft(frame, [place(arch, 'y', 0.1920), place(arch, 'y', 0.1995)], 'steel_grey', smooth=40.0)
    patch(frame, [(0.0088, 0.0705, 0.0972), (0.0088, 0.1915, 0.0972), (0.0088, 0.1915, 0.1098),
                  (0.0088, 0.0705, 0.1098)], (1, 0, 0), 'recess_black')
    for x in (-0.0070, 0.0070):                   # two ribs along the cover
        extrude(frame, [(x - 0.0022, 0.1236), (x + 0.0022, 0.1236), (x + 0.0012, 0.1258), (x - 0.0012, 0.1258)],
                'y', -0.0400, 0.1700, 'steel_grey', bevel=0.0008)
    box(frame, (-0.0040, -0.0625, 0.1020), (0.0040, -0.0560, 0.1100), 'steel_dark', 0.0006)   # cover catch
    for side in (-1.0, 1.0):
        extrude(frame, rrect(0.1050, 0.1900, 0.0530, 0.0610, 0.0035, 2), 'x', side * 0.0168, side * 0.0182,
                'steel_grey', bevel=0.0010, ends=(side < 0, side > 0))
        for y, z in ((0.1780, 0.0870), (0.1920, 0.0870), (0.1920, 0.0690), (-0.0400, 0.0880), (-0.0520, 0.0720),
                     (0.0500, 0.0600), (0.0780, 0.0585)):
            stud(frame, (side * 0.0170, y, z), (side, 0, 0), 0.0026, 0.0008, 6, 'steel_dark')
    stud(frame, (0.0170, 0.0280, 0.0760), (1, 0, 0), 0.0060, 0.0022, 10, 'steel_dark')          # selector
    extrude(frame, [(0.0260, 0.0725), (0.0740, 0.0750), (0.0760, 0.0775), (0.0740, 0.0800), (0.0260, 0.0795)],
            'x', 0.0168, 0.0186, 'steel_dark', bevel=0.0004, ends=(False, True))
    box(frame, (0.0186, 0.0690, 0.0745), (0.0215, 0.0760, 0.0805), 'steel_dark', 0.0005)

    # Bolt carrier and cocking handle: the part that cycles.
    box(slide, (0.0090, 0.0720, 0.0977), (0.0163, 0.1900, 0.1096), 'steel_bright', 0.0008)
    lathe(slide, (0.0163, 0.1720, 0.1046), (1, 0, 0), [(-0.0010, 0.0042), (0.0170, 0.0042), (0.0190, 0.0062),
                                                       (0.0290, 0.0062), (0.0305, 0.0048)], 10, 'steel_bright',
          caps=(False, True))

    # Barrel group: sight block, gas tube and block, eight-sided muzzle brake, front sight.
    extrude(frame, [(0.1980, 0.0730), (0.2640, 0.0730), (0.2640, 0.1060), (0.2480, 0.1160), (0.1980, 0.1160)],
            'x', -0.0135, 0.0135, 'steel_dark', bevel=0.0015)
    box(frame, (-0.0045, 0.2060, 0.1155), (0.0045, 0.2470, 0.1190), 'steel_dark', 0.0005)       # sight leaf
    box(frame, (-0.0060, 0.2300, 0.1150), (0.0060, 0.2370, 0.1205), 'steel_dark', 0.0005)       # its slider
    box(frame, (-0.0075, 0.2040, 0.1155), (0.0075, 0.2075, 0.1225), 'steel_dark', 0.0004)
    for side in (-1.0, 1.0):
        box(frame, (side * 0.0015, 0.2040, 0.1220), (side * 0.0075, 0.2075, 0.1265), 'steel_dark', 0.0004)
    lathe(frame, (0.0, 0.0, BZ), (0, 1, 0), [(0.2000, 0.0105), (0.3960, 0.0105), (0.3960, 0.0090), (0.5340, 0.0082),
                                             (0.5600, 0.0082)], 14, 'steel_dark')
    tube(frame, (0.0, 0.2500, 0.1085), (0.0, 0.4020, 0.1085), 0.0080, 12, 'steel_dark', caps=(True, False))
    extrude(frame, [(0.3960, 0.0740), (0.4300, 0.0740), (0.4300, 0.0980), (0.4160, 0.1180), (0.3960, 0.1180)],
            'x', -0.0110, 0.0110, 'steel_dark', bevel=0.0015)
    lathe(frame, (0.0, 0.0, BZ), (0, 1, 0), [(0.5560, 0.0082), (0.5560, 0.0120), (0.5590, 0.0132), (0.5860, 0.0132),
                                             (0.5900, 0.0112), (0.5900, 0.0046)], 8, 'steel_dark', smooth=20.0,
          phase=22.5)
    lathe(frame, (0.0, 0.0, BZ), (0, 1, 0), [(0.5900, 0.0046), (0.5760, 0.0046)], 8, 'recess_black',
          caps=(False, True), inside=True, phase=22.5)
    for side in (-1.0, 1.0):                      # two ports a side in the brake's flats
        for y in (0.5640, 0.5750):
            patch(frame, [(side * 0.0125, y, BZ - 0.0032), (side * 0.0125, y + 0.0070, BZ - 0.0032),
                          (side * 0.0125, y + 0.0070, BZ + 0.0032), (side * 0.0125, y, BZ + 0.0032)],
                  (side, 0, 0), 'recess_black')
    box(frame, (-0.0095, 0.5300, 0.0740), (0.0095, 0.5560, 0.0990), 'steel_dark', 0.0012)       # front sight
    for side in (-1.0, 1.0):
        extrude(frame, [(0.5320, 0.0985), (0.5540, 0.0985), (0.5510, 0.1300), (0.5350, 0.1300)], 'x',
                side * 0.0060, side * 0.0082, 'steel_dark', bevel=0.0005)
    tube(frame, (0.0, 0.5430, 0.0985), (0.0, 0.5430, 0.1265), 0.0012, 6, 'steel_dark', caps=(False, True))
    lathe(frame, (0.0, 0.0, 0.0705), (0, 1, 0), [(0.3780, 0.0026), (0.5460, 0.0026), (0.5460, 0.0036),
                                                 (0.5520, 0.0036)], 6, 'steel_dark', caps=(False, True))   # rod

    # Wood: handguards with slanted vents, a wedge of a stock with a rubber pad, the grip.
    def lower(w, zb):
        return [(-w, 0.0890), (-w, 0.0680), (-0.80 * w, 0.0570), (-0.45 * w, zb), (0.45 * w, zb),
                (0.80 * w, 0.0570), (w, 0.0680), (w, 0.0890)]

    loft(frame, [place(inset(lower(0.0200, 0.0520), 0.0020), 'y', 0.2050), place(lower(0.0200, 0.0520), 'y', 0.2075),
                 place(lower(0.0200, 0.0505), 'y', 0.3000), place(lower(0.0180, 0.0535), 'y', 0.3700)],
         'wood', smooth=50.0)
    upper = [(-0.0165, 0.0895), (0.0165, 0.0895), (0.0165, 0.1040), (0.0120, 0.1150), (0.0, 0.1195),
             (-0.0120, 0.1150), (-0.0165, 0.1040)]
    extrude(frame, upper, 'y', 0.2660, 0.3700, 'wood', bevel=0.0015, ends=(True, False), smooth=50.0)
    extrude(frame, inset(lower(0.0180, 0.0535), -0.0013), 'y', 0.3700, 0.3780, 'steel_dark', bevel=0.0008)
    extrude(frame, inset(upper, -0.0011), 'y', 0.3700, 0.3760, 'steel_dark', bevel=0.0008)
    for side in (-1.0, 1.0):
        stripes(frame, side * 0.0203, 0.2260, 0.0220, 3, 0.0120, 0.0745, 0.0850, 0.0060, 'recess_black')
    stock = [(-0.0560, 0.0150, 0.0950, 0.0600), (-0.0700, 0.0160, 0.0945, 0.0560), (-0.1300, 0.0180, 0.0920, 0.0330),
             (-0.2200, 0.0200, 0.0860, -0.0100), (-0.2760, 0.0205, 0.0810, -0.0340)]
    loft(frame, stock_rings(stock), 'wood', smooth=50.0)
    pad = stock_rings([(-0.2760, 0.0209, 0.0814, -0.0344), (-0.2850, 0.0209, 0.0814, -0.0344),
                       (-0.2880, 0.0180, 0.0785, -0.0315)])
    loft(frame, pad, 'rubber', smooth=50.0)
    sweep(frame, [(-0.2330, -0.0150), (-0.2360, -0.0285), (-0.2500, -0.0310), (-0.2540, -0.0230)],
          rrect(-0.0012, 0.0012, -0.0012, 0.0012, 0.0, 1)[::2], 'steel_dark')                    # sling loop
    grip_loft(frame, [(0.0480, 0.0135, 0.0360, -0.0110, 4.0), (0.0400, 0.0142, 0.0345, -0.0125, 3.2),
                      (0.0200, 0.0148, 0.0290, -0.0185, 3.0), (0.0000, 0.0150, 0.0240, -0.0240, 3.0),
                      (-0.0250, 0.0150, 0.0170, -0.0310, 3.0), (-0.0480, 0.0154, 0.0108, -0.0380, 3.0)], 'wood')

    # Trigger, its guard and the magazine catch.
    sweep(frame, [(0.0330, 0.0460), (0.0360, 0.0300), (0.0420, 0.0200), (0.0520, 0.0165), (0.0800, 0.0165),
                  (0.0900, 0.0220), (0.0935, 0.0460)], rrect(-0.0070, 0.0070, -0.0013, 0.0013, 0.0005, 1), 'steel_grey')
    extrude(frame, [(0.0560, 0.0470), (0.0600, 0.0470), (0.0590, 0.0380), (0.0580, 0.0310), (0.0600, 0.0240),
                    (0.0575, 0.0228), (0.0545, 0.0300), (0.0540, 0.0380)], 'x', -0.0030, 0.0030, 'steel_dark',
            bevel=0.0007, smooth=50.0)
    extrude(frame, [(0.0935, 0.0455), (0.0990, 0.0455), (0.1010, 0.0300), (0.0985, 0.0220), (0.0950, 0.0230)],
            'x', -0.0065, 0.0065, 'steel_dark', bevel=0.0006)

    # Magazine: a curved pressed-steel box with one raised panel a side and a flanged floor plate.
    R, A0, A1 = 0.300, 6.0, 51.0
    top = np.array([0.1320, 0.0700])
    centre = top + R * np.array([math.cos(math.radians(A0)), math.sin(math.radians(A0))])

    def along(deg):
        return centre - R * np.array([math.cos(math.radians(deg)), math.sin(math.radians(deg))])

    body = rrect(-0.0130, 0.0130, -0.0330, 0.0330, 0.0050, 2)
    sweep(mag, [along(a) for a in np.linspace(A0, A1, 10)], body, 'steel_dark',
          scale=lambda i: (0.74, 1.0) if i == 0 else (1.0, 1.0))
    sweep(mag, [along(A1 - 0.55), along(A1 + 0.55)], rrect(-0.0143, 0.0143, -0.0348, 0.0348, 0.0050, 2), 'steel_dark')
    for side in (-1.0, 1.0):
        sweep(mag, [along(a) for a in np.linspace(15.0, 46.0, 7)],
              [(side * 0.0127, -0.0125), (side * 0.0142, -0.0105), (side * 0.0142, 0.0105), (side * 0.0127, 0.0125)],
              'steel_dark')
    lathe(mag, (0.0, 0.0, 0.0712), (0, 1, 0), [(0.1050, 0.0056), (0.1360, 0.0050), (0.1385, 0.0043),
                                               (0.1440, 0.0043)], 8, 'case_steel', caps=(True, False))
    lathe(mag, (0.0, 0.0, 0.0712), (0, 1, 0), [(0.1440, 0.0039), (0.1520, 0.0036), (0.1580, 0.0024),
                                               (0.1610, 0.0008)], 8, 'copper', caps=(False, True))

    cartridge_case(case, [(-0.01935, 0.0048), (-0.0188, 0.00567), (-0.0178, 0.00567), (-0.0176, 0.0048),
                          (-0.0166, 0.0048), (-0.0160, 0.00567), (0.0112, 0.0050), (0.0140, 0.0043),
                          (0.01935, 0.0043)], 'case_steel', 10)

    slide_at = (0.0, 0.1900, BZ)                  # the front of the carrier, on the bore
    return {
        'name': 'Volkhov 762',
        'objects': {'frame': (frame, (0.0, 0.0, 0.0)), 'slide': (slide, slide_at),
                    'magazine': (mag, (0.0, float(top[0]), float(top[1]))), 'case': (case, CASE_AT)},
        'empties': {'muzzle': (0.0, 0.5900, BZ), 'eject': (0.0166, 0.1500, 0.1046),
                    'slide_back': (slide_at[0], slide_at[1] - 0.0950, slide_at[2]),
                    'support': (0.0, 0.2880, 0.0700),
                    'sight_rear': (0.0, 0.2040, 0.1265), 'sight_front': (0.0, 0.5430, 0.1265),
                    'stock': (0.0, -0.2880, 0.0235)},
    }


# --------------------------------------------------------------------------
# Corvara S12: semi-automatic 12-bore, tube magazine, pistol-grip stock, ring sights
# --------------------------------------------------------------------------
def build_shotgun():
    BZ, TZ = 0.0880, 0.0610                       # bore and magazine tube above the middle of the grip
    frame, slide, case = Mesh(), Mesh(), Mesh()

    # Receiver: a round-shouldered alloy block, sloped at the back, with the ejection port a window
    # in the right wall and the loading port underneath.
    def section(top):
        return rrect(-0.0165, 0.0165, 0.0450, top, 0.0060, 3)

    window = list(section(0.1090))                # four points to a corner, so the right wall starts at 4
    window[4:4] = [(0.0165, 0.0790), (0.0090, 0.0790), (0.0090, 0.0990), (0.0165, 0.0990)]
    loft(frame, [place(inset(section(0.0940), 0.0015), 'y', -0.0400), place(section(0.0940), 'y', -0.0385),
                 place(section(0.1090), 'y', -0.0100), place(section(0.1090), 'y', 0.1500)], 'alloy_black', smooth=50.0)
    loft(frame, [place(window, 'y', 0.1500), place(window, 'y', 0.2350)], 'alloy_black', caps=(False, False),
         smooth=50.0)
    loft(frame, [place(section(0.1090), 'y', 0.2350), place(section(0.1090), 'y', 0.2385),
                 place(inset(section(0.1090), 0.0015), 'y', 0.2400)], 'alloy_black', smooth=50.0)
    patch(frame, [(0.0093, 0.1505, 0.0793), (0.0093, 0.2345, 0.0793), (0.0093, 0.2345, 0.0987),
                  (0.0093, 0.1505, 0.0987)], (1, 0, 0), 'recess_black')
    patch(frame, [(-0.0105, 0.1000, 0.0447), (0.0105, 0.1000, 0.0447), (0.0105, 0.1850, 0.0447),
                  (-0.0105, 0.1850, 0.0447)], (0, 0, -1), 'recess_black')                       # loading port
    patch(frame, [(-0.0088, 0.1060, 0.0444), (0.0088, 0.1060, 0.0444), (0.0088, 0.1760, 0.0444),
                  (-0.0088, 0.1760, 0.0444)], (0, 0, -1), 'steel_bright')                       # shell lifter
    stud(frame, (0.0165, 0.1180, 0.0660), (1, 0, 0), 0.0042, 0.0015, 8, 'steel_dark')           # bolt release

    # Bolt and its handle: the part that cycles.
    box(slide, (0.0096, 0.1510, 0.0796), (0.0150, 0.2340, 0.0984), 'steel_bright', 0.0008)
    lathe(slide, (0.0150, 0.2260, BZ + 0.0010), (1, 0, 0), [(-0.0010, 0.0040), (0.0090, 0.0040), (0.0110, 0.0058),
                                                            (0.0230, 0.0058), (0.0245, 0.0044)], 10, 'steel_bright',
          caps=(False, True))

    # Barrel over the magazine tube, a clamp joining them near the front, the fore-end round both.
    lathe(frame, (0.0, 0.0, BZ), (0, 1, 0), [(0.2360, 0.0128), (0.4000, 0.0120), (0.7020, 0.0112), (0.7050, 0.0104),
                                             (0.7050, 0.0093)], 16, 'steel_dark')
    lathe(frame, (0.0, 0.0, BZ), (0, 1, 0), [(0.7050, 0.0093), (0.6900, 0.0093)], 16, 'recess_black',
          caps=(False, True), inside=True)
    lathe(frame, (0.0, 0.0, TZ), (0, 1, 0), [(0.2360, 0.0128), (0.6100, 0.0128), (0.6100, 0.0143), (0.6320, 0.0143),
                                             (0.6370, 0.0122)], 14, 'steel_dark', caps=(False, True))
    extrude(frame, rrect(-0.0150, 0.0150, 0.0460, 0.1020, 0.0130, 3), 'y', 0.5560, 0.5680, 'steel_dark', bevel=0.0010)
    stud(frame, (-0.0150, 0.5620, 0.0740), (-1, 0, 0), 0.0040, 0.0060, 8, 'steel_dark')         # sling stud
    fore = np.array([(-0.0215, 0.0920), (-0.0215, 0.0580), (-0.0170, 0.0450), (-0.0090, 0.0395), (0.0090, 0.0395),
                     (0.0170, 0.0450), (0.0215, 0.0580), (0.0215, 0.0920), (0.0185, 0.0950), (-0.0185, 0.0950)])
    nose = (fore - (0.0, 0.0660)) * 0.90 + (0.0, 0.0660)
    loft(frame, [place(inset(fore, 0.0020), 'y', 0.2420), place(fore, 'y', 0.2445), place(fore, 'y', 0.4300),
                 place(nose, 'y', 0.4920), place(inset(nose, 0.0030), 'y', 0.5000)], 'polymer', smooth=50.0)
    for side in (-1.0, 1.0):                      # three long finger grooves a side
        for z in (0.0640, 0.0725, 0.0810):
            patch(frame, [(side * 0.0218, 0.2650, z), (side * 0.0218, 0.4150, z), (side * 0.0218, 0.4150, z + 0.0035),
                          (side * 0.0218, 0.2650, z + 0.0035)], (side, 0, 0), 'recess_black')

    # Trigger group, grip and stock: one family of plastic mouldings.
    sweep(frame, [(0.0380, 0.0460), (0.0400, 0.0300), (0.0450, 0.0200), (0.0550, 0.0150), (0.0850, 0.0150),
                  (0.0950, 0.0220), (0.0980, 0.0460)], rrect(-0.0070, 0.0070, -0.0025, 0.0025, 0.0012, 1), 'polymer')
    extrude(frame, [(0.0580, 0.0470), (0.0625, 0.0470), (0.0610, 0.0380), (0.0600, 0.0300), (0.0622, 0.0230),
                    (0.0596, 0.0216), (0.0565, 0.0290), (0.0560, 0.0380)], 'x', -0.0032, 0.0032, 'steel_dark',
            bevel=0.0007, smooth=50.0)
    tube(frame, (-0.0092, 0.0930, 0.0360), (0.0092, 0.0930, 0.0360), 0.0032, 8, 'steel_dark')   # cross-bolt safety
    grip_loft(frame, [(0.0480, 0.0138, 0.0400, -0.0100, 4.0), (0.0380, 0.0146, 0.0375, -0.0120, 3.2),
                      (0.0200, 0.0152, 0.0315, -0.0180, 3.0), (0.0000, 0.0155, 0.0245, -0.0245, 3.0),
                      (-0.0250, 0.0155, 0.0165, -0.0325, 3.0), (-0.0500, 0.0160, 0.0085, -0.0410, 3.0)],
              'polymer_rough')
    stock = [(-0.0380, 0.0155, 0.0935, 0.0500), (-0.0600, 0.0160, 0.0935, 0.0500), (-0.1100, 0.0170, 0.0920, 0.0380),
             (-0.1950, 0.0190, 0.0870, -0.0050), (-0.2700, 0.0200, 0.0815, -0.0360)]
    loft(frame, stock_rings(stock), 'polymer', smooth=50.0)
    loft(frame, stock_rings([(-0.2700, 0.0204, 0.0819, -0.0364), (-0.2850, 0.0204, 0.0819, -0.0364),
                             (-0.2900, 0.0170, 0.0780, -0.0325)]), 'rubber', smooth=50.0)
    for side in (-1.0, 1.0):                      # sling slot
        patch(frame, [(side * 0.0199, -0.2420, 0.0200), (side * 0.0199, -0.2300, 0.0200),
                      (side * 0.0199, -0.2300, 0.0450), (side * 0.0199, -0.2420, 0.0450)], (side, 0, 0), 'recess_black')

    # Sights: a ring at the back between two guards, a guarded blade on the barrel.
    box(frame, (-0.0080, -0.0050, 0.1085), (0.0080, 0.0600, 0.1125), 'steel_dark', 0.0008)
    lathe(frame, (0.0, 0.0100, 0.1240), (0, 1, 0), [(-0.0016, 0.0046), (-0.0016, 0.0075), (0.0016, 0.0075),
                                                    (0.0016, 0.0046), (-0.0016, 0.0046)], 12, 'steel_dark')
    box(frame, (-0.0030, 0.0084, 0.1120), (0.0030, 0.0116, 0.1172), 'steel_dark')
    for side in (-1.0, 1.0):
        extrude(frame, [(0.0000, 0.1120), (0.0200, 0.1120), (0.0170, 0.1330), (0.0030, 0.1330)], 'x',
                side * 0.0100, side * 0.0120, 'steel_dark', bevel=0.0005)
        extrude(frame, [(0.6740, 0.1035), (0.6960, 0.1035), (0.6930, 0.1290), (0.6770, 0.1290)], 'x',
                side * 0.0065, side * 0.0082, 'steel_dark', bevel=0.0005)
    box(frame, (-0.0082, 0.6720, 0.0960), (0.0082, 0.6980, 0.1040), 'steel_dark', 0.0008)
    extrude(frame, [(0.6760, 0.1035), (0.6940, 0.1035), (0.6900, 0.1240), (0.6760, 0.1240)], 'x', -0.0013, 0.0013,
            'steel_dark', bevel=0.0004)
    disc(frame, (0.0, 0.6757, 0.1215), (0, -1, 0), 0.0011, 6, 'sight_white')

    cartridge_case(case, [(-0.0300, 0.0104), (-0.0296, 0.0112), (-0.0282, 0.0112), (-0.0282, 0.0102),
                          (-0.0140, 0.0102), (0.0300, 0.0100)], 'hull_red', 12, head=(-0.0140, 'brass'))

    slide_at = (0.0, 0.2350, BZ)                  # the bolt face, on the bore
    return {
        'name': 'Corvara S12',
        'objects': {'frame': (frame, (0.0, 0.0, 0.0)), 'slide': (slide, slide_at), 'case': (case, CASE_AT)},
        'empties': {'muzzle': (0.0, 0.7050, BZ), 'eject': (0.0165, 0.1925, 0.0890),
                    'slide_back': (slide_at[0], slide_at[1] - 0.0700, slide_at[2]),
                    'support': (0.0, 0.3700, 0.0650),
                    'sight_rear': (0.0, 0.0100, 0.1240), 'sight_front': (0.0, 0.6760, 0.1240),
                    'stock': (0.0, -0.2900, 0.0228), 'port': (0.0, 0.1425, 0.0450)},
    }


WEAPONS = {'pistol': build_pistol, 'rifle': build_rifle, 'shotgun': build_shotgun}


# --------------------------------------------------------------------------
# Blender side
# --------------------------------------------------------------------------
def make_material(name):
    """Plain Principled material: flat colour, no textures."""
    col, metallic, rough = MATERIALS[name]
    mat = bpy.data.materials.get(name) or bpy.data.materials.new(name)
    if mat.node_tree is None:                 # before Blender 5 a new material starts without nodes
        mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()
    out = nt.nodes.new('ShaderNodeOutputMaterial')
    bsdf = nt.nodes.new('ShaderNodeBsdfPrincipled')
    bsdf.location = (-300.0, 0.0)
    nt.links.new(bsdf.outputs['BSDF'], out.inputs['Surface'])
    bsdf.inputs['Base Color'].default_value = (col[0], col[1], col[2], 1.0)
    bsdf.inputs['Metallic'].default_value = metallic
    bsdf.inputs['Roughness'].default_value = rough
    mat.diffuse_color = (col[0], col[1], col[2], 1.0)
    mat.metallic, mat.roughness = metallic, rough
    mat.use_backface_culling = True
    return mat


def make_mesh(name, mesh, origin):
    P, N, T, M = mesh.welded(origin)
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


def build_scene(key, clear=True):
    """Build one weapon in the current scene. With clear, everything else in the file goes first."""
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
    model = WEAPONS[key]()
    objects = {}
    for name, (mesh, origin) in model['objects'].items():
        ob = bpy.data.objects.new(name, make_mesh(name, mesh, origin))
        ob.location = origin
        scene.collection.objects.link(ob)
        objects[name] = ob
    for name, at in model['empties'].items():
        ob = bpy.data.objects.new(name, None)
        ob.empty_display_type = 'PLAIN_AXES'
        ob.empty_display_size = 0.02
        ob.location = at
        scene.collection.objects.link(ob)
        objects[name] = ob
    return model, objects


def forget_folders():
    """A .blend keeps the folder its file browsers last showed, which starts out as the home folder
    of whoever runs this. The file goes into a public repository, so blank them before saving."""
    for screen in bpy.data.screens:
        for area in screen.areas:
            for space in area.spaces:
                if space.type == 'FILE_BROWSER' and space.params is not None:
                    space.params.directory = b''


def write(key, out_dir):
    model, _objects = build_scene(key)
    folder = os.path.join(out_dir, key)
    os.makedirs(os.path.join(folder, 'source'), exist_ok=True)
    open(os.path.join(folder, 'source', '.gdignore'), 'a').close()      # keeps Godot out of the Blender file
    blend = os.path.join(folder, 'source', key + '.blend')
    forget_folders()
    bpy.ops.wm.save_as_mainfile(filepath=blend)
    if os.path.exists(blend + '1'):
        os.remove(blend + '1')
    # +Y up: the muzzle ends up pointing along -Z, the shooter's right stays +X
    bpy.ops.export_scene.gltf(filepath=os.path.join(folder, key + '.glb'), export_format='GLB', export_yup=True,
                              export_apply=True, export_cameras=False, export_lights=False)
    report(key, model)


def report(key, model):
    lo = np.min([m.bounds()[0] for n, (m, _o) in model['objects'].items() if n != 'case'], axis=0)
    hi = np.max([m.bounds()[1] for n, (m, _o) in model['objects'].items() if n != 'case'], axis=0)
    print('%s (%s): %d triangles; length %.3f, height %.3f, width %.3f' % (
        key, model['name'], sum(m.triangles() for m, _o in model['objects'].values()),
        hi[1] - lo[1], hi[2] - lo[2], hi[0] - lo[0]))
    for name, (mesh, origin) in model['objects'].items():
        print('  %-11s %5d triangles, origin (%.4f, %.4f, %.4f)' % ((name, mesh.triangles()) + tuple(origin)))


def render(key, out_dir, size=(1280, 720), samples=16, only=None):
    """Check pictures: both sides, above, the front and rear quarters, over the shoulder as the player
    sees it, and the spent case close up. Cycles on the processor, with the ground, sky and sun the
    vehicle checks use. Nothing here is saved with the model."""
    import importlib
    import types

    sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
    checks = importlib.import_module('render_checks')
    model, objects = build_scene(key)
    points = np.vstack([m.arrays()[0] for n, (m, _o) in model['objects'].items() if n != 'case'])
    lo, hi = points.min(0), points.max(0)
    mid = 0.5 * (lo + hi)
    span = float(max(hi[1] - lo[1], (hi[2] - lo[2]) * size[0] / size[1]))

    def quarter(towards, lens=85.0, margin=1.10):
        """Where a camera looking at the middle from that side has to stand to see every point."""
        w = np.asarray(towards, float) / np.linalg.norm(towards)
        u = np.cross((0.0, 0.0, 1.0), w)
        u /= np.linalg.norm(u)
        v = np.cross(w, u)
        q = points - mid
        reach = 18.0 / lens                           # half the 36 mm film, over the lens
        need = np.maximum(np.abs(q @ u) / reach, np.abs(q @ v) / (reach * size[1] / size[0]))
        return tuple(mid + float((q @ w + margin * need).max()) * w)

    scene = bpy.context.scene
    cam, sun = checks.rig(scene, types.SimpleNamespace(make_material=lambda _name: make_material('polymer')))
    bpy.data.objects['check_ground'].location.z = lo[2] - 0.35
    views = {
        'right': ('ORTHO', (3.0, mid[1], mid[2]), tuple(mid), span * 1.10, (-0.60, 0.25, -0.75)),
        'left': ('ORTHO', (-3.0, mid[1], mid[2]), tuple(mid), span * 1.10, (0.60, 0.25, -0.75)),
        'top': ('TOP', (0.0, mid[1], 3.0), tuple(mid), span * 1.10, (-0.30, -0.30, -0.90)),
        'front34': ('PERSP', quarter((1.05, 1.75, 0.85)), tuple(mid), 85.0, (-0.45, -0.55, -0.70)),
        'rear34': ('PERSP', quarter((-1.05, -1.75, 0.85)), tuple(mid), 85.0, (0.50, 0.50, -0.70)),
        'shoulder': ('PERSP', (0.20, lo[1] - 0.45, hi[2] + 0.18), (0.0, mid[1], mid[2] + 0.02), 50.0,
                     (-0.35, 0.55, -0.75)),
        'case': ('PERSP', tuple(np.array(CASE_AT) + (0.11, 0.13, 0.07)), CASE_AT, 85.0, (-0.45, -0.55, -0.70)),
    }
    os.makedirs(out_dir, exist_ok=True)
    for name, view in views.items():
        if only and name not in only:
            continue
        objects['case'].hide_render = name != 'case'
        checks.VIEWS['weapon'] = view
        path = os.path.join(os.path.abspath(out_dir), '%s_%s.png' % (key, name))
        checks.shoot(scene, cam, sun, 'weapon', path, size, samples)
        print(path)
    checks.VIEWS.pop('weapon', None)


def main(argv):
    keys = [argv[argv.index('--only') + 1]] if '--only' in argv else list(WEAPONS)
    if '--out' in argv:
        for key in keys:
            write(key, argv[argv.index('--out') + 1])
    if '--renders' in argv:
        for key in keys:
            render(key, argv[argv.index('--renders') + 1])


if bpy is not None and __name__ == '__main__':
    main(sys.argv[sys.argv.index('--') + 1:] if '--' in sys.argv else [])
