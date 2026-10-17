import Foundation

/// WHERE THIS FILE CAME FROM, ANSWERED ONCE.
///
/// The junk doctrine is provenance and nothing else — *acquired-from-a-screen
/// is junk; everything else is UNSURE, not keep* — so "how did this file
/// arrive" is the most load-bearing question the pipeline asks. It was also
/// the most scattered. Before this type existed the answer was reassembled at
/// every site that needed it, out of four raw record fields, and the audit
/// counted the damage:
///
///  * **ELEVEN readings of one tri-state `Bool?`.** `hasCameraMetadata` is
///    `true` / `false` / `nil` and those are three different facts — a camera
///    named itself, a reader looked and found nothing, nobody has looked. Six
///    sites spelled "headerless" as `== false`, three as `!= true`, one as
///    `!(known)`, one collapsed `nil` and `false` together. Two of those
///    spellings disagree on 3,153 assets of the reference roll and on 81% of
///    a real phone's, which is not a style difference, it is two different
///    walls wearing one name.
///  * **ONE SITE FABRICATED THE FIELD.** The wall's rescue qualification
///    copied the record, stamped `hasCameraMetadata = false` onto the copy,
///    and handed the forgery to `ForeignWitness` — because the witness test
///    demanded a proven-false header and the device produces `nil`. A lie
///    told to get past an over-strict reader is a reader that was asking the
///    wrong question; both are gone, and the witness test now takes the
///    caller's READING of the header as an argument.
///  * **FOUR HAND-COPIED DISJUNCTIONS.** `isScreenshot || screenRecording ||
///    savedFromWeb || imported` was written out in `M2VisionPolicy`,
///    `AssetCopies`, `PostVerdict` and `SavedContentProvenance`. Four copies
///    of one sentence is four chances for the next `SourceHint` to reach
///    three of them.
///
/// So: ONE derivation, from the record alone, read by every wall,
/// `AssetCopies`, `SavedContentProvenance`, `PostVerdict` and the mint. It is
/// a pure function of the asset — no plumbing, nothing to keep in sync, and
/// nothing that can go stale between the pipeline's mouth and a per-pair loop
/// deep inside post assembly. `AssetRecord.provenance` is the only door.
///
/// THE THREE STANDINGS, and the doctrine each one carries:
///
///  * `.stated` — the SYSTEM says this file was acquired: a screenshot flag,
///    a screen recording, a web save, a computer import. This is positive
///    evidence and the only kind that convicts on its own.
///  * `.attested` — the file names the lens that wrote it (an EXIF/QuickTime
///    camera header), or it is a Live Photo, whose still/clip pairing only a
///    capture pipeline produces. Positive evidence the other way.
///  * `.estimated` — nothing states anything. This is the owner's UNSURE, and
///    it is the majority of a real roll: on his phone 3,851 of 5,079 assets
///    have no header verdict at all because the original sits in iCloud.
///    `cameraConfidence` carries whatever the roll's own prior
///    (`CameraHeaderPrior`) has to say, and the standing exists precisely so
///    a caller must SPELL OUT that it is leaning on a guess.
///
/// **A GUESS NEVER CONVICTS.** Every accessor below that a wall reads to
/// condemn a frame — `statesAcquisition`, `headerProvenAbsent`,
/// `attestsCapture` — answers from stated or read evidence only. The
/// estimated arm reaches exactly the consumers that already priced it: the
/// condemn-bar ramp, the rescue qualification, and the download-session
/// vouch, each of which asks for it by name. That is not caution for its own
/// sake; it is the 10cc ruling. A clip of a band the owner filmed himself
/// died `junk.savedImage` with an EMPTY rule because it failed to produce
/// papers, and the answer was never a better guess — it was that nothing had
/// accused it.
public struct ProvenanceVerdict: Hashable, Sendable {

    /// WHAT KIND OF ANSWER THIS IS. Not how junky the file is — how much the
    /// pipeline actually knows about where it came from.
    public enum Standing: String, Hashable, Sendable, Codable {
        /// The system states acquisition. Positive evidence of a screen.
        case stated
        /// The file names its lens, or its shape only a camera makes.
        case attested
        /// Nobody has said anything; only the roll's own prior speaks.
        case estimated
    }

    /// EVERY FACT THAT WENT INTO THE STANDING, kept so a verdict can be
    /// explained rather than merely obeyed. A bitmask rather than an array:
    /// this is built inside `AssetCopies.fileRelation`'s pairwise loop, and a
    /// heap allocation per pair is not a diagnostic, it is a bill.
    public struct Evidence: OptionSet, Hashable, Sendable {
        public let rawValue: UInt16
        public init(rawValue: UInt16) { self.rawValue = rawValue }

