import CoreImage
import Foundation
import ReplayCore
#if os(iOS)
import Darwin
#endif
import HuggingFace
import MLXHuggingFace
import MLXLMCommon
import MLXVLM
import Tokenizers

/// Produces one plain sentence about what is visible in an image.
///
/// Deliberately *not* a caption writer — and after 2026-08-21 there is no
/// caption writer to be. Asking a vision model for a "fun caption" is how you
/// get the AI-cringe register, and the owner ended two nights of caption work
/// with the same verdict twice before ruling that the words be derivable or
/// absent: a place name and a date, `TimePlaceCaption`, and nothing else.
///
/// What this produces is EVIDENCE. One plain sentence about what is in the
/// frame, banked per asset, read by the editor's twin and outlier arms, the
/// junk walls and the verdict — and by nothing the reader sees. With no model
/// resident the feed is exactly the feed, minus that evidence.
public protocol SceneDescribing: Sendable {
    /// One sentence about the image, or `nil` when no description could be
    /// produced. Returning `nil` rather than throwing is the common case
    /// (no model on disk), and callers must treat it as normal.
    func describe(imageAt url: URL) async throws -> String?

    /// The device path. PhotoKit assets are not files, and the app already
    /// holds a display-size image for the frame it is showing — round-tripping
    /// that through a temporary file to satisfy a URL API would be pure waste.
    func describe(image: CIImage) async throws -> String?
}

/// WHY A LOOK CAME BACK WITH NO SENTENCE.
///
/// Nine seconds of 4B inference and then `nil` is indistinguishable, from the
/// caller's side, from a phone that declined in microseconds — and on the
/// owner's 0816 trace that ambiguity was the whole of the diagnosis: 18 of 19
/// looks at thermal `fair` came back empty, the device could not say whether
/// the weights had refused to load, the evaluation had thrown, the model had
/// answered in a shape the parser does not read, or the sentence had failed a
/// floor. One number per look closes it.
///
/// `Double`-backed because `FirstOpenTrace` fields are numbers, and the table
/// lives here rather than in the App so the harness and the device agree.
public enum DescribeOutcome: Double, Sendable {
    /// A sentence came back.
    case wrote = 0
    /// Thermal or the free-memory floor said no before any GPU work.
    case refusedAdmission = 1
    /// The weights would not load — headroom refusal or a factory error.
    case loadFailed = 2
    /// The evaluation itself threw.
    case generateFailed = 3
    /// The model returned no text at all.
    case emptyGeneration = 4
    /// Text came back carrying none of the labels the prompt asked for.
    case unlabelled = 5
    /// A labelled line that did not survive `tidy`'s length floor.
    case tooShort = 6
    /// A repetition loop, refused whole.
    case degenerate = 7
}

/// What one look cost and what became of it. Never a refusal of its own: this
/// only testifies.
public struct DescribeReport: Sendable {
    public var outcome: DescribeOutcome
    /// Wall-clock across admission, load and evaluation.
    public var milliseconds: Double
    /// Characters the model actually produced, before any parsing. The one
    /// number that separates "the model said nothing" from "the model said
    /// plenty and the parser read none of it".
    public var characters: Int
    /// Tokens generated, and whether generation stopped because it ran out of
    /// budget rather than because the model finished. `-1` when unknown.
    public var tokens: Int
    public var hitTokenCeiling: Bool
    /// The thrown error's text, for the on-device debug list. Never traced —
    /// `FirstOpenTrace` carries numbers.
    public var error: String?

    public init(
        outcome: DescribeOutcome,
        milliseconds: Double = 0,
        characters: Int = 0,
        tokens: Int = -1,
        hitTokenCeiling: Bool = false,
        error: String? = nil
    ) {
        self.outcome = outcome
        self.milliseconds = milliseconds
        self.characters = characters
        self.tokens = tokens
        self.hitTokenCeiling = hitTokenCeiling
        self.error = error
    }

    /// Whether the GPU was actually asked to do something. A refusal is not a
    /// measurement, and the caption budget divides by these.
    public var paidForInference: Bool {
        switch outcome {
        case .refusedAdmission, .loadFailed: false
        default: true
        }
    }
}

