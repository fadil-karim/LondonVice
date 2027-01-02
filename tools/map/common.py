"""Shared paths, the world frame and the WGS84 -> British National Grid conversion.

World frame (the contract with the game):
    X = east, Y = up, Z = south (north is -Z), metres.
    Origin at BNG (529490, 180980).
    x = E - 529490,  z = -(N - 180980),  y = metres above sea level (Ordnance Datum).

Inside the Python pipeline everything is done in a "plan" frame (x, n) with
n = N - 180980 pointing north, so polygons keep their usual orientation.
z = -n is applied only when files are written.
"""
from __future__ import annotations

import math
import warnings
from pathlib import Path

import numpy as np

ROOT = Path(__file__).resolve().parents[2]
RAW = ROOT / "map_data" / "raw"
CACHE = ROOT / "map_data" / "cache"
BUILT = ROOT / "map_data" / "built"
OUT = ROOT / "out"
OSM_EXTRACT = CACHE / "osm" / "greater_london.osm.pbf"

ORIGIN_E = 529490.0
ORIGIN_N = 180980.0

# ---- the map's area -------------------------------------------------------------------------
#
# The map is built and loaded in square tiles. Tile (i, j) covers British National Grid
# eastings 512 i to 512 (i + 1) and northings 512 j to 512 (j + 1), so a tile's name never
# changes when the map grows. The ground is cut on an 8 m grid and chunked every 64 m, both
# counted from the grid's own zero as well, and 512 = 8 x 64, so every tile edge is a line the
# ground already bends on.
TILE = 512.0


class Area:
    """Which tiles are built. `play` is the part that can be driven and walked in; `ring` tiles
    beyond it are scenery: buildings and plain ground, so the city does not stop in view."""

    def __init__(self, i0: int, i1: int, j0: int, j1: int, ring: int = 2):
        self.i0, self.i1, self.j0, self.j1, self.ring = i0, i1, j0, j1, ring

    def play_tiles(self) -> list:
        return [(i, j) for j in range(self.j0, self.j1 + 1) for i in range(self.i0, self.i1 + 1)]

    def all_tiles(self) -> list:
        r = self.ring
        return [(i, j) for j in range(self.j0 - r, self.j1 + r + 1) for i in range(self.i0 - r, self.i1 + r + 1)]

    def is_play(self, i: int, j: int) -> bool:
        return self.i0 <= i <= self.i1 and self.j0 <= j <= self.j1

    def play_rect(self) -> tuple:
        """(x0, n0, x1, n1) of the playable tiles in the plan frame."""
        return (self.i0 * TILE - ORIGIN_E, self.j0 * TILE - ORIGIN_N,
                (self.i1 + 1) * TILE - ORIGIN_E, (self.j1 + 1) * TILE - ORIGIN_N)

    def full_rect(self) -> tuple:
        r = self.ring
        return ((self.i0 - r) * TILE - ORIGIN_E, (self.j0 - r) * TILE - ORIGIN_N,
                (self.i1 + 1 + r) * TILE - ORIGIN_E, (self.j1 + 1 + r) * TILE - ORIGIN_N)

    def describe(self) -> dict:
        x0, n0, x1, n1 = self.play_rect()
        return {"tile_m": TILE, "i": [self.i0, self.i1], "j": [self.j0, self.j1], "ring": self.ring,
                "play_rect_bng": [x0 + ORIGIN_E, n0 + ORIGIN_N, x1 + ORIGIN_E, n1 + ORIGIN_N],
                "play_km2": round((x1 - x0) * (n1 - n0) / 1e6, 2)}


# Central London: from the west side of Kensington Gardens to Whitechapel and Tower Bridge,
# and from the top of Regent's Park to the river's reach below Battersea Power Station.
LONDON = Area(1026, 1044, 346, 359, ring=2)

# How far inside the playable tiles the cordon stands, so that there is road to see past the tape.
BOUNDARY_INSET = 96.0
# Roads and buildings are worked out this far beyond the tiles that need them.
MARGIN = 160.0


def tile_rect(i: int, j: int) -> tuple:
    """(x0, n0, x1, n1) of a tile in the plan frame."""
    return (i * TILE - ORIGIN_E, j * TILE - ORIGIN_N, (i + 1) * TILE - ORIGIN_E, (j + 1) * TILE - ORIGIN_N)


def tile_of(x: float, n: float) -> tuple:
    return (int(math.floor((x + ORIGIN_E) / TILE)), int(math.floor((n + ORIGIN_N) / TILE)))


def tile_name(i: int, j: int) -> str:
    return "%d_%d" % (i, j)


def parse_area(text: str) -> Area:
    """"i0:i1,j0:j1[,ring]" -> Area, for building part of the map while working on the builder."""
    parts = text.split(",")
    i0, i1 = (int(v) for v in parts[0].split(":"))
    j0, j1 = (int(v) for v in parts[1].split(":"))
    return Area(i0, i1, j0, j1, ring=int(parts[2]) if len(parts) > 2 else 2)


# Difference between OSTN15 and the 7-parameter Helmert that pyproj uses when
# the OSTN15 grid file is not installed, measured in Soho. It varies by under
# 1 cm across that square kilometre and by up to 0.18 m across the whole map,
# which is less than the streets are moved to sit on the survey (align.py), so
# a build without "osgb" comes out a little different and no worse. Only used
# when the "osgb" package is missing.
HELMERT_MINUS_OSTN15 = (1.745, 0.215)

