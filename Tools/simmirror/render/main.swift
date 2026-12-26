// render <invented.json> <folder> [--only name,name] [--scale 0.125] [--samples 32] [--set key=value]
// Takes the photographs that the list describes.
import Foundation
import simd

/// What the list says about one photograph; what a photograph does not say its occasion does.
struct Settings {
    var values: [String: Any]
    func number(_ key: String, _ other: Float = 0) -> Float { (values[key] as? NSNumber)?.floatValue ?? other }
    func whole(_ key: String, _ other: Int = 0) -> Int { (values[key] as? NSNumber)?.intValue ?? other }
    func word(_ key: String, _ other: String = "") -> String { values[key] as? String ?? other }
    func list(_ key: String) -> [Float]? { (values[key] as? [NSNumber])?.map(\.floatValue) }
    func three(_ key: String, _ other: V3 = .zero) -> V3 {
        list(key).flatMap { $0.count >= 3 ? V3($0[0], $0[1], $0[2]) : nil } ?? other
    }
    func four(_ key: String, _ other: V4) -> V4 {
        guard let l = list(key) else { return other }
        var v = other
        for n in 0..<min(4, l.count) { v[n] = l[n] }
        return v
    }
}

/// How high the sun stands, in degrees, at a place and a moment.
func sunHeight(latitude: Double, longitude: Double, at date: Date) -> Double {
    let d = date.timeIntervalSince1970 / 86_400 - 10_957.5
    let r = Double.pi / 180
    let g = (357.529 + 0.98560028 * d) * r
    let q = 280.459 + 0.98564736 * d
    let l = (q + 1.915 * sin(g) + 0.020 * sin(2 * g)) * r
    let e = 23.439 * r
    let ascension = atan2(cos(e) * sin(l), cos(l))
    let fall = asin(sin(e) * sin(l))
    let hour = (280.46062 + 360.98564737 * d + longitude) * r - ascension
    return asin(sin(latitude * r) * sin(fall) + cos(latitude * r) * cos(fall) * cos(hour)) / r
}

func frame(_ s: Settings, _ scene: Scene, width: Int, height: Int, sun: Float) -> Frame {
    var f = Frame()
    let mm = s.number("mm", 26)
    let long: Float = 17.31 / mm
    let short: Float = 12.98 / mm
    let half = width == height ? V2(short, short) : (width < height ? V2(short, long) : V2(long, short))
    var eye = s.three("eye")
    var look = s.three("look")
    if let ground = scene.ground {
        if let up = s.values["above"] as? NSNumber { eye.y = ground(eye.x, eye.z) + up.floatValue }
        if let up = s.values["lookAbove"] as? NSNumber { look.y = ground(look.x, look.z) + up.floatValue }
    }
    let drift = s.three("drift") * s.number("second")  // a camera that moves, metres a second
    eye += drift
    look += drift
    let forward = simd_normalize(look - eye)
    let roll = s.number("roll") * .pi / 180
    let north = abs(forward.y) > 0.999 ? V3(0, 0, -1) : V3(0, 1, 0)
    let right0 = simd_normalize(simd_cross(forward, north))
    let up0 = simd_cross(right0, forward)
    let right = right0 * cos(roll) + up0 * sin(roll)
    let up = up0 * cos(roll) - right0 * sin(roll)
    f.eye = V4(eye, s.number("aperture"))
    f.right = V4(right * half.x, s.number("focus", simd_distance(eye, look)))
    f.up = V4(up * half.y, s.number("second"))
    f.forward = V4(forward, 1e9)
    let turn = s.number("sunTurn") * .pi / 180
    let high = s.number("sunHeight", sun) * .pi / 180
    f.sun = V4(cos(high) * sin(turn), sin(high), -cos(high) * cos(turn), s.number("sunSize", 0.27) * .pi / 180)
    f.sunlight = V4(s.number("sunlight", 10), s.number("stars"), 0, 0)
    f.air = s.four("air", V4(1, 1, 0, 0.6))
    f.mist = s.four("mist", V4(0, 0.01, 0, 0))
    f.mistColour = s.four("mistColour", V4(1, 1, 1, 1))
    f.cloud = s.four("cloud", .zero)
    f.cloudShape = s.four("cloudShape", V4(3000, 0, 0, 0))
    f.cirrus = s.four("cirrus", V4(0, 9000, 1.6, 0.6))
    f.water = s.four("water", f.water)
    f.waterSwallows = s.four("waterSwallows", f.waterSwallows)
    f.waterColour = s.four("waterColour", f.waterColour)
    f.extra = (
        s.four("extra", V4(1, 0, 0.3, 0)), s.four("extra1", V4(0, 0, 0, 1)),
        s.four("extra2", V4(0, 0.6, 0, 0.0007)), s.four("extra3", V4(1, 1, 6, 0.03))
    )
    var flags: UInt32 = 0
    if f.air.x > 0 || f.air.y > 0 { flags |= Flag.air }
    if f.mist.x > 0 { flags |= Flag.mist }
    if f.cloud.z > 0 { flags |= Flag.cloud }
    if s.number("stars") > 0 { flags |= Flag.stars }
    if s.values["extra3"] != nil && s.whole("aurora") > 0 { flags |= Flag.veil }
    if s.whole("caustics") > 0 { flags |= Flag.caustics }
    if s.whole("noSun") > 0 { flags |= Flag.noSun }
    if s.whole("blackSky") > 0 { flags |= Flag.blackSky }
    f.size = SIMD4(UInt32(width), UInt32(height), 0, UInt32(s.whole("seed", 1)))
    f.counts = SIMD4(UInt32(scene.lamps.count), UInt32(s.whole("bounces", 4)), flags, 0)
    return f
}