/// One look at a photograph: the sentence for the index, and the account of
/// what happened.
///
/// IT USED TO CARRY THE FEED'S WORDS TOO — a headline and a subhead, written
/// by the same call that read the photograph. They died on 2026-08-21 with
/// the writer. The sentence stays, and it is EVIDENCE: the editor's twin and
/// outlier arms read it, the junk walls read it, and nothing that speaks to
/// the reader does.
public struct SceneWriting: Sendable {
    public var description: String?
    public var report: DescribeReport

    public init(description: String? = nil, report: DescribeReport) {
        self.description = description
        self.report = report
    }
}

/// Where the weights come from.
public enum ModelSource: Sendable {
    /// A directory already on disk. This is the device path: the download
    /// manager owns fetching, and the runtime only ever loads what is local.
    case directory(URL)
    /// Pull from the Hugging Face hub on demand, caching in the default hub
    /// location. Convenient for the macOS harness; not the device path.
    case hub(id: String)
}

public struct FastVLMSceneDescriber: SceneDescribing {
    /// LFM2.5-VL-450M, 8-bit (~480 MB). Replaces FastVLM-0.5B for two
    /// reasons, in order:
    /// 1. LICENCE — FastVLM's weights carry Apple's ML Research licence
    ///    ("Research Purposes... excluding any commercial product"), so they
    ///    can never ship. LFM Open License v1.0 permits commercial use below
    ///    $10M annual revenue.
    /// 2. QUALITY — on the 31-frame bake-off against FastVLM, LFM2-VL-450M
    ///    and SmolVLM2 (disqualified: same hallucinated sentence across
    ///    unrelated frames), LFM2.5 scored 10/10 on the pixel-adjudicated
    ///    set with zero hallucinations on the adversarial frames, reads
    ///    overlay text and circled-face poster tells (free saved-content
    ///    signals), and runs ~2x faster in this exact Swift stack. The 8-bit
    ///    build matched bf16 on the same probes.
    /// (The type keeps its historical name; it is a generic MLXVLM describer.)
    /// Qwen3-VL-4B-Instruct 4-bit (~2.9 GB) replaces LFM2.5-VL-450M after
    /// the 12-frame bake-off on his own roll (bench-*.json, 0809): the 4B
    /// wrote "a green aurora dancing in the dark sky above a snow-covered
    /// landscape" where the 450M saw a sky and the 2B saw "a green light
    /// over a city" — and the 2B degenerated outright on the graduation
    /// frame. His call: "the literal best we can". The memory price is paid
    /// by the admission gates, not by risk: descriptions are a background
    /// trickle behind thermal + free-memory + reader-idle checks, so a
    /// refusal slows the backfill and can never kill a scroll.
    public static let defaultModelID = "mlx-community/Qwen3-VL-4B-Instruct-4bit"

    /// Observation, not composition. "Do not begin with 'The image shows'" is
    /// load-bearing: every VLM opens that way by default and the preamble
    /// then survives into the caption.
    ///
    /// RECOGNITION IS INVITED, GUESSING IS NOT. The 450M-era prompt said
    /// "do not guess names" and the 4B obeyed it into blandness — Stanford
    /// scarves described as "a 'S' logo" ("this model is probably good
    /// enough to use its full power" — his call, 0809). A name the model
    /// recognises or can read is exactly what `properNouns` downstream is
    /// built to harvest, measured 4-for-4 against GPS it never saw; the
    /// brake that remains is "never guess a name you are not sure of" — and
    /// since 0821 a recognised name reaches no headline at all, only the
    /// evidence arms, so the cost of a wrong one is a wall that misfires
    /// rather than a lie the reader reads.
    public static let defaultPrompt = """
        Describe this photo in one plain sentence. Say what the people are \
        doing, where it looks like, and anything unusual or specific. If \
        you recognise a brand, a team, a landmark, or an institution, or \
        its name is clearly readable in the frame, say the name. Be \
        concrete and factual. Do not begin with "The image shows" or "This \
        image". Never guess a name you are not sure of. Do not add \
        commentary.
        """

    private let source: ModelSource
    private let residency: ModelResidency
    private let prompt: String

    public init(
        source: ModelSource = .hub(id: FastVLMSceneDescriber.defaultModelID),
        residency: ModelResidency = .shared,
        prompt: String = FastVLMSceneDescriber.defaultPrompt
    ) {
        self.source = source
        self.residency = residency
        self.prompt = prompt
    }

    public func describe(imageAt url: URL) async throws -> String? {
        let looked = await describeReporting(input: .url(url))
        if let error = looked.thrown { throw error }
        return looked.writing.description
    }

