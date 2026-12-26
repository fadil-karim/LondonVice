#!/usr/bin/env python3
"""Fetch the raw map data once and keep it in map_data/raw/.

  OSM    one bounding-box call to the OpenStreetMap API          -> soho_osm.xml
  LiDAR  Environment Agency 1 m composite DSM and DTM by WCS      -> lidar_dsm_1m.tif, lidar_dtm_1m.tif

Nothing is downloaded twice: a file that is already there is left alone.
The LiDAR service rate-limits hard, so this script asks politely: one
GetCapabilities per model (cached), one GetCoverage per model, a long wait
and at most two retries when it says 429. A refusal is written down, and
for the next 24 hours the service is not asked again unless --force-lidar
is given. If DSM and DTM rasters were put into map_data/raw/ by hand (a
TQ28SE tile, zipped or not) the service is not asked at all, and
crop_lidar.py then cuts them down to the two small files. Without LiDAR
the build falls back to floor counts and flat ground, and picks the LiDAR
up automatically the next time the files exist.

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


def note_refusal(kind: str, status: int) -> None:
    src = load_sources()
    src.setdefault("lidar_refusals", []).append({"model": kind, "utc": utc_now(), "http_status": status})
    SOURCES.write_text(json.dumps(src, indent=2) + "\n")


def hours_since_last_refusal() -> float | None:
    times = [r.get("utc", "") for r in load_sources().get("lidar_refusals", [])]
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
    have_both = all((RAW / LIDAR[k]["file"]).exists() for k in LIDAR)
    age = hours_since_last_refusal()
    if not have_both and age is not None and age < 24.0 and not args.force_lidar:
        log("LiDAR: the service refused %.1f hours ago, not asking again yet (--force-lidar to override). "
            "The build uses floor counts x 3.5 m on flat ground." % age)
        return 0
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
    else:
        log("LiDAR: not available. The build will use floor counts x 3.5 m on flat ground until "
            "lidar_dsm_1m.tif and lidar_dtm_1m.tif (or a TQ28SE DSM/DTM tile) are in map_data/raw/.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
