"""Environment Agency 1 m LiDAR: read whatever DSM/DTM rasters are in
map_data/raw/, crop them to the map rectangle and answer height questions.

Accepted inputs (the first that exists wins, several tiles are mosaicked):
    lidar_dsm_1m.tif / lidar_dtm_1m.tif     written by fetch.py (WCS GeoTIFF) or by
                                            crop_lidar.py (cut from hand-supplied tiles)
    any *.tif, *.tiff or *.asc in map_data/raw/ (also one folder deep) whose
    file name contains "dsm" or "dtm", e.g. the TQ28SE composite tiles from
    the Defra survey download page. A *.zip holding such files is unpacked
    into map_data/cache/lidar_unzipped/ first.

If either model is missing the caller gets None and builds on flat ground
with floor counts for heights.
"""
from __future__ import annotations

from pathlib import Path

import numpy as np

from common import CACHE, RAW, RECT_E, RECT_N, ORIGIN_E, ORIGIN_N

W = int(RECT_E[1] - RECT_E[0])   # 1060 columns, west -> east
H = int(RECT_N[1] - RECT_N[0])   # 1000 rows, north -> south


def _read_geotiff(path: Path):
    import tifffile

    with tifffile.TiffFile(path) as tif:
        page = tif.pages[0]
        data = page.asarray().astype(np.float32)
        if data.ndim == 3:
            data = data[..., 0]
        tags = page.tags
        scale = tags["ModelPixelScaleTag"].value
        tie = tags["ModelTiepointTag"].value
        nodata = None
        if "GDAL_NODATA" in tags:
            try:
                nodata = float(str(tags["GDAL_NODATA"].value).strip().strip("\x00"))
            except ValueError:
                nodata = None
        point_raster = False
        if "GeoKeyDirectoryTag" in tags:
            keys = list(tags["GeoKeyDirectoryTag"].value)
            for i in range(4, len(keys) - 3, 4):
                if keys[i] == 1025 and keys[i + 3] == 2:      # GTRasterTypeGeoKey = RasterPixelIsPoint
                    point_raster = True
    cell = float(scale[0])
    west = float(tie[3]) - float(tie[0]) * cell
    north = float(tie[4]) + float(tie[1]) * float(scale[1])
    if point_raster:                                          # the tie point is a cell centre, not its corner
        west -= cell / 2.0
        north += float(scale[1]) / 2.0
    if nodata is not None:
        data[data == nodata] = np.nan
    data[(data < -100.0) | (data > 2000.0)] = np.nan
    return data, west, north, cell


def _read_asc(path: Path):
    header = {}
    with open(path) as f:
        for _ in range(6):
            pos = f.tell()
            line = f.readline().split()
            if len(line) == 2 and line[0].lower() in (
                    "ncols", "nrows", "xllcorner", "yllcorner", "xllcenter", "yllcenter",
                    "cellsize", "nodata_value"):
                header[line[0].lower()] = float(line[1])
            else:
                f.seek(pos)
                break
        data = np.loadtxt(f, dtype=np.float32)
    cell = header["cellsize"]
    nrows = int(header["nrows"])
    if "xllcorner" in header:
        west = header["xllcorner"]
        south = header["yllcorner"]
    else:
        west = header["xllcenter"] - cell / 2
        south = header["yllcenter"] - cell / 2
    north = south + nrows * cell
    nodata = header.get("nodata_value", -9999.0)
    data[data == nodata] = np.nan
    data[(data < -100.0) | (data > 2000.0)] = np.nan
    return data, west, north, cell


RASTER_SUFFIXES = (".tif", ".tiff", ".asc")