    public func describe(image: CIImage) async throws -> String? {
        let looked = await describeReporting(input: .ciImage(image))
        if let error = looked.thrown { throw error }
        return looked.writing.description
    }

    /// The sentence-only look, with the account of what happened attached.
    ///
    /// `thrown` is handed back rather than raised so the caller can decide:
    /// the protocol methods above re-throw to keep their historical contract,
    /// and the App reads the report instead. The two must never disagree,
    /// which is why there is one implementation.
    public func describeReporting(
        image: CIImage
    ) async -> (writing: SceneWriting, thrown: (any Error)?) {
        await describeReporting(input: .ciImage(image))
    }

    private func describeReporting(
        input: UserInput.Image
    ) async -> (writing: SceneWriting, thrown: (any Error)?) {
        // Low temperature: this is a reporting task, and sampling variety here
        // shows up downstream as invented detail.
        let looked = await look(
            input: input, prompt: prompt, maxTokens: 80, temperature: 0.2
        )
        var report = looked.report
        guard let raw = looked.raw else {
            return (SceneWriting(report: report), looked.thrown)
        }
        let tidied = Self.tidyReporting(raw)
        report.outcome = tidied.outcome
        return (
            SceneWriting(description: tidied.text, report: report), looked.thrown
        )
    }

    /// One evaluation, from the admission question to the raw string, with
    /// every way it can end named. Everything above this is parsing.
    private func look(
        input: UserInput.Image,
        prompt: String,
        maxTokens: Int,
        temperature: Float
    ) async -> (raw: String?, report: DescribeReport, thrown: (any Error)?) {
        let startedAt = ContinuousClock.now
        func elapsed() -> Double {
            let duration = startedAt.duration(to: .now)
            return Double(duration.components.seconds) * 1_000
                + Double(duration.components.attoseconds) / 1e15
        }

        // ADMISSION, BEFORE ANY GPU WORK IS COMMITTED. When a Metal command
        // buffer fails, `mlx::core::gpu::check_error` throws a C++ exception
        // inside the buffer's completion handler — a thread with no catch
        // anywhere — and the process dies. Three .ips files off the owner's
        // phone (0807–0808) end exactly there, mid-scroll. The conditions
        // that produce buffer failures are the ones checked here: sustained
        // thermal pressure and a memory floor the transients (activations,
        // KV cache, image encoder) would punch through. Declining returns
        // nil, and nil is a template caption — the contract this service has
        // always had.
        guard Self.admitsInferenceNow() else {
            return (
                nil,
                DescribeReport(outcome: .refusedAdmission, milliseconds: elapsed()),
                nil
            )
        }

        // One evaluation at a time, across every caller. See `InferenceGate`.
        await InferenceGate.shared.acquire()
        // Conditions can rot while queued behind another evaluation; the
        // recheck is free compared to what a doomed buffer costs.
        guard Self.admitsInferenceNow() else {
            await InferenceGate.shared.release()
            return (
                nil,
                DescribeReport(outcome: .refusedAdmission, milliseconds: elapsed()),
                nil
            )
        }

        let container: ModelContainer
        do {
            container = try await loadContainer()
        } catch {
            await InferenceGate.shared.release()
            return (
                nil,
                DescribeReport(
                    outcome: .loadFailed,
                    milliseconds: elapsed(),
                    error: String(describing: error)
                ),
                error
            )
        }

        do {
            let generated = try await Self.generate(
                container: container,
                input: input,
                prompt: prompt,
                maxTokens: maxTokens,
                temperature: temperature
            )
            await InferenceGate.shared.release()
            let report = DescribeReport(
                outcome: generated.text.isEmpty ? .emptyGeneration : .wrote,
                milliseconds: elapsed(),
                characters: generated.text.count,
                tokens: generated.tokens,
                hitTokenCeiling: generated.hitCeiling
            )
            return (generated.text.isEmpty ? nil : generated.text, report, nil)
        } catch {
            await InferenceGate.shared.release()
            return (
                nil,
                DescribeReport(
                    outcome: .generateFailed,
                    milliseconds: elapsed(),
                    error: String(describing: error)
                ),
                error
            )
        }
    }

