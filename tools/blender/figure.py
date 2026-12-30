"""The pilot: rebuilds the player's on-foot figure from an empty Blender scene.

The pilot is an invented character for this project and a stand-in for the lead
until a face and a name are decided: an adult of medium build, 1.80 m tall in
boots, in a flight-style jacket, dark trousers, boots and thin gloves. Nothing
here is traced, scanned or copied from a real person or from any game; every
curve below is a number chosen for this design.

Run it in Blender 5.x (it needs only bpy and the numpy Blender ships with):

    blender --background --python figure.py -- --glb pilot.glb --blend pilot.blend

Add --renders <folder> for check pictures of the rest pose and of a few test
poses (--only rest,aim picks some of them). Everything above the "Blender side"
marker is plain numpy and can be imported without Blender for checks.

How the figure is made: every part is a closed tube, a stack of outlines joined
ring to ring. The parts overlap the way clothes do (sleeves run into the jacket,
trouser legs run up under its hem, boots sit inside the trouser ends, the hands
plug into the cuffs), so the shoulders, hips, wrists and ankles are hidden ball
joints that cannot tear, and only the elbows, knees, waist and neck bend the
surface itself. The skin weights are worked out from where each vertex sits
along its limb, never by Blender's automatic weighting.

The game poses the skeleton in code. It relies on the bone names and parents,
on the rest pose (an A-pose, elbows and knees straight) and on three markers:
`palm_l` and `palm_r`, where a held bar passes through each closed hand, and
`eye`, between the eyes. Each palm marker looks along the hand from wrist to
knuckles, with its up axis towards the thumb, which is the way the bar runs.

Axes (Blender): the figure faces +Y, up is +Z, its right-hand side is +X, so
LEFT is -X. It stands on the ground over the origin. Metres.
"""

import math
import os
import sys

import numpy as np

try:  # Blender is optional: the geometry core runs without it
    import bpy
    from mathutils import Matrix
except ImportError:  # pragma: no cover
    bpy = None

# --------------------------------------------------------------------------
# Contract numbers (the game's posing code uses these through the skeleton)
# --------------------------------------------------------------------------
R2 = math.sqrt(0.5)
SHOULDER_X, SHOULDER_Z = 0.185, 1.44    # shoulder joint
UPPER_ARM, FOREARM, HAND = 0.30, 0.26, 0.09
HIP_X, HIP_Z = 0.09, 0.93               # hip joint
KNEE_Z, ANKLE_Z = 0.50, 0.09
TOE = (0.19, 0.03)                      # end of the foot bone: forward of the ankle, height
PALM = (0.083, 0.025)                   # the held bar: distance along the hand, distance off the palm side
BAR = 0.015                             # its radius: the hands are shaped round a 30 mm bar
EYE = (0.0, 0.097, 1.680)
FORWARD = np.array([0.0, 1.0, 0.0])

MATERIALS = {
    # name: (base colour, metallic, roughness)
    'skin': ((0.50, 0.30, 0.20), 0.0, 0.62),
    'hair': ((0.022, 0.016, 0.012), 0.0, 0.55),
    'jacket': ((0.072, 0.082, 0.040), 0.0, 0.62),
    'trim': ((0.020, 0.021, 0.019), 0.0, 0.85),
    'trousers': ((0.034, 0.036, 0.042), 0.0, 0.82),
    'boots': ((0.011, 0.010, 0.010), 0.0, 0.48),
    'gloves': ((0.017, 0.017, 0.019), 0.0, 0.66),
}
MAT_ORDER = list(MATERIALS)


def shoulder(side):
    return np.array([SHOULDER_X * side, 0.0, SHOULDER_Z])


def arm_dir(side):
    """The arm in the rest pose: 45 degrees below level, out to the side."""
    return np.array([R2 * side, 0.0, -R2])


def skeleton():
    """(name, parent, head, tail) for every bone, parents first. side: -1 left, +1 right."""
    out = [
        ('hips', None, (0.0, 0.0, 0.98), (0.0, 0.0, 1.04)),
        ('spine', 'hips', (0.0, 0.0, 1.04), (0.0, 0.0, 1.15)),
        ('chest', 'spine', (0.0, 0.0, 1.15), (0.0, 0.0, 1.45)),
        ('neck', 'chest', (0.0, 0.0, 1.45), (0.0, 0.0, 1.59)),
        ('head', 'neck', (0.0, 0.0, 1.59), (0.0, 0.0, 1.80)),
    ]
    for side, tag in ((-1.0, 'l'), (1.0, 'r')):
        s, d = shoulder(side), arm_dir(side)
        e = s + UPPER_ARM * d
        w = e + FOREARM * d
        out += [
            ('shoulder_' + tag, 'chest', (0.025 * side, 0.0, 1.43), tuple(s)),
            ('upper_arm_' + tag, 'shoulder_' + tag, tuple(s), tuple(e)),
            ('forearm_' + tag, 'upper_arm_' + tag, tuple(e), tuple(w)),
            ('hand_' + tag, 'forearm_' + tag, tuple(w), tuple(w + HAND * d)),
        ]
    for side, tag in ((-1.0, 'l'), (1.0, 'r')):
        x = HIP_X * side
        out += [
            ('thigh_' + tag, 'hips', (x, 0.0, HIP_Z), (x, 0.0, KNEE_Z)),
            ('shin_' + tag, 'thigh_' + tag, (x, 0.0, KNEE_Z), (x, 0.0, ANKLE_Z)),
            ('foot_' + tag, 'shin_' + tag, (x, 0.0, ANKLE_Z), (x, TOE[0], TOE[1])),
        ]
    return out


BONES = [b[0] for b in skeleton()]
BONE = {name: i for i, name in enumerate(BONES)}
# the same bone on the other side, for parts that are built once and mirrored
SWAP = [BONE[n[:-2] + ('_r' if n.endswith('_l') else '_l')] if n[-2:] in ('_l', '_r') else i
        for i, n in enumerate(BONES)]


def palm_frame(side):
    """Where a held bar sits in the closed hand, and the marker's axes there: X, Y (along the hand)
    and Z (towards the thumb, the way the bar runs) as columns."""
    d = arm_dir(side)
    across = np.cross(d, FORWARD)                  # on the left hand this is the way the palm faces
    wrist = shoulder(side) + (UPPER_ARM + FOREARM) * d
    at = wrist + PALM[0] * d - side * PALM[1] * across
    return at, np.stack([across, d, FORWARD], 1)


# --------------------------------------------------------------------------
# Small numeric tools
# --------------------------------------------------------------------------
def ss(e0, e1, x):
    """Smooth step from 0 at e0 to 1 at e1 (e0 may be the larger)."""
    t = np.clip((np.asarray(x, float) - e0) / (e1 - e0), 0.0, 1.0)
    return t * t * (3.0 - 2.0 * t)


def bump(x, at, width):
    return np.exp(-((np.asarray(x, float) - at) / width) ** 2)


def unit(v):
    v = np.asarray(v, float)
    return v / np.linalg.norm(v)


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


def spow(c, p):
    """Signed power: turns a circle's sine or cosine into a superellipse's (p = 2 is a plain ellipse)."""
    return np.sign(c) * np.abs(c) ** (2.0 / np.asarray(p, float))


def oval(n, a, bf, bb=None, p=2.0, start=0.0):
    """n points going anticlockwise from the first axis: half-width a on the first axis, reaching bf
    on the second axis and bb behind it. Larger p makes the outline boxier."""
    t = start + np.arange(n) * (2.0 * math.pi / n)
    c, s = np.cos(t), np.sin(t)
    bb = bf if bb is None else bb
    return a * spow(c, p), np.where(s >= 0.0, bf, bb) * spow(s, p)


