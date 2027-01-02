"""The file one tile of the map is kept in, and the file the road network is kept in.

A tile file is read by the game in one go (src/world/tile_file.gd):

    4 bytes   "LVT1"
    4 bytes   length of the header, little-endian
    header    JSON: what the tile is, and where each of its arrays starts in the body
    body      one zstd frame holding the arrays back to back

An array is described in the header as {"at": first byte, "n": bytes, "type": ..., "shape": [...]}.
Types: f32, i32, u32 (little-endian), u8, i8, json (UTF-8 text) and bytes (a picture file as it
would be on disk). Floats are stored whole and not squeezed into fewer bits: the game turns a
block of them into an array in one call, which matters more than the last few kilobytes.
"""
from __future__ import annotations

import json
import struct
from pathlib import Path

import numpy as np
import zstandard

MAGIC = b"LVT1"
LEVEL = 19
DTYPES = {"f32": "<f4", "i32": "<i4", "u32": "<u4", "u8": "u1", "i8": "i1"}


class Writer:
    def __init__(self, about: dict):
        self.about = dict(about)
        self.sections = {}
        self.parts = []
        self.size = 0

    def _put(self, name: str, data: bytes, kind: str, shape) -> None:
        pad = (-self.size) % 4                   # every array starts on a whole word
        if pad:
            self.parts.append(b"\0" * pad)
            self.size += pad
        self.sections[name] = {"at": self.size, "n": len(data), "type": kind, "shape": list(shape)}
        self.parts.append(data)
        self.size += len(data)

    def array(self, name: str, values, kind: str) -> None:
        arr = np.ascontiguousarray(values, dtype=DTYPES[kind])
        self._put(name, arr.tobytes(), kind, arr.shape)

    def json(self, name: str, value) -> None:
        data = json.dumps(value, separators=(",", ":"), ensure_ascii=False).encode("utf-8")
        self._put(name, data, "json", [len(data)])

    def blob(self, name: str, data: bytes) -> None:
        self._put(name, bytes(data), "bytes", [len(data)])

    def to_bytes(self) -> bytes:
        body = b"".join(self.parts)
        header = dict(self.about, raw=len(body), sections=self.sections)
        head = json.dumps(header, separators=(",", ":"), ensure_ascii=False).encode("utf-8")
        packed = zstandard.ZstdCompressor(level=LEVEL).compress(body)
        return MAGIC + struct.pack("<I", len(head)) + head + packed

    def save(self, path: Path) -> int:
        data = self.to_bytes()
        path.parent.mkdir(parents=True, exist_ok=True)
        tmp = path.with_suffix(path.suffix + ".part")
        tmp.write_bytes(data)
        tmp.replace(path)
        return len(data)


class Reader:
    """What a Writer wrote, for the checks."""

    def __init__(self, path: Path):
        data = Path(path).read_bytes()
        if data[:4] != MAGIC:
            raise ValueError("%s is not a tile file" % path)
        n = struct.unpack("<I", data[4:8])[0]
        self.about = json.loads(data[8:8 + n].decode("utf-8"))
        self.body = zstandard.ZstdDecompressor().decompress(data[8 + n:], max_output_size=self.about["raw"])
        self.sections = self.about["sections"]
        self.file_bytes = len(data)

    def has(self, name: str) -> bool:
        return name in self.sections

    def get(self, name: str):
        s = self.sections[name]
        raw = self.body[s["at"]:s["at"] + s["n"]]
        if s["type"] == "json":
            return json.loads(raw.decode("utf-8"))
        if s["type"] == "bytes":
            return raw
        return np.frombuffer(raw, dtype=DTYPES[s["type"]]).reshape(s["shape"])
