#!/usr/bin/env python3
"""Generate the globe's land-dot lattice from Natural Earth 50m land polygons.

Input:  ne_50m_land.json (GeoJSON, public domain — naturalearthdata.com).
        The GeoJSON is generator-side only and must never enter git or the bundle.
Output: GlobeDots.bin — raw little-endian Float32 pairs [lat, lon, lat, lon, ...],
        bundled into the app. The app derives the count from the file size.

Technique (researched, run-globe): the GitHub-globe distribution — latitude rings
walked pole to pole, dots spaced evenly along each ring's circumference so density
is even by AREA, then kept only where the point falls on land. Plus one rule of
ours: any land polygon with enough area to hold a life but too small to catch a
ring dot contributes its centroid, so an island a roll lives on cannot vanish.
"""

import json
import math
import struct
import sys
from pathlib import Path

RING_STEP_DEG = 1.0          # latitude spacing between rings
LAT_LIMIT = 89.0             # walk pole to pole, skipping the exact poles
RESCUE_AREA_KM2 = 400.0      # islands at least this big always get a dot


def polygon_rings(geometry):
    if geometry["type"] == "Polygon":
        yield geometry["coordinates"]
    elif geometry["type"] == "MultiPolygon":
        yield from geometry["coordinates"]


def point_in_ring(lon, lat, ring):
    inside = False
    j = len(ring) - 1
    for i in range(len(ring)):
        xi, yi = ring[i][0], ring[i][1]
        xj, yj = ring[j][0], ring[j][1]
        if (yi > lat) != (yj > lat):
            x_cross = (xj - xi) * (lat - yi) / (yj - yi) + xi
            if lon < x_cross:
                inside = not inside
        j = i
    return inside


def point_in_polygon(lon, lat, polygon):
    # First ring is the outer boundary, the rest are holes.
    if not point_in_ring(lon, lat, polygon[0]):
        return False
    for hole in polygon[1:]:
        if point_in_ring(lon, lat, hole):
            return False
    return True


def bbox(polygon):
    xs = [p[0] for p in polygon[0]]
    ys = [p[1] for p in polygon[0]]
    return min(xs), min(ys), max(xs), max(ys)


def ring_area_km2(ring):
    """Spherical excess is overkill; a planar approximation scaled by cos(lat)
    is plenty to decide whether an island is big enough to deserve a dot."""
    if len(ring) < 3:
        return 0.0
    lat0 = sum(p[1] for p in ring) / len(ring)
    kx = 111.32 * math.cos(math.radians(lat0))
    ky = 110.57
    area = 0.0
    j = len(ring) - 1
    for i in range(len(ring)):
        area += (ring[j][0] * kx) * (ring[i][1] * ky) - (ring[i][0] * kx) * (ring[j][1] * ky)
        j = i
    return abs(area) / 2.0


def centroid(ring):
    lon = sum(p[0] for p in ring) / len(ring)
    lat = sum(p[1] for p in ring) / len(ring)
    return lon, lat


def main():
    src = Path(sys.argv[1]) if len(sys.argv) > 1 else None
    out = Path(sys.argv[2]) if len(sys.argv) > 2 else None
    if not src or not out:
        print("usage: generate_dots.py <ne_50m_land.json> <GlobeDots.bin>")
        return 1

    with open(src) as f:
        gj = json.load(f)

    polygons = []
    for feature in gj["features"]:
        for poly in polygon_rings(feature["geometry"]):
            polygons.append((bbox(poly), poly))

    dots = []
    hit_polygons = set()
    lat = -LAT_LIMIT
    while lat <= LAT_LIMIT:
        ring_count = max(1, round(360.0 * math.cos(math.radians(lat)) / RING_STEP_DEG))
        for i in range(ring_count):
            lon = -180.0 + (i + 0.5) * 360.0 / ring_count
            for index, (bb, poly) in enumerate(polygons):
                if lon < bb[0] or lon > bb[2] or lat < bb[1] or lat > bb[3]:
                    continue
                if point_in_polygon(lon, lat, poly):
                    dots.append((lat, lon))
                    hit_polygons.add(index)
                    break
        lat += RING_STEP_DEG

    rescued = 0
    for index, (bb, poly) in enumerate(polygons):
        if index in hit_polygons:
            continue
        if ring_area_km2(poly[0]) >= RESCUE_AREA_KM2:
            lon, lat = centroid(poly[0])
            dots.append((lat, lon))
            rescued += 1

    with open(out, "wb") as f:
        for lat, lon in dots:
            f.write(struct.pack("<ff", lat, lon))

    print(f"dots: {len(dots)} (rescued islands: {rescued})")
    print(f"wrote {out} ({out.stat().st_size} bytes)")

    # Sanity: the places a sparse-GPS life actually happens must have land nearby.
    checks = {
        "Reykjanes": (63.9, -22.4), "Tenerife": (28.3, -16.6),
        "San Francisco": (37.77, -122.42), "Manchester": (53.48, -2.24),
        "Los Angeles": (34.05, -118.24), "New York": (40.71, -74.0),
    }
    for name, (clat, clon) in checks.items():
        best = min(
            math.hypot((d[0] - clat), (d[1] - clon) * math.cos(math.radians(clat)))
            for d in dots
        )
        print(f"  nearest dot to {name}: {best * 111:.0f} km")
    return 0


if __name__ == "__main__":
    sys.exit(main())