def ring(c, e1, e2, u, v):
    """Points c + u e1 + v e2."""
    return np.asarray(c, float) + np.outer(u, e1) + np.outer(v, e2)


def level(z, n, a, bf, bb=None, p=2.0, yc=0.0, xc=0.0):
    """A level outline at height z, anticlockwise seen from above; point 0 is on the +X side."""
    u, v = oval(n, a, bf, bb, p)
    return np.stack([xc + u, yc + v, np.full(n, float(z))], 1)


def rot(axis, deg):
    """Rotation by deg about an axis, as a 3 x 3 matrix."""
    x, y, z = unit(axis)
    c, s = math.cos(math.radians(deg)), math.sin(math.radians(deg))
    k = np.array([[0.0, -z, y], [z, 0.0, -x], [-y, x, 0.0]])
    return np.eye(3) + s * k + (1.0 - c) * (k @ k)


# --------------------------------------------------------------------------
# Solids
# --------------------------------------------------------------------------
def vertex_normals(P, T):
    """One normal for each vertex: its faces' normals weighted by their corner angles."""
    fn = np.cross(P[T[:, 1]] - P[T[:, 0]], P[T[:, 2]] - P[T[:, 0]])
    fn /= np.maximum(np.linalg.norm(fn, axis=1, keepdims=True), 1e-20)
    N = np.zeros_like(P)
    for k in range(3):
        e1 = P[T[:, (k + 1) % 3]] - P[T[:, k]]
        e2 = P[T[:, (k + 2) % 3]] - P[T[:, k]]
        cosang = (e1 * e2).sum(1) / np.maximum(np.linalg.norm(e1, axis=1) * np.linalg.norm(e2, axis=1), 1e-20)
        np.add.at(N, T[:, k], fn * np.arccos(np.clip(cosang, -1.0, 1.0))[:, None])
    return N / np.maximum(np.linalg.norm(N, axis=1, keepdims=True), 1e-20)


def weld(P, T):
    """Merge the vertices of one chunk that share a position; drop triangles left without area."""
    key = np.round(P / 1e-6).astype(np.int64)
    _u, first, inv = np.unique(key, axis=0, return_index=True, return_inverse=True)
    order = np.argsort(first)                      # keep the vertices in the order they were made
    rank = np.empty(len(order), int)
    rank[order] = np.arange(len(order))
    P, T = P[first[order]], rank[inv.reshape(-1)][T]
    area = np.linalg.norm(np.cross(P[T[:, 1]] - P[T[:, 0]], P[T[:, 2]] - P[T[:, 0]]), axis=1)
    return P, T[area > 1e-11]


class Solid:
    """One piece of the figure: smooth chunks that together bound a volume. Chunks do not share
    vertices, so a seam between two chunks is a hard edge."""

    def __init__(self, name, inside=None):
        self.name, self.inside, self.chunks = name, inside, []

    def add(self, P, T, mat):
        self.chunks.append((np.asarray(P, float), np.asarray(T, int).reshape(-1, 3), MAT_ORDER.index(mat)))

    def loft(self, rings, mat, start='flat', end='flat', wrap=False):
        """Join outlines ring to ring. An end is closed 'flat' (a hard-edged lid), 'round' (a lid that
        shades into the side), by a point (a smooth fan to that point) or left open with None.
        With wrap the last ring joins the first."""
        rings = [np.asarray(r, float) for r in rings]
        m, n = len(rings), len(rings[0])
        P = np.vstack(rings)
        T = []
        for i in range(m if wrap else m - 1):
            k = (i + 1) % m
            for j in range(n):
                a, b = i * n + j, i * n + (j + 1) % n
                c, d = k * n + (j + 1) % n, k * n + j
                T += [(a, b, c), (a, c, d)]
        lids = []
        for cap, i, turn in ((start, 0, True), (end, m - 1, False)):
            if cap is None or wrap:
                continue
            if isinstance(cap, str) and cap == 'flat':
                fan = [(n, j, (j + 1) % n) for j in range(n)]
                lids.append((np.vstack([rings[i], rings[i].mean(0)]), [t[::-1] for t in fan] if turn else fan))
                continue
            pole = rings[i].mean(0) if isinstance(cap, str) else np.asarray(cap, float)
            P = np.vstack([P, pole])
            fan = [(len(P) - 1, i * n + j, i * n + (j + 1) % n) for j in range(n)]
            T += [t[::-1] for t in fan] if turn else fan
        self.add(P, T, mat)
        for q, t in lids:
            self.add(q, t, mat)

    def tube(self, pts, radii, n, mat, up, start='round', end='round', flat=1.0):
        """A round tube along a bent line. Rings sit on the bisector of each bend and are stretched
        there, so the tube keeps its thickness round the corner. `flat` squashes it along `up`."""
        pts = np.asarray(pts, float)
        seg = np.diff(pts, axis=0)
        seg /= np.linalg.norm(seg, axis=1, keepdims=True)
        tan = np.vstack([seg[:1], seg[1:] + seg[:-1], seg[-1:]])
        tan /= np.linalg.norm(tan, axis=1, keepdims=True)
        u = unit(np.asarray(up, float) - np.dot(up, tan[0]) * tan[0])
        a = np.arange(n) * (2.0 * math.pi / n)
        rings = []
        for i in range(len(pts)):
            if i:                                   # carry the frame along without twisting it
                axis = np.cross(tan[i - 1], tan[i])
                s = np.linalg.norm(axis)
                if s > 1e-9:
                    u = rot(axis, math.degrees(math.atan2(s, float(np.dot(tan[i - 1], tan[i]))))) @ u
            u = unit(u - np.dot(u, tan[i]) * tan[i])
            v = np.cross(tan[i], u)
            off = np.outer(np.cos(a) * radii[i] * flat, u) + np.outer(np.sin(a) * radii[i], v)
            if 0 < i < len(pts) - 1:
                k = seg[i] - seg[i - 1]
                kn = np.linalg.norm(k)
                if kn > 1e-9:
                    k /= kn
                    half = math.sqrt(max(0.5 * (1.0 + float(np.dot(seg[i - 1], seg[i]))), 0.05))
                    off += np.outer(off @ k, k) * (1.0 / half - 1.0)
            rings.append(pts[i] + off)
        self.loft(rings, mat, start, end)

    def arrays(self):
        """(P, N, T, M) with every triangle facing out. A closed solid is checked to be watertight."""
        parts = [weld(P, T) + (m,) for P, T, m in self.chunks]
        P = np.vstack([p for p, _t, _m in parts])
        base = np.cumsum([0] + [len(p) for p, _t, _m in parts])
        T = np.vstack([t + base[i] for i, (_p, t, _m) in enumerate(parts)])
        M = np.concatenate([np.full(len(t), m) for _p, t, m in parts])
        if self.inside is None:
            key = np.round(P / 1e-6).astype(np.int64)
            _u, inv = np.unique(key, axis=0, return_inverse=True)
            W = inv.reshape(-1)[T]
            edges = np.vstack([W[:, [0, 1]], W[:, [1, 2]], W[:, [2, 0]]])
            code = edges[:, 0] * (int(W.max()) + 1) + edges[:, 1]
            back = edges[:, 1] * (int(W.max()) + 1) + edges[:, 0]
            _c, count = np.unique(code, return_counts=True)
            if count.max() != 1 or not np.array_equal(np.sort(code), np.sort(back)):
                raise ValueError('%s is not a closed, evenly turned surface' % self.name)
            volume = (P[T[:, 0]] * np.cross(P[T[:, 1]], P[T[:, 2]])).sum() / 6.0
            turn = volume < 0.0
        else:       # an open shell: its faces look away from a point inside
            fn = np.cross(P[T[:, 1]] - P[T[:, 0]], P[T[:, 2]] - P[T[:, 0]])
            turn = (fn * (P[T].mean(1) - np.asarray(self.inside, float))).sum() < 0.0
        if turn:
            T = T[:, ::-1]
        N = np.vstack([vertex_normals(P[base[i]:base[i + 1]], T[(T[:, 0] >= base[i]) & (T[:, 0] < base[i + 1])] - base[i])
                       for i in range(len(parts))])
        return P, N, T, M


