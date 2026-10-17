import ReplayCore
import SwiftUI

struct DebugInspectorView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            List {
                Section("Index") {
                    LabeledContent("Assets", value: "\(model.indexedAssets.count)")
                    LabeledContent("Signals", value: "\(model.visionSignals.count)")
                    LabeledContent("Sessions", value: "\(model.sessions.count)")
                    LabeledContent("Clusters", value: "\(model.clusters.count)")
                    LabeledContent(
                        "Checkpoint",
                        value: "\(model.scoredAssetCount) scored"
                    )
                    // The two facts the device has to earn for itself, and
                    // the two that were silently missing. A camera-header
                    // number far below the asset count means the junk wall is
                    // running on 0.5 for most of the roll — which is how a
                    // feed of 78% arrives from a harness reporting 92%.
                    LabeledContent(
                        "Camera header",
                        value: "\(model.cameraHeaderCoverage.known)/\(model.cameraHeaderCoverage.total)"
                    )
                    LabeledContent(
                        "Text read ≥1024px",
                        value: "\(model.highResolutionTextCoverage.read)/\(model.highResolutionTextCoverage.total)"
                    )
                }

                // The streamed reveal, on the device where it actually runs.
                // "Locked posts moved" is the one invariant the whole reveal
                // design exists to enforce — nothing you have looked at ever
                // moves — and until this row existed nobody could read it
                // anywhere but a simulator. It must stay at 0.
                if let reveal = model.streamingRevealState {
                    Section("Reveal") {
                        LabeledContent(
                            "Gate",
                            value: reveal.isOpen ? "open" : "closed"
                        )
                        LabeledContent(
                            "Opens at",
                            value: "\(model.revealTargetAssetCount) assets scored"
                        )
                        LabeledContent(
                            "Published depth",
                            value: "\(model.publishedPostDepth)"
                        )
                        LabeledContent("Read depth", value: "\(reveal.seenDepth)")
                        LabeledContent("Locked posts", value: "\(reveal.revealedPostIDs.count)")
                        LabeledContent(
                            "Assemblies that broke the lock",
                            value: "\(reveal.violationCount)"
                        )
                        LabeledContent(
                            "Locked posts moved",
                            value: "\(reveal.movedPostCount)"
                        )
                    }
                }

                // The describer's own account: whether the weights are here,
                // and how much of the feed it has actually looked at.
                Section("Describer") {
                    LabeledContent(
                        "Vision model",
                        value: model.visionModelIsBundled
                            ? "bundled"
                            : model.visionModelBundleIncomplete
                                ? "bundle EMPTY · \(model.visionModelState)"
                                : "\(model.visionModelState)"
                    )
                    LabeledContent(
                        "Frames described", value: "\(model.captionsDescribed)"
                    )
                    LabeledContent(
                        "Posts still owed evidence",
                        value: "\(model.undescribedPostCount)"
                    )
                }

                Section("Browse") {
                    NavigationLink("Sessions and clusters") {
                        ClusterBrowser()
                    }
                    NavigationLink("Asset decisions") {
                        DecisionBrowser()
                    }
                    NavigationLink("Ranking explanations") {
                        RankingBrowser()
                    }
                    NavigationLink("Telling history") {
                        TellingHistoryBrowser()
                    }
                    NavigationLink("Stage timings") {
                        TimingBrowser()
                    }
                }

                Section {
                    Button {
                        Task { await model.exportIndexSnapshot() }
                    } label: {
                        Label("Export Index Snapshot", systemImage: "square.and.arrow.up")
                    }
                } footer: {
                    Text("Identifiers are SHA-256 hashed and coordinates are coarsened. No image, filename, or original identifier is included.")
                }
            }
            .navigationTitle("Debug Inspector")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .sheet(item: $model.shareItem) { item in
            ShareSheet(items: [item.url])
                .presentationDetents([.medium, .large])
        }
    }
}

private struct ClusterBrowser: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        List {
            Section("Sessions") {
                ForEach(model.sessions) { session in
                    DisclosureGroup {
                        Text("\(session.assetIDs.count) assets")
                        Text(session.startDate.formatted())
                        Text(session.endDate.formatted())
                        if let zone = session.localTimeZoneIdentifier {
                            LabeledContent("Timezone", value: zone)
                        }
                    } label: {
                        Text(session.id)
                            .font(.caption.monospaced())
                    }
                }
            }