def _unzip(zip_path: Path, kind: str) -> list[Path]:
    """Unpack the rasters of one model from a downloaded tile archive. Returns the unpacked paths."""
    import zipfile

    out = []
    try:
        with zipfile.ZipFile(zip_path) as z:
            for info in z.infolist():
                name = Path(info.filename).name            # never trust folders inside an archive
                if info.is_dir() or Path(name).suffix.lower() not in RASTER_SUFFIXES:
                    continue
                if kind not in name.lower() and kind not in zip_path.name.lower():
                    continue
                target = CACHE / "lidar_unzipped" / zip_path.stem / name
                if (not target.exists() or target.stat().st_size != info.file_size
                        or target.stat().st_mtime < zip_path.stat().st_mtime):
                    target.parent.mkdir(parents=True, exist_ok=True)
                    with z.open(info) as src, open(target, "wb") as dst:
                        while True:
                            block = src.read(1 << 20)
                            if not block:
                                break
                            dst.write(block)
                out.append(target)
    except (zipfile.BadZipFile, OSError) as exc:
        print("[lidar] skipping %s: %s" % (zip_path.name, exc))
    return out


def _candidates(kind: str, everything: bool = False) -> list[Path]:
    """The rasters to read for one model. The cut-to-size file wins outright; `everything` also
    lists the tiles beside it (crop_lidar.py uses that to merge a later tile in)."""
    exact = RAW / ("lidar_%s_1m.tif" % kind)
    have_exact = exact.exists() and exact.stat().st_size > 1024
    if have_exact and not everything:
        return [exact]
    other = "dtm" if kind == "dsm" else "dsm"
    found = [exact] if have_exact else []
    for pattern in ("*", "*/*"):
        for p in sorted(RAW.glob(pattern)):
            if not p.is_file() or p == exact:
                continue
            low = p.name.lower()
            if p.suffix.lower() in RASTER_SUFFIXES and kind in low:
                found.append(p)
            elif p.suffix.lower() == ".zip" and other not in low:
                found.extend(_unzip(p, kind))
    return found


def _mosaic(paths: list[Path]):
    """Paste every raster that overlaps the rectangle into a 1 m grid."""
    grid = np.full((H, W), np.nan, dtype=np.float32)
    used = []
    # centres of our cells in BNG
    ce = RECT_E[0] + 0.5 + np.arange(W)
    cn = RECT_N[1] - 0.5 - np.arange(H)
    for p in paths:
        try:
            data, west, north, cell = _read_asc(p) if p.suffix.lower() == ".asc" else _read_geotiff(p)
        except Exception as exc:  # unreadable or not a georeferenced raster
            print("[lidar] skipping %s: %s" % (p.name, exc))
            continue
        cols = np.floor((ce - west) / cell).astype(int)
        rows = np.floor((north - cn) / cell).astype(int)
        okc = (cols >= 0) & (cols < data.shape[1])
        okr = (rows >= 0) & (rows < data.shape[0])
        if not okc.any() or not okr.any():
            continue
        sub = data[np.ix_(rows[okr], cols[okc])]
        target = grid[np.ix_(np.where(okr)[0], np.where(okc)[0])]
        fill = np.isnan(target) & ~np.isnan(sub)
        target[fill] = sub[fill]
        grid[np.ix_(np.where(okr)[0], np.where(okc)[0])] = target
        used.append(p.name)
    return grid, used


class Lidar:
    """dsm, dtm: float32 [row, col], row 0 = northern edge, NaN = no data."""

    def __init__(self, dsm: np.ndarray, dtm: np.ndarray, files: list[str]):
        self.dsm = dsm
        self.dtm = dtm
        self.files = files
        self.coverage = float(np.mean(~np.isnan(dsm) & ~np.isnan(dtm)))

    # plan frame <-> raster index
    @staticmethod
    def col_of(x):
        return np.floor(np.asarray(x) + ORIGIN_E - RECT_E[0]).astype(int)

    @staticmethod
    def row_of(n):
        return np.floor(RECT_N[1] - (np.asarray(n) + ORIGIN_N)).astype(int)