class Figure:
    """The whole mesh: positions, normals, triangles, materials and one row of bone weights a vertex."""

    def __init__(self):
        self.P, self.N, self.T, self.M, self.W, self.n = [], [], [], [], [], 0

    def add(self, solid, rule, mirror=False):
        P, N, T, M = solid.arrays()
        W = rule(P)
        if mirror:
            flip = np.array([-1.0, 1.0, 1.0])
            P, N, T, W = P * flip, N * flip, T[:, ::-1], W[:, SWAP]
        self.P.append(P)
        self.N.append(N)
        self.T.append(T + self.n)
        self.M.append(M)
        self.W.append(W)
        self.n += len(P)

    def both(self, solid, rule):
        self.add(solid, rule)
        self.add(solid, rule, mirror=True)

    def arrays(self):
        W = np.vstack(self.W)
        W[W < 0.004] = 0.0
        keep = np.argsort(-W, axis=1)[:, :4]            # at most four bones a vertex
        mask = np.zeros_like(W, bool)
        np.put_along_axis(mask, keep, True, axis=1)
        W = np.where(mask, W, 0.0)
        W /= W.sum(1, keepdims=True)
        return np.vstack(self.P), np.vstack(self.N), np.vstack(self.T), np.concatenate(self.M), W


# --------------------------------------------------------------------------
# Skin weights: each rule takes rest positions (left side or middle) and returns bone weights
# --------------------------------------------------------------------------
ELBOW_BLEND = (0.024, 0.042)     # half-length of the blend along the arm: inside of the bend, outside
KNEE_BLEND = (0.028, 0.048)


def blank(P):
    return np.zeros((len(P), len(BONES)))


def w_one(name):
    def rule(P):
        W = blank(P)
        W[:, BONE[name]] = 1.0
        return W
    return rule


def w_torso(P):
    """Jacket: hips below the waist, then spine, then chest, and the collar bones out at the shoulders."""
    x, z = P[:, 0], P[:, 2]
    s1 = ss(0.98, 1.10, z)
    s2 = ss(1.09, 1.22, z)
    out = ss(0.10, 0.18, np.abs(x)) * ss(1.37, 1.45, z)
    W = blank(P)
    W[:, BONE['hips']] = 1.0 - s1
    W[:, BONE['spine']] = s1 * (1.0 - s2)
    W[:, BONE['chest']] = s1 * s2 * (1.0 - out)
    W[:, BONE['shoulder_l']] = s1 * s2 * out * (x < 0.0)
    W[:, BONE['shoulder_r']] = s1 * s2 * out * (x >= 0.0)
    return W


def w_neck(P):
    z = P[:, 2]
    chest = 1.0 - ss(1.47, 1.54, z)
    head = ss(1.56, 1.62, z)
    W = blank(P)
    W[:, BONE['chest']] = chest
    W[:, BONE['head']] = head
    W[:, BONE['neck']] = np.maximum(1.0 - chest - head, 0.0)
    return W


def hinge(along, around, blend):
    """Share of the lower bone at a hinge. `along` is the distance past the joint, `around` is +1 on
    the outside of the bend and -1 on the inside. The inside changes over quickly, so it folds
    instead of thinning; the outside changes over slowly, so it stays round."""
    h = blend[0] + (blend[1] - blend[0]) * (0.5 + 0.5 * around)
    return ss(-1.0, 1.0, along / h)


def w_arm(P):
    """Left sleeve: upper arm, then forearm past the elbow. The elbow folds forwards."""
    s0, d = shoulder(-1.0), arm_dir(-1.0)
    rel = P - s0
    along = rel @ d
    off = rel - np.outer(along, d)
    around = -(off @ FORWARD) / np.maximum(np.linalg.norm(off, axis=1), 1e-9)
    low = hinge(along - UPPER_ARM, around, ELBOW_BLEND)
    W = blank(P)
    W[:, BONE['upper_arm_l']] = 1.0 - low
    W[:, BONE['forearm_l']] = low
    return W


def w_hand(P):
    """Left glove: the hand, with the stub that sits in the cuff staying on the forearm."""
    s0, d = shoulder(-1.0), arm_dir(-1.0)
    h = (P - s0) @ d - (UPPER_ARM + FOREARM)
    hand = ss(-0.012, 0.016, h)
    W = blank(P)
    W[:, BONE['hand_l']] = hand
    W[:, BONE['forearm_l']] = 1.0 - hand
    return W


def w_leg(P):
    """Left trouser leg: thigh, then shin past the knee. The knee folds backwards."""
    off = P[:, :2] - np.array([-HIP_X, 0.0])
    around = off[:, 1] / np.maximum(np.linalg.norm(off, axis=1), 1e-9)
    low = hinge(KNEE_Z - P[:, 2], around, KNEE_BLEND)
    W = blank(P)
    W[:, BONE['thigh_l']] = 1.0 - low
    W[:, BONE['shin_l']] = low
    return W


def w_boot(P):
    """Left boot: the foot, with the top of the shaft staying on the shin inside the trouser end."""
    shin = ss(0.090, 0.140, P[:, 2])
    W = blank(P)
    W[:, BONE['shin_l']] = shin
    W[:, BONE['foot_l']] = 1.0 - shin
    return W


# --------------------------------------------------------------------------
# Jacket
# --------------------------------------------------------------------------
TORSO_N = 24
HEM = [  # height, half-width, front, back: the ribbed band at the bottom of the jacket
    (0.955, 0.172, 0.104, 0.113),
    (1.005, 0.174, 0.106, 0.115),
]
TORSO = [  # height, half-width, front, back
    (1.005, 0.174, 0.106, 0.115),
    (1.013, 0.183, 0.115, 0.123),       # the body blouses out over the band
    (1.032, 0.189, 0.121, 0.126),
    (1.060, 0.189, 0.122, 0.124),
    (1.095, 0.186, 0.121, 0.117),
    (1.125, 0.184, 0.120, 0.114),
    (1.155, 0.183, 0.120, 0.112),
    (1.190, 0.183, 0.122, 0.113),
    (1.225, 0.184, 0.125, 0.116),
    (1.290, 0.188, 0.129, 0.123),
    (1.350, 0.193, 0.126, 0.128),
    (1.400, 0.199, 0.116, 0.126),
    (1.440, 0.204, 0.104, 0.118),
    (1.462, 0.205, 0.096, 0.110),
    (1.482, 0.198, 0.086, 0.100),       # from here the shoulders slope up to the neck
    (1.499, 0.175, 0.078, 0.092),
    (1.511, 0.140, 0.072, 0.086),
    (1.522, 0.100, 0.066, 0.080),
    (1.530, 0.070, 0.060, 0.073),
]


def torso_p(z):
    """How boxy the jacket's outline is: squarest where the band grips the hips, rounder where the
    sleeves join."""
    return 2.5 + 0.3 * float(ss(1.06, 1.005, z)) - 0.5 * float(ss(1.35, 1.45, z))


FRONT = Curve(*[(z, bf) for z, _a, bf, _bb in HEM[:1] + TORSO])     # the jacket's front on the centre line


def build_jacket():
    s = Solid('jacket')
    s.loft([level(z, TORSO_N, a, bf, bb, torso_p(z)) for z, a, bf, bb in HEM], 'trim', 'flat', None)
    s.loft([level(z, TORSO_N, a, bf, bb, torso_p(z)) for z, a, bf, bb in TORSO], 'jacket', None, 'round')
    return s