    /// The evaluation itself, plus the two numbers that separate "the model
    /// stopped because it was finished" from "the model stopped because it ran
    /// out of budget". `streamDetails` is the same generation `respond` runs —
    /// `respond` is that stream with the completion record thrown away.
    private static func generate(
        container: ModelContainer,
        input: UserInput.Image,
        prompt: String,
        maxTokens: Int,
        temperature: Float
    ) async throws -> (text: String, tokens: Int, hitCeiling: Bool) {
        // Built straight from the container rather than inside a
        // `perform { context in ... }` closure: that closure is `@Sendable`
        // and `UserInput.Image` is not `Sendable`, so the image cannot
        // cross into it. `ChatSession` accepts the container directly.
        let session = ChatSession(
            container,
            generateParameters: GenerateParameters(
                maxTokens: maxTokens, temperature: temperature
            )
        )
        var text = ""
        var tokens = -1
        var hitCeiling = false
        for try await item in session.streamDetails(to: prompt, images: [input]) {
            if let chunk = item.chunk { text += chunk }
            if let info = item.info {
                tokens = info.generationTokenCount
                if case .length = info.stopReason { hitCeiling = true }
            }
        }
        return (text, tokens, hitCeiling)
    }

    /// The residency key for a set of weights.
    ///
    /// One definition, because there are now two askers: the loader, and
    /// `SceneDescriptionService`, which has to be able to look up whether
    /// these exact weights have already refused to load WITHOUT attempting
    /// one. A second hand-written copy of a key format is a lookup that
    /// silently never matches.
    public static func residencyKey(for source: ModelSource) -> String {
        switch source {
        case .directory(let url): "fastvlm:\(url.path)"
        case .hub(let id): "fastvlm:\(id)"
        }
    }

    private func loadContainer() async throws -> ModelContainer {
        let key = Self.residencyKey(for: source)

        // The weights on disk are the best available estimate of what they will
        // occupy once resident, and it is an estimate we can take for free
        // before allocating anything.
        let bytes: Int
        if case .directory(let directory) = source {
            bytes = Self.byteCount(of: directory)
        } else {
            bytes = 0
        }

        return try await residency.container(for: key, requiring: bytes) {
            switch source {
            case .directory(let directory):
                try await VLMModelFactory.shared.loadContainer(
                    from: directory,
                    using: #huggingFaceTokenizerLoader()
                )
            case .hub(let id):
                try await VLMModelFactory.shared.loadContainer(
                    from: #hubDownloader(),
                    using: #huggingFaceTokenizerLoader(),
                    configuration: ModelConfiguration(id: id)
                )
            }
        }
    }

    /// Whether the device can be trusted to complete a Metal command buffer
    /// right now. MLX turns a failed buffer into an uncatchable C++ throw on
    /// Metal's completion thread, so the only safe place to say no is before
    /// the buffer exists.
    ///
    /// - `.serious` thermal: the GPU is already being throttled and buffer
    ///   timeouts are how that surfaces. `.critical` needs no argument.
    /// - Memory: `ModelResidency` checks headroom once, at load. The
    ///   transients of ONE evaluation (activations, KV cache, image encoder)
    ///   arrive per call, and an allocator refusal inside a command buffer is
    ///   the same uncatchable death.
    ///
    ///   THE ENVELOPE WAS MEASURED FOR A 0.5B AND THE SHIPPING MODEL IS A 4B.
    ///   That was true for eleven days and the comment here said so, choosing
    ///   to leave 300 MB in place rather than invent a number nobody had
    ///   measured — sound reasoning with one flaw: a floor that is too LOW on
    ///   the one path whose failure mode is an uncatchable process death is
    ///   not a conservative choice, it is the dangerous direction. The 4B's
    ///   envelope has now been measured off the 0819 device trace and the
    ///   floor re-derived from it; `DescriberMemoryFloor` carries both the
    ///   numbers and the sessions they came from.
    ///
    /// PUBLIC because the App has to ask the question BEFORE it commits to a
    /// window of inference, not only inside one — the describe queue asks it
    /// before every look.
    ///
    /// THE RULE ITSELF LIVES IN CORE (`DescribeAdmission`) — one vocabulary,
    /// thermal AND the memory arm, shared with the background window and the
    /// queue's scripted-phone tests. This is only the reading: this process's
    /// thermal state and its per-process jetsam headroom, handed to the one
    /// place that decides.
    public static func admitsInferenceNow() -> Bool {
        inferenceRefusalNow() == nil
    }