_converter = None
CONVERTER_NAME = ""


def _make_converter():
    global CONVERTER_NAME
    try:
        import osgb  # bundles the OSTN15 shift grid, pure Python

        def conv(lat: float, lon: float) -> tuple[float, float]:
            return osgb.ll_to_grid(lat, lon)

        CONVERTER_NAME = "osgb (OSTN15)"
        return conv
    except Exception:
        pass
    import pyproj

    with warnings.catch_warnings():
        warnings.simplefilter("ignore")
        tr = pyproj.Transformer.from_crs("EPSG:4326", "EPSG:27700", always_xy=True)

    def conv(lat: float, lon: float) -> tuple[float, float]:
        e, n = tr.transform(lon, lat)
        return e - HELMERT_MINUS_OSTN15[0], n - HELMERT_MINUS_OSTN15[1]

    CONVERTER_NAME = "pyproj Helmert + local OSTN15 correction"
    return conv


def ll_to_plan(lat: float, lon: float) -> tuple[float, float]:
    """WGS84 degrees -> plan frame (x east, n north) in metres."""
    global _converter
    if _converter is None:
        _converter = _make_converter()
    e, n = _converter(lat, lon)
    return e - ORIGIN_E, n - ORIGIN_N


class Projection:
    """WGS84 -> plan frame for many points at once.

    The exact conversion (OSTN15) is pure Python and takes tens of microseconds a point, which
    is minutes for the millions of points in a city. It is smooth, so it is worked out exactly
    on a lattice a thousandth of a degree apart and read off between the lattice points. The
    two agree to about a millimetre, which is what the exact conversion is rounded to
    (fit() measures it)."""

    STEP = 0.001

    def __init__(self, west: float, south: float, east: float, north: float):
        self.lon0 = math.floor(west / self.STEP) * self.STEP
        self.lat0 = math.floor(south / self.STEP) * self.STEP
        self.nx = int(math.ceil((east - self.lon0) / self.STEP)) + 2
        self.ny = int(math.ceil((north - self.lat0) / self.STEP)) + 2
        self.gx = np.zeros((self.ny, self.nx))
        self.gn = np.zeros((self.ny, self.nx))
        for r in range(self.ny):
            for c in range(self.nx):
                self.gx[r, c], self.gn[r, c] = ll_to_plan(self.lat0 + r * self.STEP, self.lon0 + c * self.STEP)

    def plan(self, lat, lon):
        lat = np.asarray(lat, dtype=np.float64)
        lon = np.asarray(lon, dtype=np.float64)
        fc = (lon - self.lon0) / self.STEP
        fr = (lat - self.lat0) / self.STEP
        c = np.clip(np.floor(fc).astype(np.int64), 0, self.nx - 2)
        r = np.clip(np.floor(fr).astype(np.int64), 0, self.ny - 2)
        tc, tr = fc - c, fr - r
        out = []
        for g in (self.gx, self.gn):
            south = g[r, c] * (1 - tc) + g[r, c + 1] * tc
            north = g[r + 1, c] * (1 - tc) + g[r + 1, c + 1] * tc
            out.append(south * (1 - tr) + north * tr)
        return out[0], out[1]

    def fit(self, samples: int = 400) -> float:
        """Largest distance, in metres, between this and the exact conversion at random points."""
        rng = np.random.default_rng(7)
        lat = self.lat0 + rng.random(samples) * (self.ny - 2) * self.STEP
        lon = self.lon0 + rng.random(samples) * (self.nx - 2) * self.STEP
        x, n = self.plan(lat, lon)
        worst = 0.0
        for k in range(samples):
            ex, en = ll_to_plan(float(lat[k]), float(lon[k]))
            worst = max(worst, math.hypot(ex - x[k], en - n[k]))
        return worst


def plan_to_ll(x: float, n: float) -> tuple[float, float]:
    """Plan frame -> WGS84 (lat, lon). Only used to say which part of the world to read."""
    import osgb

    return osgb.grid_to_ll(x + ORIGIN_E, n + ORIGIN_N)


def heading_deg(dx: float, dn: float) -> float:
    """Compass heading, degrees clockwise from north, of a plan-frame direction."""
    return math.degrees(math.atan2(dx, dn)) % 360.0


def hash01(*keys) -> float:
    """Deterministic pseudo-random number in [0, 1) from integers/strings."""
    h = 2166136261
    for k in keys:
        for ch in str(k).encode():
            h = ((h ^ ch) * 16777619) & 0xFFFFFFFF
        h = ((h ^ 0x9E) * 16777619) & 0xFFFFFFFF
    h ^= h >> 15
    h = (h * 2246822519) & 0xFFFFFFFF
    h ^= h >> 13
    h = (h * 3266489917) & 0xFFFFFFFF
    h ^= h >> 16
    return h / 4294967296.0


def write_json(path: Path, data, indent=None) -> None:
    import json

    path.parent.mkdir(parents=True, exist_ok=True)
    with open(path, "w") as f:
        json.dump(data, f, indent=indent, separators=None if indent else (",", ":"))
        f.write("\n")


def r2(v: float) -> float:
    return round(float(v), 2)


def r3(v: float) -> float:
    return round(float(v), 3)