def build_zip():
    """A raised strip down the front, from the hem to the collar."""
    s = Solid('zip')
    w = 0.007
    zs = [0.957] + [z for z, _a, _bf, _bb in TORSO if z < 1.50] + [1.506]
    rings = []
    for z in zs:
        y = float(FRONT(z))
        rings.append([(-w, y - 0.014, z), (w, y - 0.014, z), (w, y + 0.0035, z), (-w, y + 0.0035, z)])
    s.loft(rings, 'trim', 'flat', 'flat')
    return s


def build_collar():
    """A ribbed band standing round the neck, higher at the back than at the front."""
    s = Solid('collar')
    n = TORSO_N
    rings = []
    for k in range(n):
        t = k * (2.0 * math.pi / n)
        c, f = math.cos(t), math.sin(t)                    # f: +1 at the front, -1 at the back
        zb = 1.484 - 0.016 * f
        zt = 1.553 - 0.021 * f

        def at(r1, r2, z):
            return (r1 * c, -0.003 + r2 * f, z)

        rings.append([at(0.056, 0.061, zb), at(0.070, 0.076, zb), at(0.072, 0.078, 0.5 * (zb + zt)),
                      at(0.068, 0.073, zt), at(0.0595, 0.0645, zt - 0.003)])
    s.loft(rings, 'trim', wrap=True)
    return s


# --------------------------------------------------------------------------
# Sleeve and hand (left; the right side is the mirror image)
# --------------------------------------------------------------------------
ARM_N = 14
SLEEVE = [  # distance from the shoulder joint, radius, how far the middle sits forward of the bone
    (0.000, 0.0560, 0.000),
    (0.060, 0.0570, 0.000),
    (0.130, 0.0560, 0.001),
    (0.200, 0.0540, 0.002),
    (0.245, 0.0530, 0.003),
    (0.275, 0.0530, 0.004),
    (0.300, 0.0535, 0.004),
    (0.325, 0.0520, 0.004),
    (0.355, 0.0500, 0.003),
    (0.410, 0.0470, 0.002),
    (0.460, 0.0435, 0.001),
    (0.497, 0.0410, 0.000),
    (0.512, 0.0395, 0.000),
    (0.519, 0.0345, 0.000),
]
CUFF = [(0.519, 0.0345), (0.553, 0.0335)]      # the ribbed band at the wrist


def arm_frame():
    """The left arm: shoulder, direction, the forward axis (the inside of the elbow) and the axis
    across it that points at the body."""
    d = arm_dir(-1.0)
    return shoulder(-1.0), d, FORWARD, np.cross(d, FORWARD)


def build_sleeve():
    s0, d, e1, e2 = arm_frame()
    s = Solid('sleeve')
    a = np.arange(ARM_N) * (2.0 * math.pi / ARM_N)
    c, sn = np.cos(a), np.sin(a)
    r0 = SLEEVE[0][1]
    rings = [ring(s0 - r0 * math.sin(math.radians(k)) * d, e1, e2,
                  r0 * math.cos(math.radians(k)) * c, r0 * math.cos(math.radians(k)) * sn) for k in (62.0, 32.0)]
    rings += [ring(s0 + t * d + off * e1, e1, e2, r * c, r * sn) for t, r, off in SLEEVE]
    s.loft(rings, 'jacket', s0 - r0 * d, None)
    s.loft([ring(s0 + t * d, e1, e2, r * c, r * sn) for t, r in CUFF], 'trim', None, 'flat')
    return s


def build_sleeve_pocket():
    """A small patch pocket with a zip, on the outside of the left sleeve only."""
    s0, d, e1, e2 = arm_frame()
    s = Solid('sleeve pocket')
    radius = Curve(*[(t, r) for t, r, _off in SLEEVE])
    forward = Curve(*[(t, off) for t, _r, off in SLEEVE])
    spans = np.radians([-128.0, -112.0, -90.0, -68.0, -52.0])   # angles round the arm; -90 is straight out
    for mat, t0, t1, lift in (('jacket', 0.095, 0.185, 0.006), ('trim', 0.108, 0.116, 0.0085)):
        rings = []
        for t in np.linspace(t0, t1, 4 if mat == 'jacket' else 2):
            r = float(radius(t))
            mid = s0 + t * d + float(forward(t)) * e1
            lo = spans if mat == 'jacket' else spans[1:-1]
            rings.append(np.vstack([ring(mid, e1, e2, (r + lift) * np.cos(lo), (r + lift) * np.sin(lo)),
                                    ring(mid, e1, e2, (r - 0.006) * np.cos(lo[::-1]), (r - 0.006) * np.sin(lo[::-1]))]))
        s.loft(rings, mat, 'flat', 'flat')
    return s


PALM_RINGS = [  # distance past the wrist, half-width, half-thickness, shift to the thumb side, shift to the palm side
    (-0.022, 0.0255, 0.0190, 0.000, -0.002),
    (0.000, 0.0270, 0.0185, 0.000, -0.002),
    (0.020, 0.0330, 0.0165, 0.001, -0.002),
    (0.050, 0.0405, 0.0150, 0.002, -0.002),
    (0.080, 0.0415, 0.0140, 0.001, -0.003),
    (0.092, 0.0395, 0.0115, 0.001, -0.003),
]
FINGERS = [  # across the hand, knuckle distance, length, radius
    (0.0300, 0.090, 0.075, 0.0098),
    (0.0100, 0.092, 0.083, 0.0100),
    (-0.0100, 0.088, 0.077, 0.0095),
    (-0.0290, 0.080, 0.060, 0.0086),
]
FINGER_PARTS = (0.42, 0.31, 0.27)       # the three bones of a finger, as shares of its length
GRIP_AIR = 0.001                        # the fingers stand this far off the bar
THUMB = [  # along the hand, across it (thumb side), off the palm, radius: the ball of the thumb, then the thumb
    (0.012, 0.020, 0.002, 0.0155),
    (0.046, 0.044, 0.016, 0.0130),
    (0.060, 0.050, 0.040, 0.0112),
    (0.077, 0.049, 0.054, 0.0100),
]


def wrap(knuckle, parts, radius):
    """The heading of each part of a finger that lies round the bar: every part just touches a circle
    of `radius` about the bar's middle. In the finger's own plane: (along the hand, off the palm)."""
    at = np.asarray(knuckle, float)
    out = []
    for part in parts:
        rel = at - np.array(PALM)
        dist = float(np.hypot(rel[0], rel[1]))
        heading = math.atan2(rel[1], rel[0]) + math.pi - math.asin(min(radius / dist, 1.0))
        out.append(heading)
        at = at + part * np.array([math.cos(heading), math.sin(heading)])
    return out