        /// The OS marked this a screenshot.
        public static let screenshotFlag = Evidence(rawValue: 1 << 0)
        /// A screen recording — a screenshot that moves.
        public static let screenRecordingHint = Evidence(rawValue: 1 << 1)
        /// PNG/WebP/GIF stills, which no camera writes.
        public static let savedFromWebHint = Evidence(rawValue: 1 << 2)
        /// Synced in from a computer.
        public static let importedHint = Evidence(rawValue: 1 << 3)
        /// The header names the camera that shot it.
        public static let cameraHeader = Evidence(rawValue: 1 << 4)
        /// A reader looked at the header and there was none. An ANSWER.
        public static let headerReadAndAbsent = Evidence(rawValue: 1 << 5)
        /// Nobody has read the header. A QUESTION, never an answer.
        public static let headerUnread = Evidence(rawValue: 1 << 6)
        /// The still/clip pairing a capture pipeline alone produces.
        public static let livePhotoPairing = Evidence(rawValue: 1 << 7)
        /// A GPS fix, written by a capture device with Location Services on.
        public static let captureCoordinate = Evidence(rawValue: 1 << 8)
        /// `CameraHeaderPrior` had something to say about the unread header.
        public static let rollHeaderPrior = Evidence(rawValue: 1 << 9)

        private static let ledger: [(Evidence, String)] = [
            (.screenshotFlag, "screenshotFlag"),
            (.screenRecordingHint, "screenRecordingHint"),
            (.savedFromWebHint, "savedFromWebHint"),
            (.importedHint, "importedHint"),
            (.cameraHeader, "cameraHeader"),
            (.headerReadAndAbsent, "headerReadAndAbsent"),
            (.headerUnread, "headerUnread"),
            (.livePhotoPairing, "livePhotoPairing"),
            (.captureCoordinate, "captureCoordinate"),
            (.rollHeaderPrior, "rollHeaderPrior"),
        ]

        /// The evidence list, in a stable order, for a report line.
        public var names: [String] {
            Self.ledger.filter { contains($0.0) }.map(\.1)
        }
    }

    public let standing: Standing
    public let evidence: Evidence
    /// P(a camera wrote this file's header), on `[0, 1]`.
    ///
    /// `1` or `0` when a reader answered; the roll's own estimate when it did
    /// not; `nil` when nobody read the header AND the roll has no prior to
    /// lend — a brand-new install whose library is entirely in iCloud. `nil`
    /// is "no opinion", and every caller has to say out loud what it does
    /// with that.
    public let cameraConfidence: Double?

    /// The one derivation site. Everything else in the tree reads the
    /// accessors below.
    public init(_ asset: AssetRecord) {
        var evidence: Evidence = []
        if asset.isScreenshot { evidence.insert(.screenshotFlag) }
        if asset.sourceHints.contains(.screenRecording) {
            evidence.insert(.screenRecordingHint)
        }
        if asset.sourceHints.contains(.savedFromWeb) {
            evidence.insert(.savedFromWebHint)
        }
        if asset.sourceHints.contains(.imported) {
            evidence.insert(.importedHint)
        }
        if asset.mediaType == .livePhoto { evidence.insert(.livePhotoPairing) }
        if asset.coordinate != nil { evidence.insert(.captureCoordinate) }

        var confidence: Double?
        switch asset.hasCameraMetadata {
        case .some(true):
            evidence.insert(.cameraHeader)
            confidence = 1
        case .some(false):
            evidence.insert(.headerReadAndAbsent)
            confidence = 0
        case .none:
            evidence.insert(.headerUnread)
            if let estimated = asset.cameraHeaderLikelihood {
                evidence.insert(.rollHeaderPrior)
                confidence = min(1, max(0, estimated))
            }
        }

        // STATED OUTRANKS ATTESTED, and it has to: a screenshot of a
        // photograph carries the photograph's header often enough that the
        // reverse order would let the screen flag be argued away by EXIF the
        // screen never wrote.
        if !evidence.isDisjoint(
            with: [
                .screenshotFlag, .screenRecordingHint, .savedFromWebHint,
                .importedHint,
            ]
        ) {
            self.standing = .stated
        } else if !evidence.isDisjoint(with: [.cameraHeader, .livePhotoPairing]) {
            self.standing = .attested
        } else {
            self.standing = .estimated
        }
        self.evidence = evidence
        self.cameraConfidence = confidence
    }

    // MARK: - the questions the tree used to spell out by hand

