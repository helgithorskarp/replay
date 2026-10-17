# Replay

An iPhone camera roll contains years of moments that rarely get another look. Replay turns the photos and videos already on the device into a feed of days, places, and stories worth returning to.

Built by Helgi Þór Skarphéðinsson. This is a personal iOS project in development, shared as source for the portfolio. It is not an App Store release.

## The app

- A globe connects memories to the places where they happened.
- Local indexing groups related photos and videos into posts, with layouts chosen for the actual media.
- Ranking and repetition controls keep the feed varied as the library grows.
- Playback and export use native Apple frameworks; optional vision-language inference runs locally through MLX.

There are no Replay accounts or analytics services. Photo processing and ranking run on the device. This does **not** mean the app makes no network requests: a build without bundled model weights can automatically download its model from Hugging Face over a non-expensive, unconstrained connection, and eligible PhotoKit requests can retrieve originals from the user's iCloud library. The model is approximately 3 GB. Device behavior, permission handling, memory use, and export still require real iPhone testing.

## Structure

| Path | Role |
| --- | --- |
| `Sources/ReplayCore` | Foundation-based grouping, ranking, layout, captions, music selection, persistence models, and synthetic evaluation |
| `Sources/ReplayVLM` | MLX vision-language model loading and inference |
| `ReplayApp` | SwiftUI interface, Metal globe, PhotoKit and Vision adapters, playback and export |
| `Tests/ReplayCoreTests` | Core regression, property, and synthetic tests |
| `ReplayAppTests`, `ReplayUITests` | App observation, playback, layout, and gesture tests |
| `Sources/ReplayEval` and other executable targets | Evaluation, diagnosis, import, export, and rendering tools |
| `Music` | 47 attributed excerpts with a machine-readable license manifest |
| `Tools/globe`, `Tools/loop/gazetteer-build.py` | Reproducible public geography asset generators |

ReplayCore has no external target dependencies. The package as a whole resolves MLX Swift LM, Swift Transformers, and Swift Hugging Face, including their transitive dependencies. `Package.resolved` records the dependency versions used by this snapshot.

## Build and run

Use a Mac with Xcode 26 or newer and a Swift 6.2 or newer toolchain. The app targets iOS 26. Apple Silicon is recommended for the MLX targets. Core logic can be tested on macOS; the iOS-specific behavior requires a device or simulator, and full model inference requires suitable hardware and memory.

```sh
open Replay.xcodeproj
```

1. Select the **Replay** scheme.
2. Choose an iOS 26 simulator or a connected iPhone.
3. For a device, select your own development team and a unique bundle identifier in Signing & Capabilities. No author's signing identity is included.
4. Build and run, then grant limited or full Photos access.

The private photographs and video clips used in the original onboarding demonstration are not included. A fresh clone shows the permission introduction and then uses the library selected on the test device. The normal feed and globe implementations are included.

### Optional model weights

Weights are deliberately excluded from Git. The placeholder at `ReplayApp/Resources/Qwen3-VL-4B-Instruct-4bit` keeps the Xcode resource reference valid. Replay detects that it is not a complete model; grouping and feed construction can continue without inference, while the runtime can download the model separately.

To bundle the model before building, install the Hugging Face CLI in your preferred Python environment and run from the repository root:

```sh
hf download mlx-community/Qwen3-VL-4B-Instruct-4bit \
  --local-dir ReplayApp/Resources/Qwen3-VL-4B-Instruct-4bit
xattr -cr ReplayApp/Resources/Qwen3-VL-4B-Instruct-4bit
```

The current model is [Qwen3-VL-4B-Instruct, quantized for MLX](https://huggingface.co/mlx-community/Qwen3-VL-4B-Instruct-4bit), licensed Apache 2.0 by its publisher. Model files remain ignored. The older local LFM weight-fetch script is not part of this distribution.

## Test and evaluate

```sh
swift test
swift run replay-eval
swift run replay-eval --scenario stress --stress-assets 5000
```

The command-line tools use synthetic inputs by default where supported; tools that inspect a device snapshot or render media require your own inputs. No personal camera-roll index, original media, thumbnail cache, evaluation output, or original Git history is included.

Two device-index compatibility tests depended on a private exported library and are omitted from this public snapshot. The independent persistence source gate is retained, along with the other core tests. Model bundle validation is conditional on weights being present.

For a simulator build without signing:

```sh
xcodebuild -project Replay.xcodeproj -scheme Replay \
  -destination 'generic/platform=iOS Simulator' \
  CODE_SIGNING_ALLOWED=NO build
```

## Verification of this snapshot

Checked on 17 October 2026 with Swift 6.3.3 and Xcode 26.6:

- The Swift package compiled successfully; 772 core tests in 93 suites passed.
- After replacing the remaining private OCR examples with synthetic inputs, all 49 affected tests in five suites passed again.
- All 26 app, app-test, and UI-test Swift files passed a syntax parse. The Xcode project and plist files validated, and all referenced source/resource paths exist.
- An unsigned iOS Simulator build was attempted but could not start: this machine's Xcode installation lacks the required iOS 26.5 platform. A complete native app build and device/UI testing are therefore **not** claimed for this public snapshot.

## Included materials and rights

See [Music/README.md](Music/README.md) for all track credits and [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) for geography, model, and dependency notices. Music files retain their individual CC0 or Creative Commons Attribution licenses. The globe uses public-domain Natural Earth data; the gazetteer is adapted from GeoNames under CC BY 4.0.

This repository is shared for inspection. No blanket open-source license is granted for Replay's own code or branding by this publication. Third-party materials remain governed by their own licenses.

## Public snapshot

This is a clean source snapshot of local revision `7e242fb68f77f8f1ed33be4390bfb20f70c700ef`, with only distribution changes: private material and local history omitted, signing settings removed, missing sample media handled, and setup and attribution documentation updated. It is not a copy of the private development workspace.