    /// The same reading, keeping the REASON — because a phone that refuses for
    /// heat and a phone that refuses for memory need different waits, and
    /// collapsing them to a Bool was three two-minute sleeps on a cool phone
    /// in the 0821 trace. See `DescribeAdmission.refusal`.
    public static func inferenceRefusalNow() -> DescribeRefusal? {
        #if os(iOS)
        let available = ModelResidency.availableMemory()
        #else
        let available: Int? = nil
        #endif
        return DescribeAdmission.refusal(
            thermal: ThermalLevel(
                processInfoRawValue: ProcessInfo.processInfo.thermalState.rawValue
            ),
            availableMemoryBytes: available
        )
    }

    /// Preambles the prompt does not reliably suppress, plus trailing chatter.
    /// Anything left over gets echoed into a caption, so it is cheaper to strip
    /// here than to teach the caption layer to ignore it.
    private static let preambles = [
        "the image shows", "this image shows", "the photo shows",
        "this photo shows", "the image depicts", "this image depicts",
        "in this image,", "in the image,", "in this photo,", "in the photo,",
        "the image features", "this image features", "the image captures",
        "this appears to be", "the image is", "this is an image of",
        "this is a photo of"
    ]

    /// The model's unprocessed answer to an arbitrary prompt. For diagnosing
    /// what it is actually saying when a parser rejects it — guessing at that
    /// from a nil is how a prompt gets "fixed" in the wrong direction.
    public func rawResponse(
        image: CIImage,
        prompt overridePrompt: String,
        maxTokens: Int = 80,
        temperature: Float = 0.7
    ) async throws -> String {
        try await rawResponseReporting(
            image: image,
            prompt: overridePrompt,
            maxTokens: maxTokens,
            temperature: temperature
        ).text
    }

    /// `rawResponse` plus the token count and whether generation stopped
    /// because it ran out of budget. The harness needs both to tell a prompt
    /// the model ignored from an answer the ceiling cut in half.
    public func rawResponseReporting(
        image: CIImage,
        prompt overridePrompt: String,
        maxTokens: Int = 80,
        temperature: Float = 0.7
    ) async throws -> (text: String, tokens: Int, hitCeiling: Bool) {
        let container = try await loadContainer()
        return try await Self.generate(
            container: container,
            input: .ciImage(image),
            prompt: overridePrompt,
            maxTokens: maxTokens,
            temperature: temperature
        )
    }

    /// ONE LOOK, ONE ARTIFACT — the evidence sentence for the index, from the
    /// model actually holding the photograph.
    ///
    /// IT USED TO WRITE THE CAPTION TOO. The same call asked for a HEADLINE
    /// and a SUBHEAD, and the feed's words came back from the model that had
    /// just read the frame. Two nights of caption work ended on the same
    /// verdict, and on 2026-08-21 the owner closed the question: no model
    /// words, ever. The prompt below asks for the sentence and nothing else,
    /// which is also the cheapest it has ever been — 170 tokens of a
    /// three-field answer became 80 of one.
    public func describeAndWriteReporting(
        image: CIImage
    ) async -> (writing: SceneWriting, thrown: (any Error)?) {
        // THE GATES BELONG ON THE PATH THAT SHIPS. They were written for
        // `describe(input:)` and stayed there when the writer moved here, so
        // every look the owner has ever paid for was generated with no
        // thermal check and no serialisation — which is visible in his trace
        // as a phone at thermal state `serious` still being handed 4B
        // inferences, and is a fair part of what he described as "laggy".
        //
        // Declining is a supported outcome and always was: a nil here means
        // the post keeps the evidence it already had.
        let looked = await look(
            input: .ciImage(image),
            prompt: Self.descriptionPrompt(),
            maxTokens: 80,
            temperature: 0.7
        )
        var report = looked.report
        guard let raw = looked.raw else {
            return (SceneWriting(report: report), looked.thrown)
        }
        // THE PARSER IS A WALL. See `WriterAnswer` — a model that decorates
        // its own label, or answers in prose, cleared none of the prefixes
        // the shipping reader required, and the caller could not tell that
        // from a model that said nothing at all.
        let parsed = WriterAnswer.parse(raw)
        var description: String?
        if let described = parsed.description {
            let tidied = Self.tidyReporting(described)
            description = tidied.text
            report.outcome = tidied.outcome
        } else {
            report.outcome = .unlabelled
        }
        return (
            SceneWriting(description: description, report: report),
            looked.thrown
        )
    }

