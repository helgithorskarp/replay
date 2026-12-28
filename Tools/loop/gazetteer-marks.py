#!/usr/bin/env python3
"""gazetteer-marks.py <built.bin> <out.bin>: tells the file gazetteer-build.py wrote what
the resolver cannot read off middles and populations, and writes it as format 2.

BORDERS: whose side a town and a photograph are on, where a big city stands across a
border from smaller towns. Two letters (GeoNames country code) follow a town's population,
0 0 where nothing is said; a town that does not say is on every side. The outlines
themselves follow the last row, for the ground between the towns. Those of Windsor and
Tijuana are drawn by hand; the others are the border as OpenStreetMap has it, thinned out
and rounded, with what is leased on the other bank (the University of Macau in Hengqin,
Hong Kong's half of Shenzhen Bay Port). None is a survey: how far one may be off stands
beside it, and that near to it both sides are possible. Where an outline closes and is no
border it stays that far outside the box. QUARTERS get kind 1: too large to
be taken for part of their city, and called by its name by everybody who goes there. AREAS are no towns.

GROUNDS (gazetteer-grounds.txt, beside this script): a ground's population, which the file does not
know, holds three numbers instead: in its low half how many metres from its middle a photograph is
on it whatever it shows, for grounds people name a day after; then a byte each for the first and
the last year of the name, less 1900. 0 where nothing is said. A ground with a new name has two rows."""
import collections, os, struct, sys

# south, north, west, east; the side inside the outline, the other one; metres; the outline.
BORDERS = [
    ((22.1, 22.9, 113.75, 114.6), b"HK", b"CN", 150, [(22.148, 113.94), (22.137, 113.922), (22.143, 113.897), (22.184, 113.832), (22.217, 113.817), (22.268, 113.839), (22.333, 113.869), (22.429, 113.869), (22.472, 113.947), (22.4905, 113.94), (22.495, 113.94), (22.4955, 113.9455), (22.5, 113.9455), (22.504, 113.943), (22.504, 113.9465), (22.4905, 113.9465), (22.473, 113.949), (22.51, 113.995), (22.509, 114.0), (22.501, 114.011), (22.5065, 114.025), (22.5025, 114.0525), (22.5045, 114.056), (22.513, 114.0595), (22.5165, 114.064), (22.519, 114.074), (22.53, 114.078), (22.5365, 114.089), (22.5365, 114.093), (22.534, 114.097), (22.535, 114.104), (22.5295, 114.112), (22.538, 114.122), (22.542, 114.13), (22.5435, 114.138), (22.541, 114.1445), (22.542, 114.148), (22.547, 114.152), (22.5545, 114.152), (22.561, 114.162), (22.561, 114.168), (22.554, 114.181), (22.5575, 114.201), (22.556, 114.218), (22.548, 114.227), (22.5437, 114.226), (22.5437, 114.234), (22.551, 114.237), (22.5655, 114.276), (22.568, 114.333), (22.562, 114.434), (22.545, 114.455), (22.469, 114.455), (22.365, 114.502), (22.148, 114.502)]),
    ((22.05, 22.5, 113.2, 113.75), b"MO", b"CN", 100, [(22.077, 113.571), (22.099, 113.571), (22.109, 113.55), (22.1155, 113.548), (22.1205, 113.548), (22.1205, 113.5457), (22.124, 113.5407), (22.1362, 113.5402), (22.1364, 113.549), (22.1455, 113.5495), (22.157, 113.5395), (22.173, 113.532), (22.182, 113.528), (22.188, 113.5295), (22.1945, 113.5335), (22.202, 113.5355), (22.207, 113.535), (22.2125, 113.533), (22.2135, 113.5415), (22.2165, 113.5435), (22.2165, 113.55), (22.212, 113.5625), (22.204, 113.571), (22.204, 113.605), (22.166, 113.63), (22.109, 113.63), (22.077, 113.61)]),
    ((41.95, 42.6, -83.6, -82.4), b"CA", b"US", 300, [(41.9, -83.13), (42.08, -83.13), (42.16, -83.125), (42.24, -83.125), (42.275, -83.108), (42.3, -83.09), (42.312, -83.074), (42.3225, -83.045), (42.3265, -83.02), (42.329, -82.985), (42.334, -82.96), (42.351, -82.93), (42.37, -82.85), (42.55, -82.6), (42.65, -82.51), (42.65, -82.3), (41.9, -82.3)]),
    ((32.2, 33.05, -117.4, -116.4), b"MX", b"US", 300, [(32.1, -117.5), (32.534, -117.5), (32.5343, -117.1247), (32.542, -117.035), (32.5475, -116.97), (32.5763, -116.627), (32.5947, -116.4), (32.6, -116.3), (32.1, -116.3)]),
    ((-4.6, -4.0, 15.0, 15.6), b"CG", b"CD", 300, [(-3.9, 15.62), (-4.03, 15.577), (-4.043, 15.553), (-4.078, 15.517), (-4.112, 15.505), (-4.137, 15.488), (-4.2, 15.477), (-4.2265, 15.4745), (-4.2635, 15.4485), (-4.28, 15.4265), (-4.285, 15.404), (-4.2735, 15.351), (-4.2775, 15.314), (-4.293, 15.278), (-4.314, 15.253), (-4.318, 15.215), (-4.3235, 15.198), (-4.3445, 15.184), (-4.391, 15.1745), (-4.4165, 15.1455), (-4.443, 15.127), (-4.489, 15.1), (-4.542, 15.028), (-4.607, 14.983), (-4.7, 14.9), (-3.9, 14.9)]),
    ((5.8, 6.45, 0.95, 1.5), b"GH", b"TG", 200, [(5.7, 1.2), (6.112, 1.1995), (6.169, 1.1995), (6.1695, 1.083), (6.187, 1.083), (6.2235, 1.063), (6.2375, 1.038), (6.256, 1.024), (6.287, 1.016), (6.297, 1.007), (6.3355, 1.0035), (6.3355, 0.85), (5.7, 0.85)]),
    ((11.8, 12.4, 14.75, 15.35), b"CM", b"TD", 200, [(11.7, 15.08), (11.778, 15.111), (11.791, 15.1225), (11.8165, 15.097), (11.853, 15.092), (11.859, 15.0775), (11.8435, 15.063), (11.8625, 15.048), (11.9105, 15.039), (11.9375, 15.063), (11.968, 15.047), (11.9805, 15.057), (11.975, 15.076), (11.996, 15.086), (12.005, 15.0815), (12.0065, 15.058), (12.0325, 15.0385), (12.0365, 15.057), (12.057, 15.0605), (12.072, 15.05), (12.078, 15.037), (12.104, 15.038), (12.1145, 15.026), (12.1215, 15.001), (12.11, 14.99), (12.0985, 14.9955), (12.088, 14.993), (12.088, 14.982), (12.1015, 14.953), (12.1285, 14.923), (12.1465, 14.91), (12.165, 14.8855), (12.1745, 14.8895), (12.187, 14.911), (12.206, 14.8925), (12.2265, 14.903), (12.252, 14.892), (12.281, 14.9055), (12.3075, 14.8935), (12.331, 14.908), (12.5, 14.85), (12.5, 14.6), (11.7, 14.6)]),
]
QUARTERS = [
    ((35.95, 36.3, -115.35, -115.0), "Paradise|Winchester|Spring Valley|Enterprise|Sunrise Manor|Whitney|Summerlin South"),
    ((25.15, 25.22, 55.22, 55.32), "Business Bay|Downtown Dubai"),
    ((31.7, 31.85, 35.15, 35.28), "East Jerusalem|West Jerusalem"),
]
AREAS = [((22.1, 22.6, 113.8, 114.5), "New Territories")]
GROUND_KINDS = (1, 2, 22)  # stadium, zoo, theme park
SIZE_UNKNOWN = 300
GROUNDS = collections.defaultdict(dict)
with open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "gazetteer-grounds.txt"), encoding="utf-8") as lines:
    for line in lines:
        if line.strip() and line[0] != "#":
            name, north, east, fact, *rest = line.rstrip("\n").split("|")
            GROUNDS[name, round(float(north) * 1e5), round(float(east) * 1e5)][fact] = rest