def build_hand():
    """A gloved left hand, half closed as if it held a 30 mm bar loosely: a palm, four fingers
    curled round the bar and a thumb lying along its far side."""
    s0, d, e1, e2 = arm_frame()
    wrist = s0 + (UPPER_ARM + FOREARM) * d

    def place(h, w, n):
        return wrist + h * d + w * e1 + n * e2

    out = []
    palm = Solid('palm')
    rings = []
    for h, a, b, w, n in PALM_RINGS:
        u, v = oval(12, a, b, p=3.0)
        rings.append(ring(place(h, w, n), e1, e2, u, v))
    palm.loft(rings, 'gloves', 'flat', place(0.099, 0.001, -0.003))
    out.append(palm)
    for w, hk, length, r in FINGERS:
        finger = Solid('finger')
        at = np.array([hk, -0.004])
        parts = [share * length for share in FINGER_PARTS]
        pts = [at - (0.014, 0.0), at.copy()]
        for part, heading in zip(parts, wrap(at, parts, BAR + GRIP_AIR + r)):
            at = at + part * np.array([math.cos(heading), math.sin(heading)])
            pts.append(at.copy())
        last = np.array([math.cos(heading), math.sin(heading)])
        tip = pts[-1]
        pts[-1] = tip - 0.9 * r * last
        pts.append(tip - 0.3 * r * last)
        line = [place(h, w, n) for h, n in pts]
        radii = [r * 1.02, r * 1.02, r, r * 0.96, r * 0.93, r * 0.66]
        finger.tube(line, radii, 8, 'gloves', up=e1, start='round', end=place(tip[0], w, tip[1]), flat=0.97)
        out.append(finger)
    thumb = Solid('thumb')
    line = [place(h, w, n) for h, w, n, _r in THUMB]
    last = unit(line[-1] - line[-2])
    tip = line[-1] + 0.011 * last
    line.append(line[-1] + 0.007 * last)
    thumb.tube(line, [r for _h, _w, _n, r in THUMB] + [0.0072], 8, 'gloves', up=e2, start='round', end=tip)
    out.append(thumb)
    return out


# --------------------------------------------------------------------------
# Trousers and boots (left leg; the right side is the mirror image)
# --------------------------------------------------------------------------
LEG_N = 16
LEG = [  # height, half-width, half-depth, middle forward of the bone, middle towards the other leg
    (0.930, 0.083, 0.095, -0.006, 0.006),       # the tops of the legs meet, and carry the buttocks
    (0.885, 0.084, 0.098, -0.006, 0.006),
    (0.845, 0.081, 0.094, -0.003, 0.004),
    (0.800, 0.078, 0.089, 0.001, 0.002),
    (0.740, 0.074, 0.084, 0.003, 0.000),
    (0.640, 0.069, 0.077, 0.003, 0.000),
    (0.575, 0.066, 0.073, 0.003, 0.000),
    (0.540, 0.0650, 0.071, 0.004, 0.000),
    (0.518, 0.0645, 0.070, 0.005, 0.000),
    (0.500, 0.0645, 0.070, 0.006, 0.000),
    (0.482, 0.0635, 0.069, 0.005, 0.000),
    (0.458, 0.0625, 0.068, 0.002, 0.000),
    (0.400, 0.060, 0.068, -0.004, 0.000),
    (0.300, 0.058, 0.066, -0.005, 0.000),
    (0.200, 0.057, 0.065, -0.003, 0.000),
    (0.130, 0.058, 0.067, -0.002, 0.000),
    (0.095, 0.059, 0.069, -0.002, 0.000),       # the end of the leg breaks over the boot
]


def leg_p(z):
    """The legs are round below the thigh and flatter front and back towards the hips, where they
    meet; the very top is rounder again, to sit inside the jacket's band."""
    return 2.0 + 0.9 * float(ss(0.74, 0.885, z)) - 0.3 * float(ss(0.885, 0.93, z))


def build_leg():
    s = Solid('trouser leg')
    z0, a0, b0, y0, x0 = LEG[0]
    rings = [level(z0 + 0.085 * math.sin(math.radians(k)), LEG_N, a0 * math.cos(math.radians(k)),
                   b0 * math.cos(math.radians(k)), p=leg_p(z0), yc=y0, xc=x0 - HIP_X) for k in (64.0, 34.0)]
    rings += [level(z, LEG_N, a, b, p=leg_p(z), yc=y, xc=x - HIP_X) for z, a, b, y, x in LEG]
    s.loft(rings[::-1], 'trousers', 'flat', (x0 - HIP_X, y0, z0 + 0.085))
    return s


SEAT = [  # height, half-width, front, back: the seat of the trousers, filling in between the tops of the legs
    (0.850, 0.040, 0.066, 0.074),
    (0.872, 0.085, 0.082, 0.090),
    (0.905, 0.115, 0.087, 0.097),
    (0.950, 0.125, 0.088, 0.098),
    (0.990, 0.130, 0.088, 0.094),
    (1.030, 0.130, 0.088, 0.090),
]


def build_seat():
    s = Solid('seat')
    s.loft([level(z, 20, a, bf, bb, 2.6) for z, a, bf, bb in SEAT], 'trousers', (0.0, -0.004, 0.842), 'flat')
    return s


BOOT_N = 12
BOOT = [  # along the foot from the ankle, half-width, shift to the inside, height of the top
    (-0.070, 0.027, 0.000, 0.082),
    (-0.052, 0.036, 0.000, 0.104),
    (-0.018, 0.042, 0.000, 0.122),
    (0.022, 0.045, -0.001, 0.118),
    (0.060, 0.048, -0.002, 0.098),
    (0.098, 0.051, -0.003, 0.084),
    (0.138, 0.051, -0.003, 0.080),
    (0.172, 0.047, -0.002, 0.075),
    (0.196, 0.036, 0.000, 0.066),
]
BOOT_BASE = 0.018       # the upper starts inside the sole
SOLE_TREAD, SOLE = 0.012, 0.030      # the heel and the front of the sole stand this far below the rest
SOLE_HALF = Curve((-0.0860, 0.006), (-0.0830, 0.017), (-0.0770, 0.025), *[(y, a + 0.004) for y, a, _s, _t in BOOT],
                  (0.2060, 0.030), (0.2130, 0.019), (0.2165, 0.006))
SOLE_SHIFT = Curve(*[(y, s) for y, _a, s, _t in BOOT])


def sole_outline(y0, y1, n, z):
    """The sole's outline between two distances along the foot, anticlockwise seen from above."""
    ys = np.linspace(y0, y1, n)
    half, mid = SOLE_HALF(ys), -HIP_X + SOLE_SHIFT(ys)
    return np.vstack([np.stack([mid + half, ys, np.full(n, z)], 1), np.stack([mid - half, ys, np.full(n, z)], 1)[::-1]])


def build_boot():
    """A plain ankle boot with a rounded toe, on a rubber sole with a heel."""
    out = []
    upper = Solid('boot')
    up, across = np.array([0.0, 0.0, 1.0]), np.array([1.0, 0.0, 0.0])
    rings = []
    for y, a, shift, top in BOOT:
        u, v = oval(BOOT_N, 0.5 * (top - BOOT_BASE), a, p=2.6)
        rings.append(ring((-HIP_X + shift, y, 0.5 * (top + BOOT_BASE)), up, across, u, v))
    upper.loft(rings, 'boots', (-HIP_X, -0.081, 0.052), (-HIP_X, 0.211, 0.044))
    out.append(upper)
    shaft = Solid('boot shaft')
    shaft.loft([level(z, 10, a, b, yc=y, xc=-HIP_X) for z, a, b, y in
                ((0.070, 0.040, 0.046, -0.012), (0.130, 0.044, 0.050, -0.008), (0.205, 0.046, 0.052, -0.006))],
               'boots', 'flat', 'flat')
    out.append(shaft)
    for name, y0, y1, n, z0, z1 in (('sole', -0.0860, 0.2165, 15, SOLE_TREAD, SOLE),
                                    ('heel', -0.0860, -0.0100, 5, 0.0, SOLE_TREAD),
                                    ('tread', 0.0420, 0.2165, 8, 0.0, SOLE_TREAD)):
        part = Solid(name)
        part.loft([sole_outline(y0, y1, n, z) for z in (z0, z1)], 'trim', 'flat', 'flat')
        out.append(part)
    return out