    /// Does anything SAY screen, or SAY saved — as opposed to merely failing
    /// to say camera? The four-clause disjunction that lived in four files.
    public var statesAcquisition: Bool { standing == .stated }

    /// A reader looked at the header and there was one. Never a guess.
    public var headerAttested: Bool { evidence.contains(.cameraHeader) }

    /// A reader looked at the header and there was NONE. This is the reading
    /// that convicts, and it is deliberately not satisfied by `nil`: 96% of
    /// PROVEN-headerless photos on the labelled roll were clutter, and that
    /// number says nothing whatever about a header nobody has read.
    public var headerProvenAbsent: Bool {
        evidence.contains(.headerReadAndAbsent)
    }

    /// Whether anybody has answered the header question at all. The
    /// denominator of every attestation norm in the tree.
    public var headerWasRead: Bool { !evidence.contains(.headerUnread) }

    /// A GPS fix from the capture device.
    public var hasCaptureCoordinate: Bool {
        evidence.contains(.captureCoordinate)
    }

    /// The file itself vouches for a capture: a camera header, or the Live
    /// Photo pairing that only a capture pipeline produces (measured across
    /// two independent rolls, 1,139 of 1,139 attested Live Photos carry a
    /// header — not most, all).
    public var attestsCapture: Bool {
        !evidence.isDisjoint(with: [.cameraHeader, .livePhotoPairing])
    }

    /// The same question with the roll's own prior admitted, at a bar the
    /// caller names. ONE DIRECTION ONLY: a confident estimate may VOUCH for a
    /// file, never accuse it, so `bar` is always high and the arm can only
    /// ever move an asset from suspect to spared.
    ///
    /// 81% of a real roll answers `nil` here, which is why the stated-only
    /// form above left the download-session gate standing down on the very
    /// phone it was built for.
    public func attestsCapture(vouchingAt bar: Double) -> Bool {
        if attestsCapture { return true }
        guard !headerWasRead, let cameraConfidence else { return false }
        return cameraConfidence >= bar
    }

    /// Whether this frame reads as headerless for a QUALIFICATION — a test
    /// that decides whether a question gets ASKED, never one that condemns.
    ///
    /// A read header answers for itself. An unread one qualifies only when
    /// the roll's own prior puts it far below its header norm (his photo/
    /// no-GPS cell measures 0.07): the bar sits where the estimate is a
    /// statement rather than a shrug, mirroring the download-session gate's
    /// 0.8 in the vouching direction.
    public func readsHeaderless(estimatingBelow bar: Double) -> Bool {
        if headerWasRead { return !headerAttested }
        guard let cameraConfidence else { return false }
        return cameraConfidence <= bar
    }

    /// TWO FILES WHOSE PROVENANCE ANSWERS DIFFER.
    ///
    /// `AssetCopies.videoRelation` used to ask this as
    /// `(lhs.hasCameraMetadata == true) != (rhs.hasCameraMetadata == true)`,
    /// which reads an UNREAD header as a proven-absent one and so called a
    /// camera clip beside an unprobed clip a provenance split — on the
    /// reference roll 3,153 assets are unprobed and on a real phone four
    /// fifths of them are. `nil` is a question; a question is not the
    /// opposite of an answer. So a split needs two answers that actually
    /// disagree.
    public static func answersDiffer(
        _ lhs: ProvenanceVerdict,
        _ rhs: ProvenanceVerdict
    ) -> Bool {
        if lhs.statesAcquisition != rhs.statesAcquisition { return true }
        return (lhs.attestsCapture && rhs.headerProvenAbsent)
            || (rhs.attestsCapture && lhs.headerProvenAbsent)
    }

    /// A one-line explanation, for a diagnostic that has to say WHY.
    public var report: String {
        let confidence = cameraConfidence
            .map { String(format: "%.2f", $0) } ?? "—"
        return "\(standing.rawValue) camera=\(confidence)"
            + " [\(evidence.names.joined(separator: " "))]"
    }
}

extension AssetRecord {
    /// Where this file came from, derived from the record and nothing else.
    ///
    /// Deliberately COMPUTED rather than stamped at intake. A stored verdict
    /// would be a fourth thing to keep in step with the three fields it is
    /// made of, and the pipeline has three doors (`run`, `refresh`,
    /// `EvaluationHarness`) that a stamping pass can be forgotten at — the
    /// exact hole `ReplayPipelineInput.normalized()` was written to close for
    /// `CameraHeaderPrior`. The estimate this reads IS stamped there, once,
    /// and everything on top of it is a handful of bit tests.
    public var provenance: ProvenanceVerdict { ProvenanceVerdict(self) }
}