def load() -> Lidar | None:
    dsm_paths = _candidates("dsm")
    dtm_paths = _candidates("dtm")
    if not dsm_paths or not dtm_paths:
        if dsm_paths or dtm_paths:
            have, lack = ("DSM", "DTM") if dsm_paths else ("DTM", "DSM")
            print("[lidar] found a %s but no %s in %s: both are needed, building without LiDAR" % (have, lack, RAW))
        return None
    dsm, used_s = _mosaic(dsm_paths)
    dtm, used_t = _mosaic(dtm_paths)
    cover = float(np.mean(~np.isnan(dsm) & ~np.isnan(dtm)))
    if cover < 0.25:
        print("[lidar] rasters found but they cover only %.0f%% of the map: ignoring them" % (cover * 100))
        return None
    return Lidar(dsm, dtm, used_s + used_t)


def fill_nan_nearest(a: np.ndarray) -> np.ndarray:
    from scipy import ndimage

    mask = np.isnan(a)
    if not mask.any():
        return a
    idx = ndimage.distance_transform_edt(mask, return_distances=False, return_indices=True)
    return a[tuple(idx)]


def rasterize(polys, value=1, supersample=1) -> np.ndarray:
    """Polygons in the plan frame -> uint8 mask on the 1 m LiDAR grid."""
    from PIL import Image, ImageDraw

    s = supersample
    img = Image.new("L", (W * s, H * s), 0)
    dr = ImageDraw.Draw(img)
    x0 = RECT_E[0] - ORIGIN_E
    n1 = RECT_N[1] - ORIGIN_N
    for poly in polys:
        geoms = [poly] if poly.geom_type == "Polygon" else list(getattr(poly, "geoms", []))
        for g in geoms:
            if g.geom_type != "Polygon" or g.is_empty:
                continue
            dr.polygon([((x - x0) * s, (n1 - n) * s) for x, n in g.exterior.coords], fill=value)
            for hole in g.interiors:
                dr.polygon([((x - x0) * s, (n1 - n) * s) for x, n in hole.coords], fill=0)
    return np.asarray(img)


def alignment_shift(lidar: Lidar, building_polys, window: int = 8):
    """Cross-correlate OSM footprints with the LiDAR 'tall things' mask.

    Returns (dx, dn, score_at_best, score_at_zero): the shift in metres that
    should be ADDED to OSM plan coordinates to sit best on the LiDAR.
    """
    tall = (lidar.dsm - lidar.dtm) > 3.0
    tall = np.where(np.isnan(lidar.dsm) | np.isnan(lidar.dtm), False, tall).astype(np.float32)
    foot = (rasterize(building_polys) > 0).astype(np.float32)
    a = tall - tall.mean()
    b = foot - foot.mean()
    m = window
    core_a = a[m:-m, m:-m]
    scores = np.zeros((2 * m + 1, 2 * m + 1), dtype=np.float64)
    for dr in range(-m, m + 1):
        for dc in range(-m, m + 1):
            # footprints moved by (dc east, dr rows south)
            core_b = b[m - dr:b.shape[0] - m - dr, m - dc:b.shape[1] - m - dc]
            scores[dr + m, dc + m] = float((core_a * core_b).sum())
    norm = float(np.sqrt((core_a ** 2).sum() * (b[m:-m, m:-m] ** 2).sum())) or 1.0
    scores /= norm
    r, c = np.unravel_index(int(np.argmax(scores)), scores.shape)

    def refine(v_minus, v0, v_plus):
        denom = v_minus - 2 * v0 + v_plus
        return 0.0 if abs(denom) < 1e-12 else 0.5 * (v_minus - v_plus) / denom

    sub_c = refine(scores[r, c - 1], scores[r, c], scores[r, c + 1]) if 0 < c < 2 * m else 0.0
    sub_r = refine(scores[r - 1, c], scores[r, c], scores[r + 1, c]) if 0 < r < 2 * m else 0.0
    dx = (c - m) + sub_c
    dn = -((r - m) + sub_r)          # rows grow southwards
    return float(dx), float(dn), float(scores[r, c]), float(scores[m, m])