    /// The evidence prompt. What survives of `combinedPrompt` is its first
    /// field, verbatim — the one the describer's own tidy and degeneration
    /// guards were fitted against.
    public static func descriptionPrompt() -> String {
        """
        Look at this photo and answer with exactly one line.

        DESCRIPTION: one plain factual sentence — what the people are \
        doing, where it looks like, anything unusual or specific. If you \
        recognise a brand, a team, a landmark, or an institution, or its \
        name is clearly readable in the frame, say the name. Never guess \
        a name you are not sure of. Do not begin with "The image shows".

        \(Self.formatInstruction)
        """
    }

    /// THE THREE DOTS WERE THE BUG.
    ///
    /// The prompt used to close with a worked example of its own format —
    ///
    ///     Answer in exactly this format:
    ///     DESCRIPTION: ...
    ///     HEADLINE: ...
    ///     SUBHEAD: ...
    ///
    /// — and Qwen3-VL-4B copies it. Run against five of the owner's own
    /// photographs on macOS with the shipped weights (0819), four of the five
    /// answers were the template and nothing else: `DESCRIPTION:` / `HEADLINE:`
    /// / `SUBHEAD:` with empty values, ten tokens, two seconds; one answered
    /// the literal `DESCRIPTION:...` in three tokens. One photo in five got
    /// real words. That is the device failure exactly: `describeAttempted`
    /// true, `sceneDescription` nil, no copy, `cause: 1` on 18 of 19 looks at
    /// fair thermal — the nine seconds were the image encoder and the prefill,
    /// and the model then wrote the placeholder it had been shown.
    ///
    /// The project already knew this shape: 17 of 147 outputs echoing a line
    /// from the prompt's own example is written into `SceneDescriptionReader`'s
    /// header from 0809. It was fixed for the caption prompt and left standing
    /// here.
    ///
    /// So the example goes and the instruction stays. Ablates through
    /// `REPLAY_DISABLE=captions.writerPromptNoPlaceholders`, which puts the
    /// three dots back — the comparison has to remain runnable.
    static var formatInstruction: String {
        if RuleSwitches.isDisabled("captions.writerPromptNoPlaceholders") {
            return """
                Answer in exactly this format:
                DESCRIPTION: ...
                """
        }
        return """
            Write exactly one line and nothing else. Begin it with \
            DESCRIPTION:, and put the actual words after the label. Never \
            leave the label with nothing after it.
            """
    }

    static func byteCount(of directory: URL) -> Int {
        guard let walker = FileManager.default.enumerator(
            at: directory,
            includingPropertiesForKeys: [.fileSizeKey]
        ) else { return 0 }
        var total = 0
        for case let url as URL in walker {
            total += (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        }
        return total
    }

    static func tidy(_ raw: String) -> String? {
        tidyReporting(raw).text
    }

    /// `tidy`, saying which floor it was that refused. Three different bugs
    /// wear one nil here — a model that said nothing, a sentence too short to
    /// be a sentence, and a repetition loop — and on device they were
    /// indistinguishable.
    static func tidyReporting(
        _ raw: String
    ) -> (text: String?, outcome: DescribeOutcome) {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return (nil, .emptyGeneration) }

        // Keep the first sentence only. The prompt asks for one; models
        // routinely give three, and the extras are where speculation lives.
        if let end = text.firstIndex(where: { $0 == "." || $0 == "\n" }) {
            let head = String(text[text.startIndex..<end])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if head.count >= 12 { text = head }
        }

        var lowered = text.lowercased()
        for preamble in preambles where lowered.hasPrefix(preamble) {
            text = String(text.dropFirst(preamble.count))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            lowered = text.lowercased()
            break
        }

        text = text.trimmingCharacters(in: CharacterSet(charactersIn: " .,:;"))
        guard text.count >= 12 else { return (nil, .tooShort) }

        // A repetition loop is refused whole: nil keeps the post on its
        // honest date and leaves the frame eligible for a saner look later.
        // See `SceneDescriptionReader.looksDegenerate` — the sheep post.
        guard !SceneDescriptionReader.looksDegenerate(text) else {
            return (nil, .degenerate)
        }

        // Lowercase a leading capital only when the word is not a name, so
        // "Two people ..." reads as a fragment the caption layer can use while
        // "Lisbon rooftop ..." keeps its proper noun.
        return (text, .wrote)
    }
}
