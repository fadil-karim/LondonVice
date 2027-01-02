"""Environment Agency 1 m LiDAR: the whole 5 km tiles that fetch.py downloads, opened a window
at a time, and the questions the map asks of them.

Two models of the 2022 composite are used: the terrain model (DTM, the ground with everything
standing on it taken away) and the last-return surface model (DSM, roofs and all). Each tile
is unpacked from its archive once and kept as a plain array in map_data/cache/lidar_npy/, so
that a window of any size anywhere in the map is a slice of a file and not a tile to decode.
"""
from __future__ import annotations

import json
from pathlib import Path

import numpy as np

from common import CACHE, ORIGIN_E, ORIGIN_N

TILES = CACHE / "lidar_tiles"
ARRAYS = CACHE / "lidar_npy"
KINDS = ("dsm", "dtm")


def _read_geotiff(path: Path):
    import logging

    import tifffile

    # Real tiles give "no data" as the lowest number a float can hold, and tifffile warns that
    # it cannot make sense of that. It is dealt with below, so the warning is only noise.
    logging.getLogger("tifffile").setLevel(logging.ERROR)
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


def _zip_kind(name: str) -> str:
    low = name.lower()
    if "dtm" in low:
        return "dtm"
    return "dsm" if "dsm" in low else ""


class Store:
    """Every survey tile on disk, as arrays that are read a window at a time."""

    def __init__(self, tiles: Path = TILES, arrays: Path = ARRAYS):
        self.tiles = Path(tiles)
        self.arrays = Path(arrays)
        self.index = {"dsm": [], "dtm": []}       # (west, north, cell, rows, cols, path of the array)
        self.files = []
        self._open = {}
        self.arrays.mkdir(parents=True, exist_ok=True)
        for z in sorted(self.tiles.glob("*.zip")):
            kind = _zip_kind(z.name)
            if not kind:
                continue
            meta_path = self.arrays / (z.stem + ".json")
            array_path = self.arrays / (z.stem + ".npy")
            if not (meta_path.exists() and array_path.exists()
                    and meta_path.stat().st_mtime >= z.stat().st_mtime):
                if not self._unpack(z, kind, array_path, meta_path):
                    continue
            meta = json.loads(meta_path.read_text())
            self.index[kind].append((meta["west"], meta["north"], meta["cell"], meta["rows"], meta["cols"], array_path))
            self.files.append(z.name)

    @staticmethod
    def _unpack(z: Path, kind: str, array_path: Path, meta_path: Path) -> bool:
        rasters = _unzip(z, kind)
        if len(rasters) != 1:
            print("[lidar] %s: expected one raster inside, found %d" % (z.name, len(rasters)))
            return False
        try:
            data, west, north, cell = _read_asc(rasters[0]) if rasters[0].suffix.lower() == ".asc" \
                else _read_geotiff(rasters[0])
        except Exception as exc:
            print("[lidar] skipping %s: %s" % (z.name, exc))
            return False
        if abs(cell - 1.0) > 1e-6:
            print("[lidar] skipping %s: its cells are %.2f m, not 1 m" % (z.name, cell))
            return False
        np.save(array_path, data.astype(np.float32))
        meta_path.write_text(json.dumps({"west": west, "north": north, "cell": cell,
                                         "rows": int(data.shape[0]), "cols": int(data.shape[1])}))
        rasters[0].unlink()                      # the array is kept, the unpacked raster is not
        return True

    def _array(self, path: Path):
        if path not in self._open:
            self._open[path] = np.load(path, mmap_mode="r")
        return self._open[path]

    def _window(self, kind: str, west: float, north: float, w: int, h: int) -> np.ndarray:
        out = np.full((h, w), np.nan, dtype=np.float32)
        for t_west, t_north, _cell, rows, cols, path in self.index[kind]:
            c0 = int(round(west - t_west))           # our first column, counted in the tile
            r0 = int(round(t_north - north))
            ca, cb = max(c0, 0), min(c0 + w, cols)
            ra, rb = max(r0, 0), min(r0 + h, rows)
            if ca >= cb or ra >= rb:
                continue
            part = np.asarray(self._array(path)[ra:rb, ca:cb])
            target = out[ra - r0:rb - r0, ca - c0:cb - c0]
            fill = np.isnan(target) & ~np.isnan(part)
            target[fill] = part[fill]
        return out

    def window(self, x0: float, n0: float, x1: float, n1: float) -> "Lidar":
        """Both models over a rectangle of the plan frame, which is rounded out to whole metres."""
        west = float(np.floor(x0 + ORIGIN_E))
        north = float(np.ceil(n1 + ORIGIN_N))
        w = int(np.ceil(x1 + ORIGIN_E) - west)
        h = int(north - np.floor(n0 + ORIGIN_N))
        return Lidar(self._window("dsm", west, north, w, h), self._window("dtm", west, north, w, h), west, north)


