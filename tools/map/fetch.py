#!/usr/bin/env python3
"""Fetch the raw map data once and keep it in map_data/cache/, which is not versioned.

  Streets and buildings   OpenStreetMap: the Greater London extract kept by OpenStreetMap
                          France, one file of about 150 MB        -> map_data/cache/osm/
  Ground and roof heights the Environment Agency's 1 m LiDAR composite of 2022, terrain
                          model and last-return surface model: every whole 5 km tile the
                          map touches, about 70 MB each           -> map_data/cache/lidar_tiles/

Nothing is downloaded twice: a file that is already there, whole, is left alone. The
tiles are the same zips the survey's download page hands out, one request each with a
pause between. The survey also has a service that cuts a rectangle to size; it has
refused every request made for this map, so it is not asked.

Every download is written down in map_data/raw/sources.json with its address, the time
in UTC, its size and its sha256. That file is versioned; the downloads are not.

    python3 tools/map/fetch.py            # whatever is missing
    python3 tools/map/fetch.py --list     # what the map needs and what is there
"""
from __future__ import annotations

import argparse
import hashlib
import json
import re
import sys
import time
import urllib.error
import urllib.request
import zipfile
from datetime import datetime, timezone
from pathlib import Path

import common

ROOT = Path(__file__).resolve().parents[2]
RAW = ROOT / "map_data" / "raw"
CACHE = ROOT / "map_data" / "cache"
SOURCES = RAW / "sources.json"

USER_AGENT = "map-build/0.2 (one-off data fetch for a map build)"

# The streets. OpenStreetMap France cuts an extract of Greater London from the planet every
# day; beside it are its md5 and the time its data is of.
OSM_URL = "https://download.openstreetmap.fr/extracts/europe/united_kingdom/england/greater_london.osm.pbf"
OSM_STATE_URL = "https://download.openstreetmap.fr/extracts/europe/united_kingdom/england/greater_london.state.txt"
OSM_PAGE = "https://download.openstreetmap.fr/extracts/europe/united_kingdom/england/"

# The heights. Whole tiles, as the survey download page hands them out. The address names the
# kilometre square at a tile's south-west corner (TQ2580 for tile TQ28se) and the answer is
# that tile's zip, e.g. lidar_composite_dtm-2022-1-TQ28se.zip. 2022 is the newest composite
# the service holds for these squares.
TILE_URL = "https://environment.data.gov.uk/tiles/collections/survey/%s/%d/1/%s?subscription-key=public"
TILE_PAGE = "https://environment.data.gov.uk/DefraDataDownload/?Mode=survey"
TILE_YEAR = 2022
TILE_COLLECTION = {"dsm": "lidar_composite_last_return_dsm", "dtm": "lidar_composite_dtm"}
TILE_TITLE = {"dsm": "Environment Agency LIDAR Composite Last Return DSM 1 m",
              "dtm": "Environment Agency LIDAR Composite DTM 1 m"}
TILE_DIR = CACHE / "lidar_tiles"
TILE_SIZE = 5000


def log(msg: str) -> None:
    print("[fetch] " + msg, flush=True)


def utc_now() -> str:
    return datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def digest_of(path: Path, kind: str = "sha256") -> str:
    h = hashlib.new(kind)
    with open(path, "rb") as f:
        for block in iter(lambda: f.read(1 << 20), b""):
            h.update(block)
    return h.hexdigest()


def load_sources() -> dict:
    if SOURCES.exists():
        return json.loads(SOURCES.read_text())
    return {}


def save_sources(src: dict) -> None:
    RAW.mkdir(parents=True, exist_ok=True)
    SOURCES.write_text(json.dumps(src, indent=2) + "\n")


def download(url: str, part: Path, timeout: float = 180.0) -> tuple[int, str, str]:
    """One request, written to `part`. Returns (bytes written, the name the download offers,
    what went wrong); nothing is left behind unless it arrived whole."""
    part.parent.mkdir(parents=True, exist_ok=True)
    req = urllib.request.Request(url, headers={"User-Agent": USER_AGENT})
    try:
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            offered = resp.headers.get("Content-Disposition", "")
            expected = int(resp.headers.get("Content-Length") or 0)
            size = 0
            with open(part, "wb") as out:
                for block in iter(lambda: resp.read(1 << 20), b""):
                    out.write(block)
                    size += len(block)
    except urllib.error.HTTPError as e:
        part.unlink(missing_ok=True)
        return 0, "", "HTTP %d %s" % (e.code, re.sub(r"\s+", " ", e.read()[:200].decode("utf-8", "replace")))
    except (urllib.error.URLError, TimeoutError, OSError) as e:
        part.unlink(missing_ok=True)
        return 0, "", str(e)
    if expected and size != expected:
        part.unlink(missing_ok=True)
        return 0, "", "%d bytes arrived of %d" % (size, expected)
    return size, offered, ""


