"""Small Pillow helpers for flat debug and reference pictures of the map (plan frame, north up)."""
from __future__ import annotations

from PIL import Image, ImageDraw

from common import RECT_X, RECT_NN


class Canvas:
    def __init__(self, scale: float = 3.0, bg=(232, 230, 224)):
        self.s = scale
        self.w = int(round((RECT_X[1] - RECT_X[0]) * scale))
        self.h = int(round((RECT_NN[1] - RECT_NN[0]) * scale))
        self.img = Image.new("RGB", (self.w, self.h), bg)
        self.dr = ImageDraw.Draw(self.img)

    def px(self, p):
        return ((p[0] - RECT_X[0]) * self.s, (RECT_NN[1] - p[1]) * self.s)

    def fill(self, geom, colour, outline=None):
        """Fill a (multi)polygon, holes respected, without painting over what is under the holes."""
        if geom is None:
            return
        if isinstance(geom, (list, tuple)):
            geoms = []
            for g in geom:
                geoms.extend([g] if g.geom_type == "Polygon" else list(getattr(g, "geoms", [])))
        elif geom.is_empty:
            return
        else:
            geoms = [geom] if geom.geom_type == "Polygon" else [g for g in getattr(geom, "geoms", [])]
        mask = Image.new("L", (self.w, self.h), 0)
        md = ImageDraw.Draw(mask)
        for g in geoms:
            if g.geom_type != "Polygon" or g.is_empty:
                continue
            md.polygon([self.px(c) for c in g.exterior.coords], fill=255)
            for hole in g.interiors:
                md.polygon([self.px(c) for c in hole.coords], fill=0)
        self.img.paste(Image.new("RGB", (self.w, self.h), colour), (0, 0), mask)
        self.dr = ImageDraw.Draw(self.img)
        if outline:
            for g in geoms:
                if g.geom_type == "Polygon" and not g.is_empty:
                    self.dr.line([self.px(c) for c in g.exterior.coords], fill=outline, width=1)
                    for hole in g.interiors:
                        self.dr.line([self.px(c) for c in hole.coords], fill=outline, width=1)

    def line(self, coords, colour, width=1):
        self.dr.line([self.px(c) for c in coords], fill=colour, width=width)

    def dot(self, p, colour, r=3):
        x, y = self.px(p)
        self.dr.ellipse([x - r, y - r, x + r, y + r], fill=colour)

    def crop(self, x, n, radius):
        cx, cy = self.px((x, n))
        r = radius * self.s
        return self.img.crop((int(cx - r), int(cy - r), int(cx + r), int(cy + r)))