def names_of(ground, facts):
    """The rows a ground becomes: a name and the number that stands for its population."""
    size = int(facts["day"][0] or SIZE_UNKNOWN) if "day" in facts else 0
    if "gone" in facts:
        year = facts["gone"][0]
        return [(ground, size | int(year) - 1900 << 24)] if year else []
    if "now" not in facts:
        return [(ground, size)]
    today, since = facts["now"]
    if since == "spelling":
        return [(today, size)]
    since = int(since) - 1900
    return [(ground, size | since - 1 << 24), (today, size | since << 16)]


def holds(box, lat, lon):
    return box[0] <= lat <= box[1] and box[2] <= lon <= box[3]


def country(lat, lon):
    for box, inside, outside, _, line in BORDERS:
        if holds(box, lat, lon):
            crossed = sum((a > lat) != (c > lat) and lon < (d - b) * (lat - a) / (c - a) + b
                          for (a, b), (c, d) in zip(line, line[1:] + line[:1]))
            return inside if crossed % 2 else outside
    return b"\0\0"


data = open(sys.argv[1], "rb").read()
version, count = struct.unpack_from("<II", data, 4)
assert data[:4] == b"RGAZ" and version == 1, "wants the file gazetteer-build.py wrote"
out, offset, found = [], 12, []
for _ in range(count):
    lat, lon, layer, kind, people, length = struct.unpack_from("<iiBBIH", data, offset)
    blob = data[offset + 16:offset + 16 + length]
    offset += 16 + length
    side = b""
    if layer == 0:
        spot, name = (lat / 1e5, lon / 1e5), blob.decode()
        is_quarter, is_area = (any(holds(box, *spot) and name in names.split("|")
                                   for box, names in marks) for marks in (QUARTERS, AREAS))
        kind, people, side = int(is_quarter), 0 if is_area else people, country(*spot)
        found += [name] * (is_quarter or is_area)
    rows = [(blob, people)]
    if layer == 1 and kind in GROUND_KINDS:
        rows = [(name.encode(), number) for name, number in
                names_of(blob.decode(), GROUNDS.pop((blob.decode(), lat, lon), {}))]
    out += [struct.pack("<iiBBI", lat, lon, layer, kind, people) + side
            + struct.pack("<H", len(blob)) + blob for blob, people in rows]
assert not GROUNDS, f"not in the file: {list(GROUNDS)}"
out.insert(0, struct.pack("<4sII", b"RGAZ", 2, len(out)))
assert sorted(found) == sorted("|".join(n for _, n in QUARTERS + AREAS).split("|")), found
out.append(struct.pack("<I", len(BORDERS)))
for box, inside, outside, metres, line in BORDERS:
    out.append(struct.pack("<4i2s2sHH", *(round(edge * 1e5) for edge in box), inside,
                           outside, metres, len(line)))
    out += [struct.pack("<2i", round(lat * 1e5), round(lon * 1e5)) for lat, lon in line]
open(sys.argv[2], "wb").write(b"".join(out))