def small_text(url: str) -> str:
    req = urllib.request.Request(url, headers={"User-Agent": USER_AGENT})
    try:
        with urllib.request.urlopen(req, timeout=60.0) as resp:
            return resp.read(4096).decode("utf-8", "replace")
    except (urllib.error.URLError, TimeoutError, OSError):
        return ""


# ---- the streets ----------------------------------------------------------------------------

def osm_on_disk() -> bool:
    rec = load_sources().get("osm_extract", {})
    path = common.OSM_EXTRACT
    return path.is_file() and path.stat().st_size > 0 and path.stat().st_size == rec.get("bytes")


def fetch_osm() -> bool:
    dest = common.OSM_EXTRACT
    if osm_on_disk():
        log("streets: already have %s (%.0f MB)" % (dest.name, dest.stat().st_size / 1048576.0))
        return True
    if not dest.is_file() or dest.stat().st_size == 0:
        log("streets: downloading " + OSM_URL)
        part = dest.with_name(dest.name + ".part")
        size, _offered, wrong = download(OSM_URL, part, timeout=600.0)
        if wrong:
            log("streets: the extract did not arrive (%s)" % wrong)
            return False
        stated = small_text(OSM_URL + ".md5").split()
        if stated and re.fullmatch(r"[0-9a-f]{32}", stated[0]) and stated[0] != digest_of(part, "md5"):
            log("streets: the extract is not the file its md5 describes; not kept")
            part.unlink(missing_ok=True)
            return False
        part.replace(dest)
    # The time the data is of: the extract's own state file, kept beside it.
    state_path = dest.with_name("greater_london.state.txt")
    if not state_path.is_file():
        text = small_text(OSM_STATE_URL)
        if "timestamp=" in text:
            state_path.write_text(text)
    stamp = ""
    if state_path.is_file():
        found = re.search(r"timestamp=([0-9TZ:\\-]+)", state_path.read_text())
        stamp = found.group(1).replace("\\", "") if found else ""
    src = load_sources()
    src["osm_extract"] = {
        "file": dest.name,
        "title": "OpenStreetMap data, the Greater London extract kept by OpenStreetMap France",
        "url": OSM_URL,
        "page": OSM_PAGE,
        "licence": "ODbL 1.0, (c) OpenStreetMap contributors",
        "data_of_utc": stamp,
        "downloaded_utc": datetime.fromtimestamp(dest.stat().st_mtime, timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "bytes": dest.stat().st_size,
        "md5": digest_of(dest, "md5"),
        "sha256": digest_of(dest),
        "kept_in": "map_data/cache/osm/ (not versioned)",
    }
    save_sources(src)
    log("streets: %s, %.0f MB, data of %s" % (dest.name, dest.stat().st_size / 1048576.0, stamp or "an unknown time"))
    return True


# ---- the heights ----------------------------------------------------------------------------

def km_square(east: int, north: int) -> str:
    """Ordnance Survey name of the kilometre square whose south-west corner this is: TQ2580."""
    letters = "ABCDEFGHJKLMNOPQRSTUVWXYZ"
    e100, n100 = east // 100000, north // 100000
    first = (19 - n100) - (19 - n100) % 5 + (e100 + 10) // 5
    second = (19 - n100) * 5 % 25 + e100 % 5
    return "%s%s%02d%02d" % (letters[first], letters[second], east % 100000 // 1000, north % 100000 // 1000)


def tile_corners(area: common.Area) -> list[tuple[int, int]]:
    """South-west corners of the 5 km tiles the map touches, with the strip round it that
    the build looks at, west to east."""
    x0, n0, x1, n1 = area.full_rect()
    e0, e1 = x0 + common.ORIGIN_E - common.MARGIN, x1 + common.ORIGIN_E + common.MARGIN
    s0, s1 = n0 + common.ORIGIN_N - common.MARGIN, n1 + common.ORIGIN_N + common.MARGIN
    return [(e, n)
            for e in range(int(e0) // TILE_SIZE * TILE_SIZE, int(e1) + 1, TILE_SIZE)
            for n in range(int(s0) // TILE_SIZE * TILE_SIZE, int(s1) + 1, TILE_SIZE)]


def tile_on_disk(kind: str, square: str) -> Path | None:
    """The zip downloaded earlier for this model and square, if it is still there whole."""
    for name, rec in load_sources().get("lidar_tiles", {}).items():
        path = TILE_DIR / name
        if rec.get("model") == kind and rec.get("square") == square and path.is_file() \
                and path.stat().st_size == rec.get("bytes"):
            return path
    return None


def attachment_name(header: str) -> str | None:
    """The file name a download offers, if it is a plain zip name and nothing else."""
    found = re.search(r'filename="?([^";]+)"?', header or "")
    name = Path(found.group(1).strip()).name if found else ""
    return name if re.fullmatch(r"[A-Za-z0-9._-]{1,120}\.zip", name) else None


def fetch_tile(kind: str, corner: tuple[int, int]) -> bool:
    """One request for one whole tile, written to map_data/cache/lidar_tiles/."""
    square = km_square(*corner)
    url = TILE_URL % (TILE_COLLECTION[kind], TILE_YEAR, square)
    log("heights, %s: downloading the whole tile at %s" % (kind, square))
    part = TILE_DIR / ("%s-%s.part" % (kind, square))
    size, offered, wrong = download(url, part)
    if wrong:
        log("heights, %s: tile %s did not arrive (%s)" % (kind, square, wrong))
        return False
    if not zipfile.is_zipfile(part):
        log("heights, %s: tile %s is not a zip (%d bytes); not kept" % (kind, square, size))
        part.unlink(missing_ok=True)
        return False
    name = attachment_name(offered) or "%s-%d-1-%s.zip" % (TILE_COLLECTION[kind], TILE_YEAR, square)
    dest = TILE_DIR / name
    part.replace(dest)
    src = load_sources()
    src.setdefault("lidar_tiles", {})[name] = {
        "model": kind,
        "square": square,
        "title": "%s, %d composite, whole 5 km tile" % (TILE_TITLE[kind], TILE_YEAR),
        "url": url,
        "page": TILE_PAGE,
        "licence": "OGL v3.0",
        "downloaded_utc": utc_now(),
        "bytes": size,
        "sha256": digest_of(dest),
        "kept_in": "map_data/cache/lidar_tiles/ (not versioned)",
    }
    save_sources(src)
    log("heights, %s: saved %s (%.1f MB)" % (kind, name, size / 1048576.0))
    return True


def fetch_tiles(area: common.Area, pause: float) -> bool:
    """Every whole tile the map touches, both models. Gives up after three that fail."""
    asked = False
    failed = 0
    for corner in tile_corners(area):
        for kind in ("dtm", "dsm"):
            if tile_on_disk(kind, km_square(*corner)) is not None:
                continue
            if asked:
                time.sleep(pause)
            asked = True
            if not fetch_tile(kind, corner):
                failed += 1
                if failed >= 3:
                    log("heights: three tiles failed; stopping")
                    return False
                time.sleep(max(pause, 60.0))
    return failed == 0


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--area", type=str, default="", help="i0:i1,j0:j1[,ring] in tiles, as for build.py; the whole map if not given")
    ap.add_argument("--pause", type=float, default=12.0, help="seconds between requests to the survey's download service")
    ap.add_argument("--list", action="store_true", help="say what the map needs and what is there; download nothing")
    args = ap.parse_args()
    area = common.parse_area(args.area) if args.area else common.LONDON

    if args.list:
        log("streets: %s %s" % (common.OSM_EXTRACT.name, "is there" if osm_on_disk() else "is missing"))
        for corner in tile_corners(area):
            for kind in ("dtm", "dsm"):
                path = tile_on_disk(kind, km_square(*corner))
                log("heights, %s: %s %s" % (kind, km_square(*corner), "is there as " + path.name if path else "is missing"))
        return 0
    if not fetch_osm():
        log("no street data: the build cannot run without it")
        return 2
    if not fetch_tiles(area, args.pause):
        log("the survey tiles are not all there: the build cannot run without them")
        return 2
    log("everything the map is built from is in map_data/cache/")
    return 0


if __name__ == "__main__":
    sys.exit(main())