class Lidar:
    """A window of the survey. dsm, dtm: float32 [row, col], row 0 = northern edge, NaN = no data.
    west, north: British National Grid of the window's north-west corner."""

    def __init__(self, dsm: np.ndarray, dtm: np.ndarray, west: float, north: float):
        self.dsm = dsm
        self.dtm = dtm
        self.west = west
        self.north = north
        self.H, self.W = dsm.shape
        self.coverage = float(np.mean(~np.isnan(dsm) & ~np.isnan(dtm))) if dsm.size else 0.0

    # plan frame <-> raster index
    def col_of(self, x):
        return np.floor(np.asarray(x) + ORIGIN_E - self.west).astype(int)

    def row_of(self, n):
        return np.floor(self.north - (np.asarray(n) + ORIGIN_N)).astype(int)

    def rasterize(self, polys, value=1, supersample=1) -> np.ndarray:
        """Polygons in the plan frame -> uint8 mask on this window's 1 m grid."""
        from PIL import Image, ImageDraw

        s = supersample
        img = Image.new("L", (self.W * s, self.H * s), 0)
        dr = ImageDraw.Draw(img)
        x0 = self.west - ORIGIN_E
        n1 = self.north - ORIGIN_N
        for poly in polys:
            geoms = [poly] if poly.geom_type == "Polygon" else list(getattr(poly, "geoms", []))
            for g in geoms:
                if g.geom_type != "Polygon" or g.is_empty:
                    continue
                dr.polygon([((x - x0) * s, (n1 - n) * s) for x, n in g.exterior.coords], fill=value)
                for hole in g.interiors:
                    dr.polygon([((x - x0) * s, (n1 - n) * s) for x, n in hole.coords], fill=0)
        return np.asarray(img)


def fill_nan_nearest(a: np.ndarray) -> np.ndarray:
    from scipy import ndimage

    mask = np.isnan(a)
    if not mask.any():
        return a
    idx = ndimage.distance_transform_edt(mask, return_distances=False, return_indices=True)
    return a[tuple(idx)]


GROUND_CELL = 2           # metres: the street-level ground is worked out on this grid
WALL_MARGIN = 2           # cells this close to a building are not believed
BARE_WITHIN = 0.5         # metres between the two models where nothing stood on the ground
TALL = 2.5                # metres above the terrain model: a building, wherever the map has none drawn
STEP = 0.2                # metres between neighbouring cells that ground can change by: a kerb, not a wall
GROSS_ERROR = 1.0         # metres from the middle height of the 20 m round about
FINE_ERROR = 0.4          # metres from the mean of the believed ground close by
ISLAND_PULL = 1e-7        # how hard ground with nothing believed near it is held to the terrain model