# --------------------------------------------------------------------------
# Neck and head
# --------------------------------------------------------------------------
NECK = [  # height, half-width, half-depth, middle; the top narrows inside the head
    (1.460, 0.056, 0.060, -0.008),
    (1.500, 0.054, 0.058, -0.006),
    (1.540, 0.052, 0.056, -0.004),
    (1.575, 0.052, 0.056, -0.002),
    (1.598, 0.046, 0.049, 0.000),
    (1.620, 0.038, 0.040, 0.002),
]
FACE = [  # height, half-width, front, back, where the outline is widest: chin to brow
    (1.566, 0.024, 0.078, 0.026, 0.052),
    (1.577, 0.040, 0.090, -0.010, 0.040),
    (1.592, 0.055, 0.093, -0.060, 0.020),       # from here up the back of the head covers the top of the neck
    (1.610, 0.062, 0.097, -0.066, 0.012),
    (1.630, 0.068, 0.098, -0.077, 0.006),
    (1.655, 0.0735, 0.097, -0.089, 0.002),
    (1.680, 0.0765, 0.095, -0.096, -0.002),
]
SKULL_Z, SKULL_TOP = 1.700, 1.7905       # above SKULL_Z the head is a rounded dome
HEAD_N = 24
HEAD_Z = [1.566, 1.577, 1.592, 1.610, 1.630, 1.650, 1.668, 1.680, 1.692, 1.704, 1.716, 1.732, 1.752,
          1.770, 1.783, 1.7885]
FACE_P, BACK_P = 2.3, 2.0


def _dome(z, p):
    t = np.clip((z - SKULL_Z) / (SKULL_TOP - SKULL_Z), 0.0, 1.0)
    return (1.0 - t ** p) ** (1.0 / p)


def _head_curves():
    zs = [1.705, 1.716, 1.732, 1.752, 1.770, 1.783, 1.7885]
    widest = Curve(*([(z, w) for z, _a, _f, _b, w in FACE] + [(1.705, -0.004), (1.752, -0.007), (1.7885, -0.008)]))
    half = Curve(*([(z, a) for z, a, _f, _b, _w in FACE] + [(z, 0.0775 * _dome(z, 2.5)) for z in zs]))
    front = Curve(*([(z, f) for z, _a, f, _b, _w in FACE] + [(z, float(widest(z)) + 0.104 * _dome(z, 2.2)) for z in zs]))
    back = Curve(*([(z, b) for z, _a, _f, b, _w in FACE] + [(z, float(widest(z)) - 0.094 * _dome(z, 2.6)) for z in zs]))
    return half, front, back, widest


HEAD_HALF, HEAD_FRONT, HEAD_BACK, HEAD_WIDEST = _head_curves()


def head_point(z, t, features=True):
    """The head's surface at height z and angle t (anticlockwise from the figure's right; the face is
    at 90 degrees). The brow, eye hollows, lips and chin are small pushes forwards or back."""
    z, t = np.broadcast_arrays(np.asarray(z, float), np.asarray(t, float))
    c, s = np.cos(t), np.sin(t)
    p = np.where(s >= 0.0, FACE_P, BACK_P)
    yw = HEAD_WIDEST(z)
    x = HEAD_HALF(z) * spow(c, p)
    y = yw + np.where(s >= 0.0, HEAD_FRONT(z) - yw, yw - HEAD_BACK(z)) * spow(s, p)
    if features:
        face = np.maximum(s, 0.0) ** 2
        y = y + face * (0.0050 * bump(z, 1.704, 0.009) * np.exp(-(x / 0.052) ** 4)
                        - 0.0095 * bump(z, 1.680, 0.012) * (bump(x, 0.031, 0.015) + bump(x, -0.031, 0.015))
                        + 0.0020 * bump(z, 1.612, 0.010) * bump(x, 0.0, 0.022)
                        + 0.0030 * bump(z, 1.579, 0.010) * bump(x, 0.0, 0.018))
    return np.stack([x, y, z], -1)


def head_normal(z, t):
    e = 1e-4
    dt = head_point(z, t + e, False) - head_point(z, t - e, False)
    dz = head_point(z + e, t, False) - head_point(z - e, t, False)
    n = np.cross(dt, dz)
    return n / np.linalg.norm(n, axis=-1, keepdims=True)


def build_head():
    out = []
    head = Solid('head')
    t = math.pi / 2.0 + np.arange(HEAD_N) * (2.0 * math.pi / HEAD_N)
    head.loft([head_point(z, t) for z in HEAD_Z], 'skin', (0.0, 0.058, 1.5605),
              (0.0, float(HEAD_WIDEST(SKULL_TOP)), SKULL_TOP))
    out.append(head)

    nose = Solid('nose')
    rings = []
    for z, half, out_by in ((1.692, 0.0080, 0.004), (1.678, 0.0090, 0.011), (1.660, 0.0125, 0.020),
                            (1.647, 0.0170, 0.027), (1.640, 0.0160, 0.020)):
        y = float(head_point(z, math.pi / 2.0, False)[1])
        rings.append([(-half, y - 0.010, z), (-0.55 * half, y + 0.70 * out_by, z), (0.0, y + out_by, z),
                      (0.55 * half, y + 0.70 * out_by, z), (half, y - 0.010, z), (0.0, y - 0.016, z)])
    nose.loft(rings, 'skin', 'round', 'round')
    out.append(nose)

    for side in (-1.0, 1.0):                              # ears: flat ovals, the back edge standing off the head
        ear = Solid('ear')
        turn = rot((0.0, 0.0, 1.0), 20.0 * side) @ rot((1.0, 0.0, 0.0), 9.0)
        lat = np.radians([-58.0, -24.0, 12.0, 46.0, 72.0])
        rings = []
        for b in lat:
            u, v = oval(8, 0.0105 * math.cos(b), 0.0175 * math.cos(b))
            local = np.stack([u, v, np.full(8, 0.031 * math.sin(b))], 1)
            rings.append((turn @ local.T).T + (0.0795 * side, -0.010, 1.672))
        ear.loft(rings, 'skin', tuple(turn @ (0.0, 0.0, -0.031) + (0.0795 * side, -0.010, 1.672)),
                 tuple(turn @ (0.0, 0.0, 0.031) + (0.0795 * side, -0.010, 1.672)))
        out.append(ear)
    return out


HAIR = [  # height, how far round from the back the hair reaches on each side (degrees), thickness
    (1.590, 50.0, 0.0040),
    (1.600, 60.0, 0.0055),
    (1.615, 70.0, 0.0065),
    (1.635, 80.0, 0.0070),
    (1.655, 87.0, 0.0070),
    (1.675, 97.0, 0.0070),
    (1.692, 104.0, 0.0072),
    (1.712, 113.0, 0.0078),
    (1.730, 124.0, 0.0085),
    (1.741, 138.0, 0.0090),
    (1.748, 158.0, 0.0095),
    (1.753, 180.0, 0.0100),
    (1.762, 180.0, 0.0100),
    (1.774, 180.0, 0.0100),
    (1.784, 180.0, 0.0098),
    (1.7885, 180.0, 0.0096),
]
HAIR_COLUMNS = 18


def build_hair():
    """Short hair: a thin cap over the top, sides and back of the head that thins out to nothing
    along the hairline."""
    s = Solid('hair', inside=(0.0, 0.0, 1.69))
    rings = []
    k = np.linspace(-1.0, 1.0, HAIR_COLUMNS + 1)
    for z, reach, thick in HAIR:
        t = 1.5 * math.pi + k * math.radians(reach)
        edge = np.minimum((1.0 - np.abs(k)) * reach / 14.0, 1.0) if reach < 180.0 else np.ones_like(k)
        edge = np.minimum(edge, (z - HAIR[0][0]) / 0.012)
        grow = thick * (0.14 + 0.86 * ss(0.0, 1.0, edge))
        rings.append(head_point(z, t, False) + grow[:, None] * head_normal(z, t))
    top = np.array([0.0, float(HEAD_WIDEST(SKULL_TOP)), SKULL_TOP + 0.0096])
    P = np.vstack(rings + [top[None, :]])
    n = HAIR_COLUMNS + 1
    T = []
    for i in range(len(rings) - 1):
        for j in range(n - 1):
            a, b, c, d = i * n + j, i * n + j + 1, (i + 1) * n + j + 1, (i + 1) * n + j
            T += [(a, b, c), (a, c, d)]
    T += [(len(P) - 1, (len(rings) - 1) * n + j, (len(rings) - 1) * n + j + 1) for j in range(n - 1)]
    s.add(P, T, 'hair')
    return s


