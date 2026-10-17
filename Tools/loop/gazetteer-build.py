#!/usr/bin/env python3
"""Build ReplayGazetteer.bin from GeoNames dumps (CC BY 4.0 — attribution ships in-app).

    gazetteer-build.py <allCountries.txt> <cities500.txt> <out.bin>

Two layers in one flat file, both answering "what would a person call this spot":
  VENUES  — S/L-class features a caption can NAME ("Wembley Stadium", "Loro Parque").
            Kinds chosen for post-worthiness, not completeness; each kind carries its
            own match radius in the resolver (a stadium is 800 m of ground, a museum
            is one building).
  CITIES  — every cities500 row; the locality fallback when no venue owns the spot.

Record (little-endian, fixed order, sorted by lat then lon so the build is
deterministic — parity depends on the same file shipping to Mac and phone):
  i32 lat*1e5, i32 lon*1e5, u8 layer(0=city,1=venue), u8 kind, u32 population,
  u16 nameBytes, utf8 name
Header: 'RGAZ', u32 version=1, u32 recordCount.
"""
import struct
import sys

# Venue kinds → stable kind ids. The id is part of the file format; append only.
VENUE_KINDS = {
    # S-class
    "STDM": 1, "ZOO": 2, "MUS": 3, "THTR": 4, "OPRA": 5, "CSTL": 6, "PAL": 7,
    "MNMT": 8, "SQR": 9, "GDN": 10, "MAR": 11, "PIER": 12, "QUAY": 13,
    "OBPT": 14, "OBS": 15, "LTHSE": 16, "RSRT": 17, "ANS": 18, "PYR": 19,
    "ITTR": 20, "AIRP": 21,
    # L-class
    "AMUS": 22, "PRK": 23,
}
CITY_KIND = 0


def rows(all_countries, cities):
    out = []
    with open(cities, encoding="utf-8") as f:
        for line in f:
            p = line.rstrip("\n").split("\t")
            if len(p) < 15:
                continue
            name, lat, lon, pop = p[1], float(p[4]), float(p[5]), int(p[14] or 0)
            out.append((lat, lon, 0, CITY_KIND, pop, name))
    with open(all_countries, encoding="utf-8") as f:
        for line in f:
            p = line.rstrip("\n").split("\t")
            if len(p) < 15:
                continue
            cls, code = p[6], p[7]
            if cls not in ("S", "L") or code not in VENUE_KINDS:
                continue
            # L-class carries lakes and reserves under other codes; the kind
            # table is the whole filter.
            name, lat, lon = p[1], float(p[4]), float(p[5])
            pop = int(p[14] or 0)
            out.append((lat, lon, 1, VENUE_KINDS[code], pop, name))
    out.sort(key=lambda r: (r[0], r[1], r[2], r[3], r[5]))
    return out


def main():
    all_countries, cities, dest = sys.argv[1], sys.argv[2], sys.argv[3]
    records = rows(all_countries, cities)
    with open(dest, "wb") as f:
        f.write(b"RGAZ")
        f.write(struct.pack("<II", 1, len(records)))
        for lat, lon, layer, kind, pop, name in records:
            blob = name.encode("utf-8")[:255]
            f.write(struct.pack(
                "<iiBBIH",
                round(lat * 1e5), round(lon * 1e5), layer, kind, min(pop, 0xFFFFFFFF), len(blob)
            ))
            f.write(blob)
    print(f"{len(records)} records -> {dest}")


if __name__ == "__main__":
    main()
