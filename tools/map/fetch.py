#!/usr/bin/env python3
"""Fetch the raw map data once and keep it in map_data/raw/.

  OSM    one bounding-box call to the OpenStreetMap API          -> soho_osm.xml
  LiDAR  Environment Agency 1 m composite DSM and DTM by WCS      -> lidar_dsm_1m.tif, lidar_dtm_1m.tif
         or, when that is refused, the whole 5 km tiles          -> map_data/cache/lidar_tiles/*.zip

Nothing is downloaded twice: a file that is already there is left alone.
The LiDAR is asked for in two ways. First the cut-to-size way, by WCS, which
is a few megabytes: one GetCapabilities per model (cached), one GetCoverage
per model, a long wait and at most two retries when it says 429. That
service rate-limits hard and has so far refused every request made for this
map. So when it does, the whole tiles are taken instead from the survey
download service, the same zips its web page hands out: two tiles for each
model, about 70 MB apiece, one request each with a pause between. They go
into map_data/cache/lidar_tiles/, which is not versioned, and crop_lidar.py
then cuts them down to the two small files.

A refusal either way is written down, and for the next 24 hours that way is
not tried again unless --force-lidar is given. If DSM and DTM rasters were
put into map_data/raw/ by hand (a TQ28SE tile, zipped or not) nothing is
asked for at all. Without LiDAR the build falls back to floor counts and
flat ground, and picks the LiDAR up automatically the next time the files
exist.

Every download, refusal and hand-supplied file is logged in
map_data/raw/sources.json with its URL, UTC time, size and sha256.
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

ROOT = Path(__file__).resolve().parents[2]
RAW = ROOT / "map_data" / "raw"
CACHE = ROOT / "map_data" / "cache"
SOURCES = RAW / "sources.json"

USER_AGENT = "soho-map-build/0.1 (one-off prototype data fetch)"

OSM_BBOX = (-0.1425, 51.5095, -0.1280, 51.5170)  # west, south, east, north
OSM_URL = "https://api.openstreetmap.org/api/0.6/map?bbox=%s,%s,%s,%s" % OSM_BBOX

# British National Grid rectangle for the LiDAR request (metres).
LIDAR_E = (528960, 530020)
LIDAR_N = (180480, 181480)
LIDAR = {
    "dsm": {
        "file": "lidar_dsm_1m.tif",
        "url": "https://environment.data.gov.uk/spatialdata/"
               "lidar-composite-digital-surface-model-last-return-dsm-1m/wcs",
        "title": "Environment Agency LIDAR Composite Last Return DSM 1 m",
    },
    "dtm": {
        "file": "lidar_dtm_1m.tif",
        "url": "https://environment.data.gov.uk/spatialdata/"
               "lidar-composite-digital-terrain-model-dtm-1m/wcs",
        "title": "Environment Agency LIDAR Composite DTM 1 m",
    },
}


# Whole tiles, as the survey download page hands them out. The address names the
# kilometre square at a tile's south-west corner (TQ2580 for tile TQ28se) and the answer
# is that tile's zip, e.g. lidar_composite_dtm-2022-1-TQ28se.zip. 2022 is the newest
# composite the service holds for these squares.
TILE_URL = "https://environment.data.gov.uk/tiles/collections/survey/%s/%d/1/%s?subscription-key=public"
TILE_PAGE = "https://environment.data.gov.uk/DefraDataDownload/?Mode=survey"
TILE_YEAR = 2022
TILE_COLLECTION = {"dsm": "lidar_composite_last_return_dsm", "dtm": "lidar_composite_dtm"}
TILE_DIR = CACHE / "lidar_tiles"
TILE_SIZE = 5000


def log(msg: str) -> None:
    print("[fetch] " + msg, flush=True)


def utc_now() -> str:
    return datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def sha256_of(path: Path) -> str:
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for block in iter(lambda: f.read(1 << 20), b""):
            h.update(block)
    return h.hexdigest()


def load_sources() -> dict:
    if SOURCES.exists():
        return json.loads(SOURCES.read_text())
    return {}


def record(key: str, path: Path, url: str, title: str, licence: str, when: str | None = None) -> None:
    src = load_sources()
    src[key] = {
        "file": path.name,
        "title": title,
        "url": url,
        "licence": licence,
        "downloaded_utc": when or utc_now(),
        "bytes": path.stat().st_size,
        "sha256": sha256_of(path),
    }
    SOURCES.write_text(json.dumps(src, indent=2) + "\n")


def note_refusal(kind: str, status: int, way: str = "wcs") -> None:
    src = load_sources()
    entry = {"model": kind, "utc": utc_now(), "http_status": status}
    if way != "wcs":
        entry["way"] = way
    src.setdefault("lidar_refusals", []).append(entry)
    SOURCES.write_text(json.dumps(src, indent=2) + "\n")


def hours_since_last_refusal(way: str = "wcs") -> float | None:
    """Hours since the service last refused a request made this way: "wcs" or "tiles"."""
    times = [r.get("utc", "") for r in load_sources().get("lidar_refusals", []) if r.get("way", "wcs") == way]
    best = None
    for t in times:
        try:
            when = datetime.strptime(t[:19], "%Y-%m-%dT%H:%M:%S").replace(tzinfo=timezone.utc)
        except ValueError:
            continue
        age = (datetime.now(timezone.utc) - when).total_seconds() / 3600.0
        best = age if best is None else min(best, age)
    return best


def supplied_by_hand(kind: str) -> list[Path]:
    """DSM or DTM rasters (or zips of them) that someone put into map_data/raw/."""
    out = []
    for pattern in ("*", "*/*"):
        for p in sorted(RAW.glob(pattern)):
            if p.is_file() and p.suffix.lower() in (".tif", ".tiff", ".asc", ".zip") and kind in p.name.lower() \
                    and p.name != LIDAR[kind]["file"]:
                out.append(p)
    return out


def record_supplied(paths: list[Path]) -> None:
    src = load_sources()
    changed = False
    for p in paths:
        key = "lidar_supplied_" + p.name
        if key in src and src[key].get("bytes") == p.stat().st_size:
            continue
        src[key] = {
            "file": str(p.relative_to(RAW)),
            "title": "Environment Agency LIDAR composite tile, supplied by hand",
            "url": "https://environment.data.gov.uk/DefraDataDownload/?Mode=survey",
            "licence": "OGL v3.0",
            "file_time_utc": datetime.fromtimestamp(p.stat().st_mtime, timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
            "bytes": p.stat().st_size,
            "sha256": sha256_of(p),
        }
        changed = True
    if changed:
        SOURCES.write_text(json.dumps(src, indent=2) + "\n")


def http_get(url: str, timeout: float = 300.0) -> tuple[int, bytes, str]:
    """Returns (status, body, content_type). Never raises for HTTP errors."""
    req = urllib.request.Request(url, headers={"User-Agent": USER_AGENT})
    try:
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            return resp.status, resp.read(), resp.headers.get("Content-Type", "")
    except urllib.error.HTTPError as e:
        return e.code, e.read(), e.headers.get("Content-Type", "") if e.headers else ""
    except (urllib.error.URLError, TimeoutError, OSError) as e:
        return 0, str(e).encode(), ""


def km_square(east: int, north: int) -> str:
    """Ordnance Survey name of the kilometre square whose south-west corner this is: TQ2580."""
    letters = "ABCDEFGHJKLMNOPQRSTUVWXYZ"
    e100, n100 = east // 100000, north // 100000
    first = (19 - n100) - (19 - n100) % 5 + (e100 + 10) // 5
    second = (19 - n100) * 5 % 25 + e100 % 5
    return "%s%s%02d%02d" % (letters[first], letters[second], east % 100000 // 1000, north % 100000 // 1000)


def tile_corners() -> list[tuple[int, int]]:
    """South-west corners of the 5 km tiles the map rectangle touches, west to east."""
    return [(e, n)
            for e in range(LIDAR_E[0] // TILE_SIZE * TILE_SIZE, LIDAR_E[1], TILE_SIZE)
            for n in range(LIDAR_N[0] // TILE_SIZE * TILE_SIZE, LIDAR_N[1], TILE_SIZE)]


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
    log("LiDAR %s: downloading the whole tile at %s" % (kind, square))
    TILE_DIR.mkdir(parents=True, exist_ok=True)
    part = TILE_DIR / ("%s-%s.part" % (kind, square))
    req = urllib.request.Request(url, headers={"User-Agent": USER_AGENT})
    try:
        with urllib.request.urlopen(req, timeout=180.0) as resp:
            name = attachment_name(resp.headers.get("Content-Disposition", "")) \
                or "%s-%d-1-%s.zip" % (TILE_COLLECTION[kind], TILE_YEAR, square)
            expected = int(resp.headers.get("Content-Length") or 0)
            size = 0
            with open(part, "wb") as out:
                for block in iter(lambda: resp.read(1 << 20), b""):
                    out.write(block)
                    size += len(block)
    except urllib.error.HTTPError as e:
        snippet = re.sub(r"\s+", " ", e.read()[:200].decode("utf-8", "replace"))
        log("LiDAR %s: tile %s refused (HTTP %d) %s" % (kind, square, e.code, snippet))
        note_refusal(kind, e.code, "tiles")
        return False
    except (urllib.error.URLError, TimeoutError, OSError) as e:
        log("LiDAR %s: tile %s did not arrive (%s)" % (kind, square, e))
        part.unlink(missing_ok=True)
        return False
    if (expected and size != expected) or not zipfile.is_zipfile(part):
        log("LiDAR %s: tile %s came back incomplete or is not a zip (%d bytes)" % (kind, square, size))
        part.unlink(missing_ok=True)
        return False
    dest = TILE_DIR / name
    part.replace(dest)
    src = load_sources()
    src.setdefault("lidar_tiles", {})[name] = {
        "model": kind,
        "square": square,
        "title": "%s, %d composite, whole 5 km tile" % (LIDAR[kind]["title"], TILE_YEAR),
        "url": url,
        "page": TILE_PAGE,
        "licence": "OGL v3.0",
        "downloaded_utc": utc_now(),
        "bytes": size,
        "sha256": sha256_of(dest),
        "kept_in": "map_data/cache/lidar_tiles/ (not versioned)",
    }
    SOURCES.write_text(json.dumps(src, indent=2) + "\n")
    log("LiDAR %s: saved %s (%.1f MB)" % (kind, name, size / 1048576.0))
    return True


def fetch_tiles(kinds: list[str], pause: float) -> bool:
    """Every whole tile the map touches, for these models. Stops at the first that fails."""
    asked = False
    for kind in kinds:
        for corner in tile_corners():
            if tile_on_disk(kind, km_square(*corner)) is not None:
                continue
            if asked:
                time.sleep(pause)
            asked = True
            if not fetch_tile(kind, corner):
                return False
    return True


def fetch_osm() -> bool:
    dest = RAW / "soho_osm.xml"
    if dest.exists() and dest.stat().st_size > 0:
        log("OSM: already have %s (%d bytes)" % (dest.name, dest.stat().st_size))
        if "osm" not in load_sources():
            record("osm", dest, OSM_URL, "OpenStreetMap API 0.6 map call", "ODbL 1.0")
        return True
    log("OSM: downloading " + OSM_URL)
    status, body, _ctype = http_get(OSM_URL)
    if status != 200 or not body.lstrip().startswith(b"<?xml") or b"</osm>" not in body[-200:]:
        log("OSM: download failed (HTTP %d, %d bytes)" % (status, len(body)))
        return False
    dest.write_bytes(body)
    record("osm", dest, OSM_URL, "OpenStreetMap API 0.6 map call", "ODbL 1.0")
    log("OSM: saved %d bytes" % len(body))
    return True


def coverage_id(kind: str, pause: float) -> str | None:
    """One GetCapabilities per model, cached so reruns do not ask again."""
    info = LIDAR[kind]
    cached = CACHE / ("wcs_%s_capabilities.xml" % kind)
    if cached.exists():
        text = cached.read_text(errors="replace")
    else:
        time.sleep(pause)
        url = info["url"] + "?service=WCS&version=2.0.1&request=GetCapabilities"
        status, body, _ctype = http_get(url, timeout=120)
        if status != 200:
            log("LiDAR %s: GetCapabilities refused (HTTP %d)" % (kind, status))
            return None
        text = body.decode("utf-8", "replace")
        CACHE.mkdir(parents=True, exist_ok=True)
        cached.write_text(text)
    ids = re.findall(r"<wcs:CoverageId>([^<]+)</wcs:CoverageId>", text)
    for cid in ids:
        if "Elevation" in cid:
            return cid
    for cid in ids:
        if "Hillshade" not in cid:
            return cid
    log("LiDAR %s: no elevation coverage listed" % kind)
    return None


def fetch_lidar(kind: str, initial_wait: float, retries: int, waits: list[float], pause: float) -> bool:
    info = LIDAR[kind]
    dest = RAW / info["file"]
    if dest.exists() and dest.stat().st_size > 0:
        log("LiDAR %s: already have %s" % (kind, dest.name))
        if ("lidar_" + kind) not in load_sources():
            record("lidar_" + kind, dest, info["url"], info["title"], "OGL v3.0")
        return True
    cid = coverage_id(kind, pause)
    if cid is None:
        return False
    url = (info["url"] + "?service=WCS&version=2.0.1&request=GetCoverage&coverageId=" + cid
           + "&format=image/tiff&subset=E(%d,%d)&subset=N(%d,%d)" % (LIDAR_E + LIDAR_N))
    if initial_wait > 0:
        log("LiDAR %s: waiting %.0f s before asking" % (kind, initial_wait))
        time.sleep(initial_wait)
    attempt = 0
    while True:
        log("LiDAR %s: GetCoverage (attempt %d)" % (kind, attempt + 1))
        status, body, ctype = http_get(url)
        if status == 200 and body[:4] in (b"II*\x00", b"MM\x00*"):
            dest.write_bytes(body)
            record("lidar_" + kind, dest, url, info["title"], "OGL v3.0")
            log("LiDAR %s: saved %d bytes" % (kind, len(body)))
            return True
        snippet = re.sub(r"\s+", " ", body[:200].decode("utf-8", "replace"))
        log("LiDAR %s: refused (HTTP %d, %s) %s" % (kind, status, ctype, snippet))
        note_refusal(kind, status)
        if attempt >= retries:
            return False
        wait = waits[min(attempt, len(waits) - 1)]
        log("LiDAR %s: waiting %.0f s before retry %d of %d" % (kind, wait, attempt + 1, retries))
        time.sleep(wait)
        attempt += 1


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--skip-lidar", action="store_true", help="only fetch OSM")
    ap.add_argument("--retries", type=int, default=2, help="retries per LiDAR model after a refusal (default 2)")
    ap.add_argument("--initial-wait", type=float, default=0.0, help="seconds to wait before the first LiDAR request")
    ap.add_argument("--waits", type=str, default="75,240", help="seconds to wait before each retry")
    ap.add_argument("--pause", type=float, default=20.0, help="seconds between separate requests to the LiDAR service")
    ap.add_argument("--force-lidar", action="store_true",
                    help="ask the LiDAR service even if it refused within the last 24 hours")
    args = ap.parse_args()

    RAW.mkdir(parents=True, exist_ok=True)
    ok_osm = fetch_osm()
    if not ok_osm:
        log("no OSM data: the build cannot run without it")
        return 2
    if args.skip_lidar:
        return 0
    by_hand = {k: supplied_by_hand(k) for k in LIDAR}
    if by_hand["dsm"] and by_hand["dtm"]:
        record_supplied(by_hand["dsm"] + by_hand["dtm"])
        log("LiDAR: using the rasters already in map_data/raw/ (%s)"
            % ", ".join(p.name for p in by_hand["dsm"] + by_hand["dtm"]))
        return 0
    have_both = all((RAW / LIDAR[k]["file"]).exists() and (RAW / LIDAR[k]["file"]).stat().st_size > 0 for k in LIDAR)
    if have_both:
        log("LiDAR: already have %s" % " and ".join(LIDAR[k]["file"] for k in LIDAR))
        return 0
    missing = [k for k in LIDAR if not (RAW / LIDAR[k]["file"]).exists()]
    squares = [km_square(*c) for c in tile_corners()]
    if all(tile_on_disk(k, sq) is not None for k in missing for sq in squares):
        log("LiDAR: the whole tiles are already in map_data/cache/lidar_tiles/")
        return 0

    # The cut-to-size way first: it asks the service for megabytes, not hundreds of them.
    age = hours_since_last_refusal("wcs")
    if age is not None and age < 24.0 and not args.force_lidar:
        log("LiDAR: the cut-to-size service refused %.1f hours ago, not asking it again yet "
            "(--force-lidar to override)" % age)
    else:
        waits = [float(w) for w in args.waits.split(",") if w.strip()]
        ok_dsm = fetch_lidar("dsm", args.initial_wait, args.retries, waits, args.pause)
        ok_dtm = False
        if ok_dsm:
            if not (RAW / LIDAR["dtm"]["file"]).exists():
                time.sleep(args.pause)
            ok_dtm = fetch_lidar("dtm", 0.0, args.retries, waits, args.pause)
        else:
            log("LiDAR dtm: not asked, because the DSM was refused (staying gentle with the service)")
        if ok_dsm and ok_dtm:
            log("LiDAR: both models saved")
            return 0
        missing = [k for k in LIDAR if not (RAW / LIDAR[k]["file"]).exists()]
        time.sleep(args.pause)

    # Then the whole tiles.
    age = hours_since_last_refusal("tiles")
    if age is not None and age < 24.0 and not args.force_lidar:
        log("LiDAR: the tile download refused %.1f hours ago, not asking it again yet "
            "(--force-lidar to override)" % age)
    elif fetch_tiles(missing, args.pause):
        log("LiDAR: the whole tiles are in map_data/cache/lidar_tiles/; crop_lidar.py cuts them to size")
        return 0
    log("LiDAR: not available. The build will use floor counts x 3.5 m on flat ground until "
        "lidar_dsm_1m.tif and lidar_dtm_1m.tif (or a TQ28SE DSM/DTM tile) are in map_data/raw/.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