            Section("Lens candidates") {
                ForEach(model.clusters) { cluster in
                    DisclosureGroup {
                        LabeledContent("Lens", value: cluster.lens.rawValue)
                        LabeledContent("Confidence", value: cluster.confidence.formatted(.number.precision(.fractionLength(3))))
                        LabeledContent("Assets", value: "\(cluster.assetIDs.count)")
                        LabeledContent(
                            "Cohesion",
                            value: cluster.cohesionScore?.formatted(.number.precision(.fractionLength(3))) ?? "unscored"
                        )
                        if let theme = cluster.theme {
                            Text(
                                theme.labelWeights
                                    .sorted { $0.value > $1.value }
                                    .prefix(8)
                                    .map { "\($0.key) \($0.value.formatted(.number.precision(.fractionLength(2))))" }
                                    .joined(separator: "\n")
                            )
                            .font(.caption.monospaced())
                        }
                        ForEach(cluster.assetCohesion, id: \.assetID) { cohesion in
                            Text(
                                "\(cohesion.assetID.suffix(8)) fit \(cohesion.fit.formatted(.number.precision(.fractionLength(3))))"
                            )
                            .foregroundStyle(cohesion.isDemoted ? .red : .secondary)
                            .font(.caption.monospaced())
                        }
                    } label: {
                        VStack(alignment: .leading) {
                            Text(cluster.lens.rawValue)
                            Text(cluster.id)
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .navigationTitle("Clusters")
    }
}

private struct DecisionBrowser: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        List(model.assetDecisions, id: \.assetID) { decision in
            VStack(alignment: .leading, spacing: 3) {
                Text(decision.assetID)
                    .font(.caption.monospaced())
                Text(decision.disposition.debugDescription)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Decisions")
    }
}

private struct RankingBrowser: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        List(model.rankingExplanations, id: \.candidateID) { explanation in
            DisclosureGroup {
                LabeledContent(
                    "Total",
                    value: explanation.total.formatted(.number.precision(.fractionLength(4)))
                )
                ForEach(explanation.components.sorted(by: { $0.key < $1.key }), id: \.key) { key, value in
                    LabeledContent(
                        key,
                        value: value.formatted(.number.precision(.fractionLength(4)))
                    )
                }
                ForEach(explanation.rejectedReasons, id: \.self) {
                    Text($0).foregroundStyle(.red)
                }
            } label: {
                Text(explanation.candidateID)
                    .font(.caption.monospaced())
            }
        }
        .navigationTitle("Ranking")
    }
}

private struct TellingHistoryBrowser: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        List {
            ForEach(model.tellingHistory.sorted(by: { $0.key < $1.key }), id: \.key) { clusterID, records in
                Section(clusterID) {
                    ForEach(Array(records.enumerated()), id: \.offset) { _, record in
                        VStack(alignment: .leading) {
                            Text(record.headline)
                            Text("seed \(record.seed) • \(record.assetIDs.count) assets")
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .navigationTitle("Telling History")
    }
}

private struct TimingBrowser: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        List {
            // Whole-pass totals answer the question the sample list cannot:
            // an index of five thousand assets overwrites the three-hundred
            // sample window within about a hundred assets, so the tail of a
            // pass was all anyone could ever read. Whether indexing is spent
            // downloading or decoding decides which optimisation is worth
            // building, and both stories fit "twenty minutes" equally well.
            if !model.stageTotals.isEmpty {
                Section("Whole pass") {
                    ForEach(model.stageTotals) { total in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(total.stage)
                                Text("\(total.calls) calls · \(total.itemCount) items")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            VStack(alignment: .trailing) {
                                Text(
                                    "\((total.totalMilliseconds / 1_000).formatted(.number.precision(.fractionLength(1)))) s"
                                )
                                .font(.caption.monospacedDigit())
                                Text(
                                    "\(total.meanMilliseconds.formatted(.number.precision(.fractionLength(1)))) ms avg"
                                )
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            Section("Recent samples") {
                ForEach(model.stageTimings) { timing in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(timing.stage)
                            Text("\(timing.itemCount) items")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text("\(timing.durationMilliseconds.formatted(.number.precision(.fractionLength(1)))) ms")
                            .font(.caption.monospacedDigit())
                    }
                }
            }
        }
        .navigationTitle("Timings")
        .task { await model.refreshTimings() }
    }
}

private extension AssetDisposition {
    var debugDescription: String {
        switch self {
        case .pendingVision:
            "pending Vision"
        case .available:
            "available"
        case let .junk(reason):
            "junk: \(reason.rawValue)"
        case let .deduped(keptSiblingID):
            "deduped; kept \(keptSiblingID)"
        case let .cohesionDemoted(clusterID, featureDistance, labelOverlap):
            "demoted in \(clusterID); feature \(featureDistance), labels \(labelOverlap)"
        case let .excluded(rule):
            "excluded: \(rule)"
        }
    }
}