def build_neck():
    s = Solid('neck')
    s.loft([level(z, 12, a, b, yc=y) for z, a, b, y in NECK], 'skin', 'flat', 'flat')
    return s


# --------------------------------------------------------------------------
# The whole figure
# --------------------------------------------------------------------------
def build_model():
    fig = Figure()
    for solid in (build_jacket(), build_zip(), build_collar()):
        fig.add(solid, w_torso)
    fig.add(build_seat(), w_one('hips'))
    fig.add(build_neck(), w_neck)
    for solid in build_head() + [build_hair()]:
        fig.add(solid, w_one('head'))
    fig.both(build_sleeve(), w_arm)
    fig.add(build_sleeve_pocket(), w_arm)
    for solid in build_hand():
        fig.both(solid, w_hand)
    fig.both(build_leg(), w_leg)
    for solid in build_boot():
        fig.both(solid, w_boot)
    return fig.arrays()


# --------------------------------------------------------------------------
# Blender side
# --------------------------------------------------------------------------
def make_material(name):
    """Plain Principled material: flat colour, no textures."""
    col, metallic, rough = MATERIALS[name]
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
    mat.diffuse_color = (col[0], col[1], col[2], 1.0)
    mat.metallic, mat.roughness = metallic, rough
    mat.use_backface_culling = True
    return mat


def make_mesh(name, P, N, T, M):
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


def make_rig(scene):
    arm = bpy.data.armatures.new('rig')
    rig = bpy.data.objects.new('rig', arm)
    scene.collection.objects.link(rig)
    bpy.context.view_layer.objects.active = rig
    bpy.ops.object.mode_set(mode='EDIT')
    for name, parent, head, tail in skeleton():
        bone = arm.edit_bones.new(name)
        bone.head, bone.tail, bone.roll = head, tail, 0.0
        if parent:
            bone.parent = arm.edit_bones[parent]
            bone.use_connect = False
    bpy.ops.object.mode_set(mode='OBJECT')
    return rig


def make_marker(scene, rig, name, bone_name, at, axes=None):
    """An empty that rides on a bone. axes: its X, Y and Z as columns, in the figure's own space."""
    world = Matrix.Identity(4)
    m = np.eye(3) if axes is None else np.asarray(axes, float)
    for i in range(3):
        for j in range(3):
            world[i][j] = float(m[i, j])
        world[i][3] = float(at[i])
    ob = bpy.data.objects.new(name, None)
    ob.empty_display_type = 'ARROWS'
    ob.empty_display_size = 0.03
    scene.collection.objects.link(ob)
    bone = rig.data.bones[bone_name]
    ob.parent, ob.parent_type, ob.parent_bone = rig, 'BONE', bone_name
    ob.matrix_parent_inverse = Matrix.Identity(4)
    # a child of a bone hangs from the bone's tail
    ob.matrix_basis = (rig.matrix_world @ bone.matrix_local @ Matrix.Translation((0.0, bone.length, 0.0))).inverted() @ world
    return ob


def build_scene(clear=True):
    """Build the figure in the current scene. With clear, everything else in the file goes first."""
    if clear:
        for ob in list(bpy.data.objects):
            bpy.data.objects.remove(ob, do_unlink=True)
        for store in (bpy.data.meshes, bpy.data.armatures, bpy.data.cameras, bpy.data.lights, bpy.data.materials):
            for block in list(store):
                if block.users == 0:
                    store.remove(block)
    scene = bpy.context.scene
    scene.unit_settings.system = 'METRIC'
    scene.unit_settings.scale_length = 1.0
    P, N, T, M, W = build_model()
    rig = make_rig(scene)
    body = bpy.data.objects.new('body', make_mesh('body', P, N, T, M))
    scene.collection.objects.link(body)
    for b, name in enumerate(BONES):
        group = body.vertex_groups.new(name=name)
        for i in np.nonzero(W[:, b] > 0.0)[0]:
            group.add([int(i)], float(W[i, b]), 'REPLACE')
    body.parent = rig
    body.modifiers.new('rig', 'ARMATURE').object = rig
    objects = {'rig': rig, 'body': body}
    for side, tag in ((-1.0, 'l'), (1.0, 'r')):
        at, axes = palm_frame(side)
        objects['palm_' + tag] = make_marker(scene, rig, 'palm_' + tag, 'hand_' + tag, at, axes)
    objects['eye'] = make_marker(scene, rig, 'eye', 'head', EYE)
    bpy.context.view_layer.update()
    return objects


def forget_folders():
    """A .blend keeps the folder its file browsers last showed, which starts out as the home folder
    of whoever runs this. The file goes into a public repository, so blank them before saving."""
    for screen in bpy.data.screens:
        for area in screen.areas:
            for space in area.spaces:
                if space.type == 'FILE_BROWSER' and space.params is not None:
                    space.params.directory = b''


# --------------------------------------------------------------------------
# Check pictures: the rest pose and a few test poses, to show that the skin holds
# --------------------------------------------------------------------------
X_AXIS, Y_AXIS, Z_AXIS = (1.0, 0.0, 0.0), (0.0, 1.0, 0.0), (0.0, 0.0, 1.0)


def arm_down(side, forward=0.0, out=8.0, elbow=0.0, turn_in=0.0):
    """Turns for one arm, as rotations of the figure's space applied to the rest pose: the upper arm
    hanging `out` degrees off the body and swung `forward`, the forearm bent at the elbow."""
    upper = rot(Z_AXIS, side * turn_in) @ rot(X_AXIS, forward) @ rot(Y_AXIS, side * (45.0 - out))
    hinge_axis = rot(Y_AXIS, -side * 45.0) @ np.array(X_AXIS)       # the elbow's axis in the rest pose
    return upper, upper @ rot(hinge_axis, elbow)


def arm_reach(side, target, pole):
    """Turns that put one wrist on a point, elbow towards the pole: the game's own two-bone reach."""
    s0, d0 = shoulder(side), arm_dir(side)
    to = np.asarray(target, float) - s0
    dist = min(float(np.linalg.norm(to)), UPPER_ARM + FOREARM - 1e-4)
    to = unit(to)
    along = (UPPER_ARM ** 2 - FOREARM ** 2 + dist ** 2) / (2.0 * dist)
    side_way = unit(np.asarray(pole, float) - np.dot(pole, to) * to)
    elbow = s0 + along * to + math.sqrt(max(UPPER_ARM ** 2 - along ** 2, 0.0)) * side_way
    d1 = unit(elbow - s0)
    f1 = unit(s0 + dist * to - elbow)
    a1 = unit(np.cross(d1, f1))
    a0 = rot(Y_AXIS, -side * 45.0) @ np.array(X_AXIS)
    rest = np.stack([a0, d0, np.cross(a0, d0)], 1)
    upper = np.stack([a1, d1, np.cross(a1, d1)], 1) @ rest.T
    bend = math.degrees(math.acos(float(np.clip(np.dot(d1, f1), -1.0, 1.0))))
    return upper, rot(a1, bend) @ upper


