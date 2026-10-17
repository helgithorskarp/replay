// swift-tools-version: 6.2

import PackageDescription

let package = Package(
    name: "Replay",
    platforms: [
        .macOS(.v15),
        .iOS(.v26)
    ],
    products: [
        .library(name: "ReplayCore", targets: ["ReplayCore"]),
        .library(name: "ReplayVLM", targets: ["ReplayVLM"]),
        .executable(name: "replay-eval", targets: ["ReplayEval"]),
        .executable(name: "replay-diag", targets: ["ReplayDiag"]),
        .executable(
            name: "replay-snapshot-export",
            targets: ["ReplaySnapshotExport"]
        ),
        .executable(
            name: "replay-feed-render",
            targets: ["ReplayFeedRender"]
        ),
        .executable(name: "replay-stream-sim", targets: ["ReplayStreamSim"]),
        .executable(name: "replay-pagelab", targets: ["ReplayPageLab"]),
        .executable(name: "replay-ingest", targets: ["ReplayIngest"]),
        .executable(name: "replay-export", targets: ["ReplayExport"])
    ],
    dependencies: [
        // First external dependencies in the project. FastVLM is a built-in
        // model in MLXVLM (`VLMRegistry.fastvlm`), and the FastViTHD vision
        // encoder is implemented in MLX Swift too — so the whole model is one
        // set of MLX weights, with no separate Core ML package to manage.
        .package(
            url: "https://github.com/ml-explore/mlx-swift-lm",
            .upToNextMinor(from: "3.31.4")
        ),
        // mlx-swift-lm 3.x deliberately decoupled itself from the tokenizer and
        // downloader. Its `#huggingFaceTokenizerLoader()` / `#hubDownloader()`
        // macros expand onto `Tokenizers` and `HuggingFace.HubClient`, so both
        // have to be supplied by us.
        .package(
            url: "https://github.com/huggingface/swift-transformers",
            from: "1.3.3"
        ),
        .package(
            url: "https://github.com/huggingface/swift-huggingface",
            from: "0.8.1"
        )
    ],
    targets: [
        .target(
            name: "ReplayCore",
            path: "Sources/ReplayCore"
        ),
        // Model runtime. Kept out of ReplayCore so the core stays dependency
        // free and its tests keep building without MLX.
        .target(
            name: "ReplayVLM",
            dependencies: [
                "ReplayCore",
                .product(name: "MLXVLM", package: "mlx-swift-lm"),
                .product(name: "MLXLMCommon", package: "mlx-swift-lm"),
                .product(name: "MLXHuggingFace", package: "mlx-swift-lm"),
                .product(name: "Tokenizers", package: "swift-transformers"),
                .product(name: "HuggingFace", package: "swift-huggingface")
            ],
            path: "Sources/ReplayVLM"
        ),
        .executableTarget(
            name: "ReplayDiag",
            dependencies: ["ReplayCore"]
        ),
        .executableTarget(
            name: "ReplayStreamSim",
            dependencies: ["ReplayCore"]
        ),
        // The template library's instrument: walks a feed's pages through the
        // same `FeedPageComposer` the phone runs and measures both columns of
        // the before/after with the shipping geometry.
        .executableTarget(
            name: "ReplayPageLab",
            dependencies: ["ReplayCore"],
            path: "Sources/ReplayPageLab"
        ),
        .executableTarget(
            name: "ReplayEval",
            dependencies: ["ReplayCore"],
            path: "Sources/ReplayEval"
        ),
        .executableTarget(
            name: "ReplaySnapshotExport",
            dependencies: ["ReplayCore"],
            path: "Sources/ReplaySnapshotExport"
        ),
        .executableTarget(
            name: "ReplayIngest",
            dependencies: ["ReplayCore"],
            path: "Sources/ReplayIngest"
        ),
        .executableTarget(
            name: "ReplayExport",
            dependencies: ["ReplayCore"],
            path: "Sources/ReplayExport"
        ),
        // Links ReplayCore so the sheets are drawn by the phone's own packer
        // and the phone's own page geometry. A renderer that re-implements
        // either is a renderer that will one day disagree with the phone and
        // be believed anyway — which is exactly what happened to every eye
        // verdict taken off a device-feed sheet before 2026-08-06.
        .executableTarget(
            name: "ReplayFeedRender",
            dependencies: ["ReplayCore"],
            path: "Sources/ReplayFeedRender"
        ),
        .testTarget(
            name: "ReplayCoreTests",
            dependencies: ["ReplayCore"],
            path: "Tests/ReplayCoreTests"
        )
    ]
)
