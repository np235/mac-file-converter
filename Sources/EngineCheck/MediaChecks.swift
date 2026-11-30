import AVFoundation
import ConverterEngine
import ImageIO

struct Media { var seconds = 0.0; var video: CGSize?; var codec = ""; var sound = false; var metadata = 0 }

func media(_ url: URL) async -> Media {
    var result = Media()
    let asset = AVURLAsset(url: url)
    result.seconds = (try? await asset.load(.duration).seconds) ?? 0
    if let track = try? await asset.loadTracks(withMediaType: .video).first {
        if let size = try? await track.load(.naturalSize), let transform = try? await track.load(.preferredTransform) {
            let box = CGRect(origin: .zero, size: size).applying(transform)
            result.video = box.size
        }
        if let format = try? await track.load(.formatDescriptions).first {
            let code = CMFormatDescriptionGetMediaSubType(format)
            result.codec = code == kCMVideoCodecType_HEVC ? "hevc" : code == kCMVideoCodecType_H264 ? "h264" : "other"
        }
    }
    result.sound = !((try? await asset.loadTracks(withMediaType: .audio)) ?? []).isEmpty
    if let items = try? await asset.load(.metadata) {
        for item in items {
            let key = item.identifier?.rawValue.lowercased() ?? ""
            if key.contains("location") || key.contains("xyz") { result.metadata += 1 }
        }
    }
    return result
}

