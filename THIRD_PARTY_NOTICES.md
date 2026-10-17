# Third-party notices

These notices apply to the named third-party materials; they do not license Replay's original source code.

## Music

The 47 files in `Music/` are excerpts, level-matched from the works credited in [Music/README.md](Music/README.md). Each retains its stated CC0 1.0, CC BY 3.0, or CC BY 4.0 terms. The runtime manifest also carries titles, authors, sources, and attribution.

- [CC0 1.0](https://creativecommons.org/publicdomain/zero/1.0/)
- [CC BY 3.0](https://creativecommons.org/licenses/by/3.0/)
- [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/)

The source pages' license declarations were checked against their current metadata on 17 October 2026. No claim is made that Replay authored the underlying recordings.

## Globe geometry

`ReplayApp/Resources/GlobeDots.bin` is a derived land-dot lattice generated from Natural Earth 1:50m land polygons by `Tools/globe/generate_dots.py`. Natural Earth map data is public domain. The generator samples land polygons and adds centroids for otherwise unrepresented islands.

Made with Natural Earth. [Source and terms](https://www.naturalearthdata.com/about/terms-of-use/).

## Place-name gazetteer

`ReplayApp/Resources/ReplayGazetteer.bin` is adapted from GeoNames `allCountries` and `cities500` data. It selects locality and venue records, reduces them to names and lookup fields, and repacks them into a binary format using `Tools/loop/gazetteer-build.py`.

GeoNames geographical database, by GeoNames contributors, licensed [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). [GeoNames](https://www.geonames.org/) · [Database download](https://download.geonames.org/export/dump/) · [About and attribution](https://www.geonames.org/about.html).

## Optional vision-language model

The code references `mlx-community/Qwen3-VL-4B-Instruct-4bit`, an MLX quantization of `Qwen/Qwen3-VL-4B-Instruct`. The publisher identifies it as Apache 2.0. Model weights are not distributed in this repository. When downloading or redistributing them, retain the publisher's license and notices.

[Quantized model](https://huggingface.co/mlx-community/Qwen3-VL-4B-Instruct-4bit) · [Original model](https://huggingface.co/Qwen/Qwen3-VL-4B-Instruct).

## Swift packages

Swift Package Manager downloads these dependencies separately; their source and license files are not vendored here. Their respective license terms apply, including to transitive dependencies listed in `Package.resolved`.

- [MLX Swift LM](https://github.com/ml-explore/mlx-swift-lm)
- [Swift Transformers](https://github.com/huggingface/swift-transformers)
- [Swift Hugging Face](https://github.com/huggingface/swift-huggingface)
