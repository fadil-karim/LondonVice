"""Write meshes and collision triangles for the Godot bake step.

map_data/cache/bake/data.bin      raw little-endian arrays, back to back
map_data/cache/bake/manifest.json where each array lives and what it is for

Array layouts (all float32 unless noted):
    pos      3 per vertex (Godot frame: x east, y up, z south)
    normal   3 per vertex
    uv       2 per vertex
    uv2      2 per vertex            (optional)
    colour   4 per vertex, sRGB rgb + a
    custom0  4 per vertex            (optional)
    index    uint32, 3 per triangle
    collision triangles: 3 float32 per vertex, 3 vertices per triangle
"""
from __future__ import annotations

import json
from pathlib import Path

import numpy as np


class BakeWriter:
    def __init__(self, folder: Path):
        self.folder = folder
        folder.mkdir(parents=True, exist_ok=True)
        self.f = open(folder / "data.bin", "wb")
        self.offset = 0
        self.meshes = []
        self.colliders = []

    def _put(self, arr: np.ndarray, dtype) -> list[int]:
        data = np.ascontiguousarray(arr, dtype=dtype).tobytes()
        start = self.offset
        self.f.write(data)
        self.offset += len(data)
        return [start, len(data)]

    def add_mesh(self, name: str, group: str, material: str, arrays: dict, cast_shadow: bool = True) -> None:
        pos = np.asarray(arrays["pos"], dtype=np.float32)
        if len(pos) == 0:
            return
        entry = {
            "name": name, "group": group, "material": material, "cast_shadow": cast_shadow,
            "vertices": int(len(pos)), "triangles": int(len(arrays["index"]) // 3),
            "aabb": [float(v) for v in np.concatenate([pos.min(axis=0), pos.max(axis=0)])],
            "arrays": {},
        }
        for key in ("pos", "normal", "uv", "uv2", "colour", "custom0"):
            if key in arrays and arrays[key] is not None:
                entry["arrays"][key] = self._put(arrays[key], np.float32)
        entry["arrays"]["index"] = self._put(arrays["index"], np.uint32)
        self.meshes.append(entry)

    def add_collider(self, name: str, group: str, surface: str, tri_vertices: np.ndarray) -> None:
        tv = np.asarray(tri_vertices, dtype=np.float32).reshape(-1, 3)
        if len(tv) == 0:
            return
        self.colliders.append({
            "name": name, "group": group, "surface": surface,
            "triangles": int(len(tv) // 3), "data": self._put(tv, np.float32),
        })

    def close(self, extra: dict | None = None) -> dict:
        self.f.close()
        manifest = {"meshes": self.meshes, "colliders": self.colliders}
        if extra:
            manifest.update(extra)
        with open(self.folder / "manifest.json", "w") as f:
            json.dump(manifest, f)
        return manifest