@MainActor
func mediaChecks(_ folder: URL) async throws {
    let clip = folder.appendingPathComponent("clip.mov")
    try await makeVideo(clip, seconds: 5)
    let silent = folder.appendingPathComponent("silent.mp4")
    try await makeVideo(silent, seconds: 2, width: 640, height: 480, sound: false)
    let original = await media(clip)
    check(original.sound && original.video?.width == 1280 && original.metadata > 0, "video fixture has sound and location")

    if let out = saved(try await run("mp4", [clip])) {
        let m = await media(out)
        check(out.pathExtension == "mp4" && m.sound && abs(m.seconds - 5) < 0.3, "MOV → MP4")
    } else { check(false, "MOV → MP4") }
    check(skipped(try await run("mp4", [silent])), "MP4 already")

    if let out = saved(try await run("video-smaller", [clip])) {
        let m = await media(out)
        check(m.video?.height == 720 && m.sound, "smaller video")
    } else { check(false, "smaller video") }

    if let out = saved(try await run("target", [clip], RunOptions(targetBytes: 1_000_000))) {
        let m = await media(out)
        check(OutputFile.size(of: out) <= 1_000_000 && abs(m.seconds - 5) < 0.3,
              "video under 1 MB (\(OutputFile.size(of: out)))")
    } else { check(false, "video size limit") }
    let tiny = try await run("target", [clip], RunOptions(targetBytes: 20_000))
    if case .failed = tiny.first?.outcome { check(true, "impossible size explained") } else { check(false, "impossible size") }

    if let out = saved(try await run("video-archive", [clip])) {
        check(await media(out).codec == "hevc", "archive uses HEVC")
    } else { Swift.print("      (HEVC copy was not smaller)") }

    if let out = saved(try await run("gif", [clip])) {
        let source = CGImageSourceCreateWithURL(out as CFURL, nil)!
        check(CGImageSourceGetCount(source) == 50 && info(out)?.width == 480, "video → GIF")
    } else { check(false, "GIF") }

    if let out = saved(try await run("sound", [clip])) {
        let m = await media(out)
        check(out.pathExtension == "m4a" && m.sound && m.video == nil, "sound only")
    } else { check(false, "sound") }
    let none = try await run("sound", [silent])
    if case .failed(let message) = none.first?.outcome { check(message.contains("no sound"), "silent video message") }
    else { check(false, "silent video: \(String(describing: none.first?.outcome))") }
    if let out = saved(try await run("sound-mp3", [clip])) {
        check(await media(out).sound, "sound as MP3")
    } else { check(false, "MP3 from video") }

    if let out = saved(try await run("rotate-right", [clip])) {
        let m = await media(out)
        check(m.video == CGSize(width: 720, height: 1280), "video turned: \(String(describing: m.video))")
    } else { check(false, "turn video") }

    for (id, size) in [("square", CGSize(width: 720, height: 720)), ("tall", CGSize(width: 404, height: 720))] {
        if let out = saved(try await run(id, [clip])) {
            let m = await media(out)
            check(m.video == size && m.sound && abs(m.seconds - 5) < 0.3, "video \(id): \(String(describing: m.video))")
        } else { check(false, "video \(id)") }
    }
    check(skipped(try await run("wide", [clip])), "widescreen video left alone")
    // The crop keeps the middle, also after turning.
    if let tall = saved(try await run("rotate-right", [clip])),
       let out = saved(try await run("square", [tall])) {
        check(await media(out).video == CGSize(width: 720, height: 720), "turned video crops square")
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: out))
        generator.appliesPreferredTrackTransform = true
        // Frame 40 has the white square moving across the middle.
        let picture = try await generator.image(at: CMTime(value: 40, timescale: 30)).image
        let copy = canvas(picture.width, picture.height)
        copy.draw(picture, in: CGRect(x: 0, y: 0, width: picture.width, height: picture.height))
        let pixels = copy.data!.bindMemory(to: UInt8.self, capacity: picture.width * picture.height * 4)
        var dark = 0
        for i in stride(from: 0, to: picture.width * picture.height * 4, by: 4)
        where Int(pixels[i]) + Int(pixels[i + 1]) + Int(pixels[i + 2]) < 30 { dark += 1 }
        check(dark < picture.width * picture.height / 100, "no black bars after cropping (\(dark))")
    } else { check(false, "turned crop") }

    if let out = saved(try await run("video-safe", [clip])) {
        let m = await media(out)
        check(m.metadata == 0 && m.sound && m.video != nil, "location removed from video (\(m.metadata))")
    } else { check(false, "safe video") }

    if let out = saved(try await run("join", [clip, silent])) {
        let m = await media(out)
        check(abs(m.seconds - 7) < 0.3 && m.video == CGSize(width: 1280, height: 720) && m.sound,
              "joined video \(m.seconds)s")
    } else { check(false, "join video") }

    // Audio.
    let tone = folder.appendingPathComponent("tone.wav")
    try makeTone(tone, seconds: 4)
    for id in ["m4a", "mp3", "audio-small", "audio-safe"] {
        if let out = saved(try await run(id, [tone])) {
            let m = await media(out)
            check(m.sound && abs(m.seconds - 4) < 0.3, "WAV \(id) → \(out.pathExtension)")
        } else { check(false, "WAV \(id)") }
    }
    let m4a = folder.appendingPathComponent("tone.m4a")
    if let out = saved(try await run("audio-wav", [m4a])) {
        check(abs(await media(out).seconds - 4) < 0.3, "M4A → WAV")
    } else { check(false, "M4A → WAV") }
    if let out = saved(try await run("join", [tone, m4a])) {
        check(abs(await media(out).seconds - 8) < 0.4, "joined sound")
    } else { check(false, "join sound") }

    let longTone = folder.appendingPathComponent("long.wav")
    try makeTone(longTone, seconds: 60)
    for limit in [2_000_000, 700_000, 300_000, 180_000] {
        if let out = saved(try await run("target", [longTone], RunOptions(targetBytes: limit))) {
            let m = await media(out)
            check(OutputFile.size(of: out) <= limit && abs(m.seconds - 60) < 0.5,
                  "sound under \(limit / 1000) KB (\(OutputFile.size(of: out)))")
        } else { check(false, "sound under \(limit)") }
    }
    let impossible = try await run("target", [longTone], RunOptions(targetBytes: 20_000))
    if case .failed = impossible.first?.outcome { check(true, "impossible sound size explained") }
    else { check(false, "impossible sound size") }

    // Formats Apple can't read, through FFmpeg.
    guard let ffmpeg = ExternalTool.ffmpeg.url?.path else { check(false, "FFmpeg installed"); return }
    let base = ["-nostdin", "-y", "-i", clip.path]
    for (ext, codecs) in [("mkv", ["-c", "copy"]), ("avi", ["-c:v", "mpeg4", "-c:a", "libmp3lame"]),
                          ("webm", ["-c:v", "libvpx", "-deadline", "realtime", "-c:a", "libopus"])] {
        let source = folder.appendingPathComponent("other-\(ext).\(ext)")
        shell(ffmpeg, base + codecs + [source.path])
        guard FileManager.default.fileExists(atPath: source.path) else { Swift.print("      (could not make \(ext))"); continue }
        if let out = saved(try await run("mp4", [source])) {
            let m = await media(out)
            check(m.sound && m.video?.width == 1280 && abs(m.seconds - 5) < 0.4, "\(ext) → MP4")
        } else { check(false, "\(ext) → MP4") }
        if let out = saved(try await run("sound", [source])) {
            check(await media(out).sound, "\(ext) → sound")
        } else { check(false, "\(ext) sound") }
    }
    for ext in ["flac", "ogg"] {
        let source = folder.appendingPathComponent("song-\(ext).\(ext)")
        shell(ffmpeg, ["-nostdin", "-y", "-i", tone.path] + (ext == "ogg" ? ["-c:a", "libopus"] : []) + [source.path])
        if let out = saved(try await run("m4a", [source])) {
            check(await media(out).sound, "\(ext) → M4A")
        } else { check(false, "\(ext) → M4A") }
    }
    let fake = folder.appendingPathComponent("fake.mkv")
    try Data("nope".utf8).write(to: fake)
    let broken = try await run("mp4", [fake])
    if case .failed = broken.first?.outcome { check(true, "damaged video explained") } else { check(false, "damaged video") }

    // Cancelling a long conversion.
    let batch = try Engine.batch(for: [clip])
    let goal = Engine.goal(id: "video-smaller", for: batch)!
    let count = try FileManager.default.contentsOfDirectory(atPath: folder.path).count
    let task = Task { @MainActor in await Engine.run(goal, on: batch) }
    try await Task.sleep(nanoseconds: 150_000_000)
    task.cancel()
    let results = await task.value
    check(results.isEmpty, "cancel stops a video")
    check(try FileManager.default.contentsOfDirectory(atPath: folder.path).count == count, "no half video left")
}