def believed_ground(lidar: Lidar, streets, building_polys, leave_out=None):
    """Which cells of the terrain model are ground the survey measured at street level.

    leave_out: cells that are not to be believed whatever the survey says (a mask on the window's
    grid), for ground that is carried by a structure and not by the earth.

    Returns (terrain model with its gaps filled, believed cells, carriageway cells, counts).
    street_ground() says what is believed and why.
    """
    import warnings

    from scipy import ndimage
    from scipy.sparse import coo_matrix
    from scipy.sparse.csgraph import connected_components

    raw = fill_nan_nearest(lidar.dtm.astype(np.float64))
    with np.errstate(invalid="ignore"):
        above = lidar.dsm.astype(np.float64) - lidar.dtm
        bare = np.abs(above) < BARE_WITHIN
        tall = above > TALL
    H, W = lidar.H, lidar.W
    walls = (lidar.rasterize(building_polys) > 0) | tall
    opened = bare & ~ndimage.binary_dilation(walls, iterations=WALL_MARGIN)
    if leave_out is not None:
        opened &= ~leave_out
    road = (lidar.rasterize(list(streets)) > 0) & opened

    # ground that joins a carriageway without a step
    index = np.full(opened.shape, -1, dtype=np.int64)
    index[opened] = np.arange(int(opened.sum()))
    ends = []
    for a, b in (((slice(None), slice(0, W - 1)), (slice(None), slice(1, W))),
                 ((slice(0, H - 1), slice(None)), (slice(1, H), slice(None)))):
        joined = opened[a] & opened[b] & (np.abs(raw[a] - raw[b]) <= STEP)
        ends.append((index[a][joined], index[b][joined]))
    i = np.concatenate([e[0] for e in ends])
    j = np.concatenate([e[1] for e in ends])
    n_open = int(opened.sum())
    _count, label = connected_components(coo_matrix((np.ones(i.size, dtype=np.int8), (i, j)), shape=(n_open, n_open)),
                                         directed=False)
    seeds = np.bincount(label[index[road]], minlength=int(label.max()) + 1 if n_open else 1)
    reached = np.zeros(opened.shape, dtype=bool)
    reached[opened] = seeds[label] >= 20
    trust = reached.copy()
    stats = {"cells_in_the_open": int(opened.sum()), "cells_joined_to_a_street": int(trust.sum())}

    # gross errors: further than GROSS_ERROR from the middle height of the 20 m round about
    step = 4
    hh, ww = -(-H // step), -(-W // step)
    z = np.full((hh * step, ww * step), np.nan)
    z[:H, :W] = np.where(trust, raw, np.nan)
    blocks = z.reshape(hh, step, ww, step).transpose(0, 2, 1, 3).reshape(hh, ww, step * step)
    with warnings.catch_warnings():
        warnings.simplefilter("ignore", RuntimeWarning)          # blocks with nothing believed in them
        coarse = np.nanmedian(blocks, axis=2)
        pad = np.pad(coarse, 2, constant_values=np.nan)
        middle = np.nanmedian(np.stack([pad[r:r + hh, c:c + ww] for r in range(5) for c in range(5)]), axis=0)
    middle = np.repeat(np.repeat(middle, step, axis=0), step, axis=1)[:H, :W]
    with np.errstate(invalid="ignore"):
        gross = trust & (np.abs(raw - middle) > GROSS_ERROR)
    trust &= ~gross
    # finer ones: further than FINE_ERROR from the mean of what is still believed close by
    fine_total = 0
    for _ in range(2):
        den = ndimage.gaussian_filter(trust.astype(np.float64), 6.0, mode="constant")
        num = ndimage.gaussian_filter(np.where(trust, raw, 0.0), 6.0, mode="constant")
        fine = trust & (np.abs(raw - num / np.maximum(den, 1e-9)) > FINE_ERROR)
        trust &= ~fine
        fine_total += int(fine.sum())
    stats.update({"cells_out_of_line": int(gross.sum()) + fine_total, "cells_believed": int(trust.sum()),
                  "share_believed": round(float(trust.mean()), 4)})
    return raw, trust, road, stats


def street_ground(lidar: Lidar, streets, building_polys, leave_out=None, far=None, pinned=None) -> tuple[np.ndarray, dict]:
    """The terrain model as the streets have it, carried smoothly under everything else.

    Between the buildings the terrain model is ground the survey measured. Inside a block
    it is not: the survey saw roofs there, and what it gives is a surface strung between
    whatever low points it found, which in London are basement areas, light wells and the
    bottom of every building site that was open on the day. Central Soho comes with pits
    fifteen metres deep where towers now stand. So ground is believed only where all of
    this holds: nothing stood on it (the two models agree); it is clear of every wall, the
    map's and the survey's own; it can be reached from a carriageway over ground that
    never steps by more than a kerb, which takes in pavements, squares and ramps and
    leaves out pits, raised yards and courts shut inside a block; and it agrees with the
    believed ground round about. Everything else takes the smoothest surface that meets
    the believed ground at its edges.

    streets: the carriageways and pedestrianised streets, as polygons in the plan frame.
    leave_out: cells not to be believed whatever the survey says (see believed_ground).
    far: cells whose height will never be asked for, such as the middle of a river. They are
    left out of the sum, so a wide river costs nothing and each bank is decided by its own side.
    pinned: heights the ground is held to whatever the survey says, NaN where there is none:
    the end of a bridge, where the street has to come up to the deck.
    Returns the ground on the window's 1 m grid, and what was done, for the report.
    """
    from scipy.sparse import coo_matrix
    from scipy.sparse.linalg import spsolve

    H, W = lidar.H, lidar.W
    raw, trust, road, stats = believed_ground(lidar, streets, building_polys, leave_out)
    if pinned is not None:
        pin = np.isfinite(pinned)
        raw = np.where(pin, pinned, raw)
        trust = trust | pin
        road = road | pin
        stats["cells_held_up_to_a_bridge"] = int(pin.sum())
    if trust.sum() < 100:
        stats["note"] = "too little open ground to go by: the terrain model is used as it comes"
        return raw, stats

    # the smoothest surface through the believed ground, on a coarser grid. Where a cell of that
    # grid has carriageway in it, the carriageway alone says how high it is.
    c = GROUND_CELL
    gh, gw = -(-H // c), -(-W // c)

    def coarse_mean(mask):
        t = np.zeros((gh * c, gw * c), dtype=bool)
        t[:H, :W] = mask
        v = np.zeros((gh * c, gw * c))
        v[:H, :W] = np.where(mask, raw, 0.0)
        count = t.reshape(gh, c, gw, c).sum(axis=(1, 3))
        return v.reshape(gh, c, gw, c).sum(axis=(1, 3)) / np.maximum(count, 1), count

    road_value, road_count = coarse_mean(trust & road)
    any_value, any_count = coarse_mean(trust)
    raw_value, _n = coarse_mean(np.ones((H, W), dtype=bool))
    value = np.where(road_count > 0, road_value, any_value)
    known = (road_count > 0) | (any_count >= 2)
    # cells whose height nobody will ask for (the middle of a river) are left out of the sum
    void = np.zeros((gh, gw), dtype=bool)
    if far is not None:
        t = np.ones((gh * c, gw * c), dtype=bool)
        t[:H, :W] = far
        void = t.reshape(gh, c, gw, c).all(axis=(1, 3)) & ~known
    index = np.full((gh, gw), -1, dtype=np.int64)
    unknown = ~known & ~void
    n = int(unknown.sum())
    index[unknown] = np.arange(n)
    index[void] = -2
    rows, cols, vals = [], [], []
    # A whisker of pull towards the terrain model as it comes: nothing where believed ground is
    # in reach, and what decides the height of an island that has none round it.
    diag = np.full(n, ISLAND_PULL)
    rhs = ISLAND_PULL * raw_value[unknown]
    for dr, dc in ((0, 1), (1, 0)):
        a = (slice(0, gh - dr), slice(0, gw - dc))
        b = (slice(dr, gh), slice(dc, gw))
        for here, there in ((a, b), (b, a)):
            i, j = index[here].ravel(), index[there].ravel()
            mine = (i >= 0) & (j != -2)
            np.add.at(diag, i[mine], 1.0)
            both = mine & (j >= 0)
            rows.append(i[both])
            cols.append(j[both])
            vals.append(np.full(int(both.sum()), -1.0))
            edge = mine & (j == -1)
            np.add.at(rhs, i[edge], value[there].ravel()[edge])
    rows.append(np.arange(n))
    cols.append(np.arange(n))
    vals.append(diag)
    system = coo_matrix((np.concatenate(vals), (np.concatenate(rows), np.concatenate(cols))), shape=(n, n)).tocsc()
    filled = value.copy()
    if n:
        filled[unknown] = spsolve(system, rhs, permc_spec="MMD_AT_PLUS_A")
    if void.any():
        filled[void] = np.nan
        filled = fill_nan_nearest(filled)
    ground = np.repeat(np.repeat(filled, c, axis=0), c, axis=1)[:H, :W]
    off = raw - ground
    stats.update({
        "method": "terrain model believed on open ground that joins a street, carried smoothly under the rest",
        "deepest_pit_filled_m": round(float(-off.min()), 2),
        "highest_bump_levelled_m": round(float(off.max()), 2),
        "cells_moved_over_1m": int((np.abs(off) > 1.0).sum()),
    })
    return ground, stats


def alignment_shift(lidar: Lidar, building_polys, window: int = 8):
    """Cross-correlate OSM footprints with the LiDAR 'tall things' mask.

    Returns (dx, dn, score_at_best, score_at_zero): the shift in metres that
    should be ADDED to OSM plan coordinates to sit best on the LiDAR.
    """
    with np.errstate(invalid="ignore"):
        tall = (lidar.dsm - lidar.dtm) > 3.0
    tall = np.where(np.isnan(lidar.dsm) | np.isnan(lidar.dtm), False, tall).astype(np.float32)
    foot = (lidar.rasterize(building_polys) > 0).astype(np.float32)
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
