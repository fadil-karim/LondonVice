"""Shared paths, the world frame and the WGS84 -> British National Grid conversion.

World frame (the contract with the game):
    X = east, Y = up, Z = south (north is -Z), metres.
    Origin at BNG (529490, 180980).
    x = E - 529490,  z = -(N - 180980),  y = elevation AOD - base_elevation.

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

ORIGIN_E = 529490.0
ORIGIN_N = 180980.0

# The LiDAR rectangle (British National Grid, metres). The ground mesh covers it.
RECT_E = (528960.0, 530020.0)
RECT_N = (180480.0, 181480.0)
RECT_X = (RECT_E[0] - ORIGIN_E, RECT_E[1] - ORIGIN_E)   # (-530, 530)
RECT_NN = (RECT_N[0] - ORIGIN_N, RECT_N[1] - ORIGIN_N)  # (-500, 500)

# The OSM request box (west, south, east, north) in WGS84 degrees.
OSM_BBOX = (-0.1425, 51.5095, -0.1280, 51.5170)

# Difference between OSTN15 and the 7-parameter Helmert that pyproj uses when
# the OSTN15 grid file is not installed, measured across this square kilometre
# (it varies by under 1 cm here). Only used when the "osgb" package is missing.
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