def leg(lift=0.0, knee=0.0, foot=0.0, spread=0.0, side=1.0):
    """Turns for one leg: the thigh lifted forwards, the knee bent back, the foot pitched toe-up."""
    thigh = rot(Y_AXIS, -side * spread) @ rot(X_AXIS, lift)
    shin = thigh @ rot(X_AXIS, -knee)
    return thigh, shin, shin @ rot(X_AXIS, foot)


def poses():
    """name: {bone: turn of the figure's space applied to that bone's rest pose}. A bone that is not
    named follows its parent."""
    out = {'rest': {}}

    def limbs(pose, tag, arm=None, legs=None):
        if arm is not None:
            pose['upper_arm_' + tag], pose['forearm_' + tag] = arm
        if legs is not None:
            pose['thigh_' + tag], pose['shin_' + tag], pose['foot_' + tag] = legs

    stand = {}
    for side, tag in ((-1.0, 'l'), (1.0, 'r')):
        limbs(stand, tag, arm_down(side, forward=4.0, elbow=12.0))
    out['stand'] = stand

    aim = {'chest': rot(X_AXIS, -4.0)}                     # both arms forward at shoulder height, elbows near 60
    for side, tag in ((-1.0, 'l'), (1.0, 'r')):
        limbs(aim, tag, arm_reach(side, (0.035 * side, 0.455, 1.43), (side * 0.75, -0.1, -0.65)),
              leg(lift=6.0 * side, knee=8.0, side=side, spread=4.0))
    out['aim'] = aim

    stride = {'chest': rot(Z_AXIS, 8.0) @ rot(X_AXIS, -5.0)}
    limbs(stride, 'l', arm_down(-1.0, forward=-28.0, elbow=30.0), leg(lift=40.0, knee=70.0, foot=5.0))
    limbs(stride, 'r', arm_down(1.0, forward=34.0, elbow=30.0), leg(lift=-20.0, knee=12.0, foot=-18.0))
    out['stride'] = stride

    sit = {}
    for side, tag in ((-1.0, 'l'), (1.0, 'r')):
        limbs(sit, tag, arm_reach(side, (0.17 * side, 0.43, 1.20), (side * 0.6, -0.2, -0.75)),
              leg(lift=85.0, knee=90.0, foot=5.0, spread=6.0, side=side))
    out['sit'] = sit

    deep = {'head': rot(Z_AXIS, 55.0), 'spine': rot(X_AXIS, -14.0), 'chest': rot(X_AXIS, -28.0) @ rot(Z_AXIS, 25.0)}
    limbs(deep, 'l', arm_down(-1.0, forward=10.0, elbow=120.0), leg(lift=80.0, knee=120.0))
    limbs(deep, 'r', arm_down(1.0, forward=90.0, elbow=0.0), leg(lift=-10.0, knee=0.0, foot=-30.0))
    out['deep'] = deep
    return out


def set_pose(rig, pose):
    """Apply a pose given as turns of the figure's space. Each bone's own turn is the change from its
    parent's, carried into the bone's rest axes."""
    total = {}
    for name, parent, _h, _t in skeleton():
        total[name] = np.asarray(pose[name], float) if name in pose else total.get(parent, np.eye(3))
        rest = np.array(rig.data.bones[name].matrix_local.to_3x3())
        own = rest.T @ total.get(parent, np.eye(3)).T @ total[name] @ rest
        bone = rig.pose.bones[name]
        bone.rotation_mode = 'QUATERNION'
        bone.rotation_quaternion = Matrix(own.tolist()).to_quaternion()
    bpy.context.view_layer.update()


# name: (kind, camera position, target, lens in mm or width in m, direction the sun shines); the figure faces +Y
VIEWS = {
    'front': ('ORTHO', (0.0, 6.0, 0.93), (0.0, 0.0, 0.93), 2.06, (-0.30, -0.60, -0.74)),
    'back': ('ORTHO', (0.0, -6.0, 0.93), (0.0, 0.0, 0.93), 2.06, (0.30, 0.60, -0.74)),
    'side': ('ORTHO', (6.0, 0.0, 0.93), (0.0, 0.0, 0.93), 2.06, (-0.60, -0.30, -0.74)),
    'front34': ('PERSP', (1.55, 2.70, 1.50), (0.0, 0.0, 0.93), 50.0, (-0.45, -0.55, -0.70)),
    'back34': ('PERSP', (-1.35, -2.80, 1.75), (0.0, 0.0, 0.98), 50.0, (0.50, 0.50, -0.70)),
    'shoulder': ('PERSP', (0.42, -0.95, 1.66), (0.02, 0.45, 1.38), 32.0, (-0.30, 0.50, -0.80)),
    'head': ('PERSP', (0.42, 0.72, 1.74), (0.0, 0.0, 1.67), 70.0, (-0.45, -0.55, -0.70)),
    'hand': ('PERSP', (-0.95, 0.42, 0.92), (-0.62, 0.0, 1.00), 70.0, (0.50, -0.40, -0.75)),
    'palm': ('PERSP', (-0.40, 0.30, 0.74), (-0.63, 0.0, 0.99), 70.0, (-0.40, -0.40, 0.60)),
    'elbow': ('PERSP', (-1.00, 0.55, 1.30), (-0.22, 0.10, 1.20), 70.0, (0.50, -0.40, -0.75)),
    'knee': ('PERSP', (-1.05, 0.95, 1.15), (-0.09, 0.28, 0.93), 60.0, (0.50, -0.40, -0.75)),
}
SHOTS = {      # pose: views
    'rest': ('front', 'back', 'side', 'front34', 'back34', 'head', 'hand', 'palm'),
    'stand': ('back34', 'front34', 'side'),
    'aim': ('front34', 'back34', 'side', 'shoulder'),
    'stride': ('front34', 'back34', 'side'),
    'sit': ('front34', 'back34', 'side'),
    'deep': ('front34', 'back34', 'side', 'elbow', 'knee'),
}


def render(objects, out_dir, only=None):
    sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
    import render_checks

    class _Lender:       # render_checks borrows a material from the model it is shown to make its ground
        make_material = staticmethod(lambda _name: make_material('boots'))

    scene = bpy.context.scene
    cam, sun = render_checks.rig(scene, _Lender)
    render_checks.VIEWS.update(VIEWS)
    os.makedirs(out_dir, exist_ok=True)
    table = poses()
    for name, views in SHOTS.items():
        if only and name not in only:
            continue
        set_pose(objects['rig'], table[name])
        for view in views:
            tall = VIEWS[view][0] == 'ORTHO'
            path = os.path.join(os.path.abspath(out_dir), 'pilot_%s_%s.png' % (name, view))
            render_checks.shoot(scene, cam, sun, view, path, size=(600, 840) if tall else (840, 840), samples=20)
            print(path)
    set_pose(objects['rig'], {})


def main(argv):
    objects = build_scene()
    body = objects['body'].data
    print('pilot: %d triangles, %d vertices, %d bones' % (len(body.polygons), len(body.vertices), len(BONES)))
    if '--blend' in argv:
        forget_folders()
        blend = argv[argv.index('--blend') + 1]
        bpy.ops.wm.save_as_mainfile(filepath=blend)
        if os.path.exists(blend + '1'):         # Blender keeps the save before this one beside it
            os.remove(blend + '1')
    if '--glb' in argv:        # +Y up: the figure ends up facing -Z, its left side on -X
        bpy.ops.export_scene.gltf(filepath=argv[argv.index('--glb') + 1], export_format='GLB', export_yup=True,
                                  export_apply=False, export_cameras=False, export_lights=False,
                                  export_animations=False, export_skins=True)
    if '--renders' in argv:
        only = argv[argv.index('--only') + 1].split(',') if '--only' in argv else None
        render(objects, argv[argv.index('--renders') + 1], only)


if bpy is not None and __name__ == '__main__':
    main(sys.argv[sys.argv.index('--') + 1:] if '--' in sys.argv else [])