func look(_ s: Settings, metered: Float) -> Look {
    var l = Look()
    l.light = V4(metered * exp2(s.number("ev")), s.number("warm"), s.number("tint"), s.number("colour", 1.08))
    l.curve = V4(s.number("contrast", 1.12), s.number("lift", 0.14), s.number("black", 1), s.number("fade", 0.5))
    l.lens = V4(
        s.number("glare", 0.045), s.number("falloff", 0.32), s.number("grain", 0.020), s.number("sharp", 0.6))
    l.more = V4(s.number("glow", 0.05), Float(s.whole("seed", 1)), s.number("fringe", 0.0012), s.number("calm"))
    return l
}

func main() throws {
    var words = Array(CommandLine.arguments.dropFirst())
    var options: [String: String] = [:]
    var sets: [String: Any] = [:]
    while let at = words.firstIndex(where: { $0.hasPrefix("--") }), at + 1 < words.count {
        if words[at] == "--set" {
            let pair = words[at + 1].split(separator: "=", maxSplits: 1).map(String.init)
            sets[pair[0]] =
                (try? JSONSerialization.jsonObject(with: Data(pair[1].utf8), options: .fragmentsAllowed)) ?? pair[1]
        } else {
            options[words[at]] = words[at + 1]
        }
        words.removeSubrange(at...(at + 1))
    }
    guard words.count == 2 else {
        throw Failure("render <invented.json> <folder> [--only names] [--scale x] [--samples n] [--set key=value]")
    }
    let out = URL(fileURLWithPath: words[1])
    let here = URL(fileURLWithPath: options["--shaders"] ?? CommandLine.arguments[0] + "/..").standardizedFileURL
    let cache = URL(fileURLWithPath: options["--cache"] ?? words[1] + "/land")
    guard
        let list = try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: words[0])))
            as? [String: Any],
        let occasions = list["occasions"] as? [[String: Any]]
    else { throw Failure("no occasions in \(words[0])") }
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    let only = options["--only"].map { Set($0.split(separator: ",").map(String.init)) }
    let scale = Float(options["--scale"] ?? "1")!
    let renderer = try Renderer(shaders: here)
    var known: (key: String, scene: Scene, stage: Renderer.Stage)?
    for occasion in occasions {
        for shot in occasion["shots"] as? [[String: Any]] ?? [] {
            guard let name = shot["name"] as? String,
                only.map({ $0.contains(name) || $0.contains(occasion["name"] as? String ?? "") }) ?? true
            else { continue }
            var values = occasion["all"] as? [String: Any] ?? [:]
            values.merge(shot) { $1 }
            values.merge(sets) { $1 }
            let s = Settings(values: values)
            let began = Date()
            let clip = s.word("clip") != "" || s.number("seconds") > 0
            let whole: (Int, Int) =
                switch s.word("shape", "tall") {
                case "wide": (3200, 2400)
                case "square": (2400, 2400)
                default: clip ? (1080, 1440) : (2400, 3200)
                }
            // Fog and leaves cost much and hold no fine detail: such a picture is drawn smaller and enlarged.
            let share = scale * s.number("share", 1)
            let w = Int(Float(whole.0) * share)
            let h = Int(Float(whole.1) * share)
            let size = (Int(Float(whole.0) * scale), Int(Float(whole.1) * scale))
            let clock = DateFormatter()
            clock.locale = Locale(identifier: "en_US_POSIX")
            clock.dateFormat = "yyyy-MM-dd HH:mm"
            clock.timeZone = TimeZone(identifier: occasion["zone"] as? String ?? "UTC")
            let place = occasion["at"] as? [Double] ?? [0, 0]
            let day = shot["day"] as? String ?? occasion["day"] as? String ?? "2025-06-01"
            let when = clock.date(from: day + " " + s.word("time", "12:00"))!
            let sun = sunHeight(latitude: place[0], longitude: place[1], at: when)
            let key = s.word("scene") + (values["build"].map { "\($0)" } ?? "")
            if known?.key != key {
                known = nil
                let scene = try makeScene(
                    s.word("scene"), Settings(values: values["build"] as? [String: Any] ?? [:]), cache: cache)
                known = (key, scene, try renderer.stage(scene))
            }
            let (scene, stage) = (known!.scene, known!.stage)
            let film = renderer.device.makeBuffer(length: w * h * 16, options: .storageModeShared)!
            let samples = Int(options["--samples"] ?? "") ?? s.whole("samples", 72)
            func take(_ second: Float) throws -> Frame {
                var now = s
                if second > 0 {
                    now.values["second"] = NSNumber(value: second)
                    now.values["seed"] = NSNumber(value: s.whole("seed", 1) + Int(second * 30))
                }
                var f = frame(now, scene, width: w, height: h, sun: Float(sun))
                let sky = try renderer.sky(&f)
                if s.values["ambient"] != nil { f.ambient = V4(s.three("ambient"), 0) }
                // A first look finds the exposure, and with it the brightest a single sample may be.
                if known?.key == key, exposure == nil {
                    try renderer.expose(f, stage, sky, samples: 4, on: film)
                    exposure = renderer.meter(film, w, h)
                }
                f.forward.w = s.number("brightest", 40) / s.number("exposure", exposure!)
                try renderer.expose(f, stage, sky, samples: samples, on: film)
                return f
            }
            var exposure: Float?
            if clip {
                let reel = try Reel(out.appendingPathComponent(name + ".mov"), size.0 & ~1, size.1 & ~1)
                // A slow shutter: some of the light of the frames before stays on the film,
                // and the first frame shown has had its share of them too.
                let linger = s.number("linger")
                let before = linger > 0 ? 12 : 0
                let shown = renderer.device.makeBuffer(length: w * h * 16, options: .storageModeShared)!
                let kept = shown.contents().bindMemory(to: V4.self, capacity: w * h)
                let new = film.contents().bindMemory(to: V4.self, capacity: w * h)
                for i in 0..<(w * h) { kept[i] = .zero }
                let count = Int(s.number("seconds", 6) * 30 * (options["--clip"].flatMap(Float.init) ?? 1))
                for n in -before..<count {
                    let second = s.number("second") + Float(n + before) / 30
                    if let moving = movingWaves(
                        s.word("scene"), Settings(values: values["build"] as? [String: Any] ?? [:]), at: second)
                    {
                        try renderer.pour(moving, into: stage)
                    }
                    if !scene.moving.isEmpty {
                        var things = scene.things
                        for one in scene.moving { things[one.thing].place = one.at(second) }
                        try renderer.arrange(things, on: stage)
                    }
                    _ = try take(second)
                    for i in 0..<(w * h) { kept[i] = kept[i] * linger + new[i] }
                    if n < 0 { continue }
                    var l = look(s, metered: s.number("exposure", exposure!))
                    l.more.y = Float(n + 1)
                    let picture = try renderer.develop(shown, w, h, l, to: (size.0 & ~1, size.1 & ~1))
                    try reel.add(picture)
                    if n == count / 2 {
                        try Renderer.write(picture, to: out.appendingPathComponent(name + ".jpg"), quality: 0.93)
                    }
                }
                try reel.finish()
            } else {
                _ = try take(0)
                exposure = renderer.meter(film, w, h)
                let picture = try renderer.develop(
                    film, w, h, look(s, metered: s.number("exposure", exposure!)), to: size)
                try Renderer.write(picture, to: out.appendingPathComponent(name + ".jpg"), quality: 0.93)
            }
            let took = Date().timeIntervalSince(began)
            print(
                String(
                    format: "%@  %dx%d  %d samples  sun %.1f  exposure %.4f  %.0fs (chip busy %.0fs)", name, w, h,
                    samples, s.number("sunHeight", Float(sun)), exposure ?? 0, took, renderer.busy))
            renderer.busy = 0
            fflush(stdout)
        }
    }
}

do { try main() } catch {
    FileHandle.standardError.write(Data("render: \(error)\n".utf8))
    exit(1)
}
