# Third-party notices

These notices apply to the named third-party materials; they do not license Manstu's original source code.

## Music

The 46 files in `Music/` are excerpts, level-matched from the works credited in [Music/README.md](Music/README.md). Each retains its stated CC0 1.0, CC BY 3.0, or CC BY 4.0 terms. The runtime manifest also carries titles, authors, sources, and attribution.

- [CC0 1.0](https://creativecommons.org/publicdomain/zero/1.0/)
- [CC BY 3.0](https://creativecommons.org/licenses/by/3.0/)
- [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/)

The source pages' license declarations were checked against their current metadata on 17 October 2026. No claim is made that Manstu authored the underlying recordings.

## Globe geometry

`ReplayApp/Resources/GlobeDots.bin` is a derived land-dot lattice generated from Natural Earth 1:50m land polygons by `Tools/globe/generate_dots.py`. Natural Earth map data is public domain. The generator samples land polygons and adds centroids for otherwise unrepresented islands.

Made with Natural Earth. [Source and terms](https://www.naturalearthdata.com/about/terms-of-use/).

## Place-name gazetteer

`ReplayApp/Resources/ReplayGazetteer.bin` is adapted from GeoNames `allCountries` and `cities500` data. It selects locality and venue records, reduces them to names and lookup fields, and repacks them into a binary format using `Tools/loop/gazetteer-build.py`.

GeoNames geographical database, by GeoNames contributors, licensed [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). [GeoNames](https://www.geonames.org/) · [Database download](https://download.geonames.org/export/dump/) · [About and attribution](https://www.geonames.org/about.html).

Next to a few borders, OpenStreetMap's border line decides which town a photograph belongs to. `Tools/loop/gazetteer-marks.py` holds these lines, thinned out and rounded, and adds them to the file together with the countries of the towns beside them.

© OpenStreetMap contributors, licensed [ODbL 1.0](https://opendatacommons.org/licenses/odbl/1-0/). [Copyright and licence](https://www.openstreetmap.org/copyright).

## Software

Manstu uses no third-party packages. It is built on Apple's own frameworks only.
