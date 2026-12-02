import AVFoundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

/// Video and sound, using AVFoundation. FFmpeg steps in for formats Apple can't read.
enum MediaTools {

    // MARK: - Opening

    /// - Returns: the asset, converting first if Apple can't read the file.
    static func open(_ input: URL, video: Bool, work: URL) async throws -> AVURLAsset {
        let direct = AVURLAsset(url: input)
        if await isUsable(direct, video: video) { return direct }

        let name = input.lastPathComponent
        guard ExternalTool.ffmpeg.isInstalled else { throw ConversionError.needsTool("FFmpeg") }
        let copy = work.appendingPathComponent("source-\(UUID().uuidString)")
            .appendingPathExtension(video ? "mp4" : "wav")
        let base = ["-nostdin", "-y", "-i", input.path]
        if video {
            // Repackaging is instant and lossless. Re-encode only if that fails.
            let repack = base + ["-map", "0:v:0", "-map", "0:a:0?", "-c", "copy", "-tag:v", "avc1", copy.path]
            let recode = base + ["-map", "0:v:0", "-map", "0:a:0?", "-c:v", "libx264", "-preset", "veryfast",
                                 "-crf", "19", "-vf", "scale=trunc(iw/2)*2:trunc(ih/2)*2",
                                 "-pix_fmt", "yuv420p", "-c:a", "aac", "-b:a", "192k", copy.path]
            do {
                try await ExternalTool.ffmpeg.run(repack, inputName: name)
                if await isUsable(AVURLAsset(url: copy), video: true) { return AVURLAsset(url: copy) }
            } catch is CancellationError {
                throw CancellationError()
            } catch {}
            try await ExternalTool.ffmpeg.run(recode, inputName: name)
        } else {
            try await ExternalTool.ffmpeg.run(base + ["-vn", "-c:a", "pcm_s16le", copy.path], inputName: name)
        }
        let converted = AVURLAsset(url: copy)
        guard await isUsable(converted, video: video) else {
            throw video ? ConversionError.mediaFailed(name) : ConversionError.noSound(name)
        }
        return converted
    }

    private static func isUsable(_ asset: AVURLAsset, video: Bool) async -> Bool {
        guard (try? await asset.load(.isReadable)) == true,
              let tracks = try? await asset.loadTracks(withMediaType: video ? .video : .audio),
              let track = tracks.first,
              (try? await track.load(.isDecodable)) == true else { return false }
        return true
    }

    // MARK: - Video

    static func video(_ input: URL, settings: VideoSettings, to output: URL, work: URL) async throws {
        let name = input.lastPathComponent
        if settings.container == .avi {
            // The old Windows type: MPEG-4 picture and MP3 sound play almost everywhere.
            guard ExternalTool.ffmpeg.isInstalled else { throw ConversionError.needsTool("FFmpeg") }
            try await ExternalTool.ffmpeg.run([
                "-nostdin", "-y", "-i", input.path, "-map", "0:v:0", "-map", "0:a:0?",
                "-c:v", "mpeg4", "-q:v", "4", "-vtag", "xvid", "-vf", "scale=trunc(iw/2)*2:trunc(ih/2)*2",
                "-c:a", "libmp3lame", "-q:a", "3", output.path,
            ], inputName: name)
            return
        }
        if settings.container == .mkv || settings.container == .webm {
            return try await ffmpegVideo(input, webm: settings.container == .webm, to: output)
        }
        let asset = try await open(input, video: true, work: work)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw ConversionError.mediaFailed(name)
        }
        let fileType: AVFileType = settings.container == .mp4 ? .mp4 : .mov

        // A plain change of container copies the picture untouched, which is quick and lossless.
        if settings.maxShortSide == nil, settings.targetBytes == nil, !settings.hevc {
            let formats = try await track.load(.formatDescriptions)
            let playable: [FourCharCode] = [kCMVideoCodecType_H264, kCMVideoCodecType_HEVC]
            if formats.allSatisfy({ playable.contains(CMFormatDescriptionGetMediaSubType($0)) }),
               (try? await export(asset, preset: AVAssetExportPresetPassthrough,
                                  to: output, type: fileType, name: name)) != nil {
                return
            }
            try Task.checkCancellation()
            try? FileManager.default.removeItem(at: output)
        }

        let natural = try await track.load(.naturalSize)
        let transform = try await track.load(.preferredTransform)
        let frameRate = max(1, Double(try await track.load(.nominalFrameRate)))
        let sourceRate = Double(try await track.load(.estimatedDataRate))
        let duration = try await asset.load(.duration).seconds
        let hasSound = try await !asset.loadTracks(withMediaType: .audio).isEmpty

        func plan(shortSide: Int?, bitrate: Double?) -> (CGSize, Double) {
            let short = min(abs(natural.width), abs(natural.height))
            let scale = min(1, CGFloat(shortSide ?? Int(short)) / short)
            // Video sizes must be even numbers.
            let size = CGSize(width: max(2, (abs(natural.width) * scale / 2).rounded() * 2),
                              height: max(2, (abs(natural.height) * scale / 2).rounded() * 2))
            var rate = Double(size.width * size.height) * min(frameRate, 60) * 0.09
            if settings.hevc { rate *= 0.6 }
            if sourceRate > 0 { rate = min(rate, sourceRate) }
            return (size, bitrate ?? max(rate, 100_000))
        }

        if let target = settings.targetBytes {
            let audioRate = hasSound ? 96_000.0 : 0
            var budget = Double(target) * 8 * 0.93 / max(duration, 0.1) - audioRate
            for _ in 0..<3 {
                guard budget >= 80_000 else { break }
                let side = budget > 4_000_000 ? 1080 : budget > 1_500_000 ? 720 : budget > 600_000 ? 480 : 360
                let (size, rate) = plan(shortSide: min(side, settings.maxShortSide ?? side), bitrate: nil)
                try? FileManager.default.removeItem(at: output)
                try await transcode(asset, to: output, type: fileType, name: name,
                                    video: videoSettings(size, min(budget, max(rate, budget)), settings.hevc),
                                    transform: transform, audio: aac(96_000))
                if OutputFile.size(of: output) <= target { return }
                budget *= 0.75
            }
            throw ConversionError.tooBigForTarget
        }

        let (size, rate) = plan(shortSide: settings.maxShortSide, bitrate: nil)
        try await transcode(asset, to: output, type: fileType, name: name,
                            video: videoSettings(size, rate, settings.hevc),
                            transform: transform, audio: aac(160_000))
    }

    /// MKV and WebM, which Apple's frameworks can't write.
    private static func ffmpegVideo(_ input: URL, webm: Bool, to output: URL) async throws {
        let name = input.lastPathComponent
        guard ExternalTool.ffmpeg.isInstalled else { throw ConversionError.needsTool("FFmpeg") }
        let base = ["-nostdin", "-y", "-i", input.path, "-map", "0:v:0", "-map", "0:a:0?"]
        if webm {
            // VP9 picture and Opus sound, the usual pair for the web.
            try await ExternalTool.ffmpeg.run(base + [
                "-c:v", "libvpx-vp9", "-crf", "32", "-b:v", "0", "-deadline", "good", "-cpu-used", "5",
                "-row-mt", "1", "-pix_fmt", "yuv420p", "-c:a", "libopus", "-b:a", "128k", output.path,
            ], inputName: name)
            return
        }
        // MKV holds almost anything, so copying is instant and lossless. Re-encode only if that fails.
        do {
            try await ExternalTool.ffmpeg.run(base + ["-c", "copy", output.path], inputName: name)
            return
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            try? FileManager.default.removeItem(at: output)
        }
        try await ExternalTool.ffmpeg.run(base + [
            "-c:v", "libx264", "-preset", "veryfast", "-crf", "20", "-vf", "scale=trunc(iw/2)*2:trunc(ih/2)*2",
            "-pix_fmt", "yuv420p", "-c:a", "aac", "-b:a", "192k", output.path,
        ], inputName: name)
    }

    private static let standardColour: [String: String] = [
        AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
        AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
        AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
    ]

    private static func videoSettings(_ size: CGSize, _ bitrate: Double, _ hevc: Bool) -> [String: Any] {
        [
            AVVideoCodecKey: hevc ? AVVideoCodecType.hevc : AVVideoCodecType.h264,
            AVVideoWidthKey: Int(size.width),
            AVVideoHeightKey: Int(size.height),
            AVVideoScalingModeKey: AVVideoScalingModeResizeAspect,
            AVVideoColorPropertiesKey: standardColour,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: Int(bitrate)],
        ]
    }

    private static func aac(_ bitrate: Int) -> [String: Any] {
        [AVFormatIDKey: kAudioFormatMPEG4AAC, AVNumberOfChannelsKey: 2,
         AVSampleRateKey: 44_100, AVEncoderBitRateKey: bitrate]
    }

    private final class Flag: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false
        var isSet: Bool { lock.lock(); defer { lock.unlock() }; return value }
        func set() { lock.lock(); value = true; lock.unlock() }
    }

    /// One track being copied. Each is only touched from its own queue.
    private struct Lane: @unchecked Sendable {
        let from: AVAssetReaderOutput
        let to: AVAssetWriterInput
    }

    /// Reads and re-encodes. Pass nil video for sound only.
    private static func transcode(_ asset: AVAsset, to output: URL, type: AVFileType, name: String,
                                  video: [String: Any]?, transform: CGAffineTransform = .identity,
                                  audio: [String: Any]) async throws {
        let reader = try AVAssetReader(asset: asset)
        let writer = try AVAssetWriter(outputURL: output, fileType: type)
        writer.shouldOptimizeForNetworkUse = true
        var lanes: [Lane] = []

        func add(_ from: AVAssetReaderOutput, _ to: AVAssetWriterInput) throws {
            to.expectsMediaDataInRealTime = false
            guard reader.canAdd(from), writer.canAdd(to) else { throw ConversionError.mediaFailed(name) }
            reader.add(from)
            writer.add(to)
            lanes.append(Lane(from: from, to: to))
        }

        if let video, let track = try await asset.loadTracks(withMediaType: .video).first {
            let from = AVAssetReaderTrackOutput(track: track, outputSettings: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                AVVideoColorPropertiesKey: standardColour,
            ])
            let to = AVAssetWriterInput(mediaType: .video, outputSettings: video)
            to.transform = transform
            try add(from, to)
        }
        let sound = try await asset.loadTracks(withMediaType: .audio)
        if !sound.isEmpty {
            let from = AVAssetReaderAudioMixOutput(audioTracks: sound, audioSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM,
            ])
            let to = AVAssetWriterInput(mediaType: .audio, outputSettings: audio)
            try add(from, to)
        }
        guard !lanes.isEmpty else { throw ConversionError.noSound(name) }
        guard reader.startReading(), writer.startWriting() else {
            throw ConversionError.mediaFailed(name)
        }
        writer.startSession(atSourceTime: .zero)

        let stop = Flag()
        await withTaskCancellationHandler {
            await withTaskGroup(of: Void.self) { group in
                for (index, lane) in lanes.enumerated() {
                    group.addTask {
                        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                            let queue = DispatchQueue(label: "convert.\(index)")
                            lane.to.requestMediaDataWhenReady(on: queue) {
                                while lane.to.isReadyForMoreMediaData {
                                    if !stop.isSet, let buffer = lane.from.copyNextSampleBuffer(),
                                       lane.to.append(buffer) {
                                        continue
                                    }
                                    lane.to.markAsFinished()
                                    done.resume()
                                    return
                                }
                            }
                        }
                    }
                }
            }
        } onCancel: {
            stop.set()
        }

        if Task.isCancelled {
            reader.cancelReading()
            writer.cancelWriting()
            throw CancellationError()
        }
        guard reader.status != .failed else {
            writer.cancelWriting()
            throw ConversionError.mediaFailed(name)
        }
        await writer.finishWriting()
        guard writer.status == .completed else { throw ConversionError.cannotWrite }
    }

    private static func export(_ asset: AVAsset, preset: String, to output: URL, type: AVFileType,
                               name: String,
                               configure: (AVAssetExportSession) -> Void = { _ in }) async throws {
        guard let session = AVAssetExportSession(asset: asset, presetName: preset),
              session.supportedFileTypes.contains(type) else {
            throw ConversionError.mediaFailed(name)
        }
        session.outputURL = output
        session.outputFileType = type
        session.shouldOptimizeForNetworkUse = true
        configure(session)
        await withTaskCancellationHandler {
            await session.export()
        } onCancel: {
            session.cancelExport()
        }
        try Task.checkCancellation()
        guard session.status == .completed else { throw ConversionError.mediaFailed(name) }
    }

    // MARK: - GIF

    static let gifSeconds = 30.0

    /// - Returns: true if only the start of a long video was used.
    static func gif(_ input: URL, to output: URL, work: URL) async throws -> Bool {
        let asset = try await open(input, video: true, work: work)
        let total = try await asset.load(.duration).seconds
        let length = min(total, gifSeconds)
        let perSecond = 10.0
        let count = max(1, Int(length * perSecond))

        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 480, height: 480)
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.05, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.05, preferredTimescale: 600)

        guard let destination = CGImageDestinationCreateWithURL(
            output as CFURL, UTType.gif.identifier as CFString, count, nil) else {
            throw ConversionError.cannotWrite
        }
        CGImageDestinationSetProperties(destination, [
            kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0],
        ] as CFDictionary)
        let frame = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 1 / perSecond]]
        var last: CGImage?
        for index in 0..<count {
            try Task.checkCancellation()
            let time = CMTime(seconds: Double(index) / perSecond, preferredTimescale: 600)
            // Repeats the previous picture if one moment can't be read.
            let image = (try? await generator.image(at: time).image) ?? last
            guard let image else { throw ConversionError.mediaFailed(input.lastPathComponent) }
            CGImageDestinationAddImage(destination, image, frame as CFDictionary)
            last = image
        }
        guard CGImageDestinationFinalize(destination) else { throw ConversionError.cannotWrite }
        return total > gifSeconds
    }

    /// A WebP that moves: made as a GIF first, then turned into WebP, which is much smaller.
    static func animatedWebP(_ input: URL, to output: URL, work: URL) async throws -> Bool {
        guard let tool = ExternalTool.gif2webp.url else { throw ConversionError.needsTool("WebP tools") }
        let gif = work.appendingPathComponent("moving.gif")
        let shortened = try await self.gif(input, to: gif, work: work)
        let process = Process()
        process.executableURL = tool
        process.arguments = ["-quiet", "-lossy", "-q", "80", "-mixed", gif.path, "-o", output.path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw ConversionError.mediaFailed(input.lastPathComponent) }
        return shortened
    }

    /// A still picture from the middle of the video, at full size.
    static func frame(_ input: URL, work: URL) async throws -> CGImage {
        let asset = try await open(input, video: true, work: work)
        let duration = try await asset.load(.duration).seconds
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let middle = CMTime(seconds: duration.isFinite ? duration / 2 : 0, preferredTimescale: 600)
        if let image = try? await generator.image(at: middle).image { return image }
        // Some files can only be read from the start.
        guard let image = try? await generator.image(at: .zero).image else {
            throw ConversionError.mediaFailed(input.lastPathComponent)
        }
        return image
    }

    // MARK: - Sound

    static func audio(_ input: URL, format: AudioFormat, small: Bool, to output: URL,
                      work: URL) async throws {
        let name = input.lastPathComponent
        if format.needsFFmpeg {
            guard ExternalTool.ffmpeg.isInstalled else { throw ConversionError.needsTool("FFmpeg") }
            // Checks for sound first, so the message makes sense.
            if await AVURLAsset(url: input).hasNoSound { throw ConversionError.noSound(name) }
            let codec: [String]
            switch format {
            case .flac: codec = ["-codec:a", "flac"]
            case .opus: codec = ["-codec:a", "libopus", "-b:a", small ? "64k" : "128k"]
            case .aac: codec = ["-codec:a", "aac", "-b:a", small ? "96k" : "192k", "-f", "adts"]
            // FFmpeg's own Vorbis maker needs two channels and an "experimental" flag.
            case .ogg: codec = ["-codec:a", "vorbis", "-strict", "-2", "-ac", "2", "-q:a", small ? "3" : "6"]
            case .alac: codec = ["-codec:a", "alac"]
            // FFmpeg can only put Apple Lossless or plain sound in a CAF file.
            case .caf: codec = ["-codec:a", "alac"]
            case .wma: codec = ["-codec:a", "wmav2", "-b:a", small ? "96k" : "192k"]
            default: codec = ["-codec:a", "libmp3lame"] + (small ? ["-b:a", "96k"] : ["-q:a", "2"])
            }
            try await ExternalTool.ffmpeg.run(["-nostdin", "-y", "-i", input.path, "-vn"] + codec + [output.path],
                                              inputName: name)
            return
        }
        // A video that opens fine but has no sound.
        if await AVURLAsset(url: input).hasNoSound { throw ConversionError.noSound(name) }
        let asset = try await open(input, video: false, work: work)
        switch format {
        case .wav, .aiff:
            try await transcode(soundOnly(asset), to: output, type: format == .wav ? .wav : .aiff, name: name,
                                video: nil, audio: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: format == .aiff,
                AVLinearPCMIsNonInterleaved: false, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 2,
            ])
        default:
            if small {
                try await transcode(soundOnly(asset), to: output, type: .m4a, name: name,
                                    video: nil, audio: aac(96_000))
            } else {
                try await export(asset, preset: AVAssetExportPresetAppleM4A, to: output,
                                 type: .m4a, name: name)
            }
        }
    }

    /// A copy of the asset holding just its sound, so video isn't read.
    private static func soundOnly(_ asset: AVURLAsset) async throws -> AVAsset {
        let composition = AVMutableComposition()
        for track in try await asset.loadTracks(withMediaType: .audio) {
            let range = try await track.load(.timeRange)
            let copy = composition.addMutableTrack(withMediaType: .audio,
                                                   preferredTrackID: kCMPersistentTrackID_Invalid)
            try copy?.insertTimeRange(range, of: track, at: .zero)
        }
        return composition
    }

    // MARK: - Rotate, join, clean

    static func rotate(_ input: URL, degrees: Int, to output: URL, type: AVFileType,
                       work: URL) async throws {
        let name = input.lastPathComponent
        let asset = try await open(input, video: true, work: work)
        let composition = AVMutableComposition()
        let duration = try await asset.load(.duration)
        for track in try await asset.load(.tracks) where [.video, .audio].contains(track.mediaType) {
            guard let copy = composition.addMutableTrack(
                withMediaType: track.mediaType, preferredTrackID: kCMPersistentTrackID_Invalid) else {
                continue
            }
            let range = try await track.load(.timeRange)
            try copy.insertTimeRange(CMTimeRangeGetIntersection(
                range, otherRange: CMTimeRange(start: .zero, duration: duration)), of: track, at: .zero)
            if track.mediaType == .video {
                // Only the "which way up" flag changes, so quality is untouched.
                let natural = try await track.load(.naturalSize)
                var turned = try await track.load(.preferredTransform)
                    .concatenating(CGAffineTransform(rotationAngle: CGFloat(degrees) * .pi / 180))
                let box = CGRect(origin: .zero, size: natural).applying(turned)
                turned = turned.concatenating(CGAffineTransform(translationX: -box.minX, y: -box.minY))
                copy.preferredTransform = turned
            }
        }
        try await export(composition, preset: AVAssetExportPresetPassthrough, to: output,
                         type: type, name: name)
    }

    static func join(_ inputs: [URL], video: Bool, to output: URL, work: URL) async throws {
        let composition = AVMutableComposition()
        let sound = composition.addMutableTrack(withMediaType: .audio,
                                                preferredTrackID: kCMPersistentTrackID_Invalid)
        let picture = video ? composition.addMutableTrack(
            withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) : nil
        var instructions: [AVMutableVideoCompositionInstruction] = []
        var canvas = CGSize.zero
        var time = CMTime.zero
        var hasSound = false

        for input in inputs {
            let asset = try await open(input, video: video, work: work)
            let duration = try await asset.load(.duration)
            let range = CMTimeRange(start: .zero, duration: duration)

            if let picture, let track = try await asset.loadTracks(withMediaType: .video).first {
                try picture.insertTimeRange(range, of: track, at: time)
                let natural = try await track.load(.naturalSize)
                let preferred = try await track.load(.preferredTransform)
                let shown = CGRect(origin: .zero, size: natural).applying(preferred)
                // The first video sets the size. Others are fitted inside it.
                if canvas == .zero {
                    canvas = CGSize(width: (shown.width / 2).rounded() * 2,
                                    height: (shown.height / 2).rounded() * 2)
                }
                let scale = min(canvas.width / shown.width, canvas.height / shown.height)
                let placed = preferred
                    .concatenating(CGAffineTransform(translationX: -shown.minX, y: -shown.minY))
                    .concatenating(CGAffineTransform(scaleX: scale, y: scale))
                    .concatenating(CGAffineTransform(
                        translationX: (canvas.width - shown.width * scale) / 2,
                        y: (canvas.height - shown.height * scale) / 2))
                let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: picture)
                layer.setTransform(placed, at: time)
                let step = AVMutableVideoCompositionInstruction()
                step.timeRange = CMTimeRange(start: time, duration: duration)
                step.layerInstructions = [layer]
                instructions.append(step)
            }
            if let track = try await asset.loadTracks(withMediaType: .audio).first {
                let length = CMTimeRangeGetIntersection(try await track.load(.timeRange), otherRange: range)
                try sound?.insertTimeRange(length, of: track, at: time)
                hasSound = true
            }
            time = time + duration
        }
        if !hasSound, let sound { composition.removeTrack(sound) }

        let name = inputs[0].lastPathComponent
        if video {
            let layout = AVMutableVideoComposition()
            layout.renderSize = canvas
            layout.frameDuration = CMTime(value: 1, timescale: 30)
            layout.instructions = instructions
            try await export(composition, preset: AVAssetExportPresetHighestQuality, to: output,
                             type: .mp4, name: name) { $0.videoComposition = layout }
        } else {
            try await export(composition, preset: AVAssetExportPresetAppleM4A, to: output,
                             type: .m4a, name: name)
        }
    }

    /// Cuts the picture down to a shape, keeping the middle.
    /// - Returns: false if the video already has that shape.
    static func crop(_ input: URL, shape: CGSize, to output: URL, work: URL) async throws -> Bool {
        let name = input.lastPathComponent
        let asset = try await open(input, video: true, work: work)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw ConversionError.mediaFailed(name)
        }
        let natural = try await track.load(.naturalSize)
        let preferred = try await track.load(.preferredTransform)
        // The size as watched, after any rotation.
        let shown = CGRect(origin: .zero, size: natural).applying(preferred)
        let area = ImageConverter.centredArea(imageWidth: Int(shown.width), imageHeight: Int(shown.height),
                                              shape: shape)
        if area.width > 0.999 && area.height > 0.999 { return false }

        let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: track)
        layer.setTransform(preferred.concatenating(CGAffineTransform(
            translationX: -shown.minX - area.minX * shown.width,
            y: -shown.minY - area.minY * shown.height)), at: .zero)
        let step = AVMutableVideoCompositionInstruction()
        step.timeRange = CMTimeRange(start: .zero, duration: try await asset.load(.duration))
        step.layerInstructions = [layer]
        let layout = AVMutableVideoComposition()
        // Video sizes must be even numbers.
        layout.renderSize = CGSize(width: (area.width * shown.width / 2).rounded(.down) * 2,
                                   height: (area.height * shown.height / 2).rounded(.down) * 2)
        let rate = try await track.load(.nominalFrameRate)
        layout.frameDuration = CMTime(value: 1, timescale: CMTimeScale(min(60, max(1, rate.rounded()))))
        layout.instructions = [step]
        try await export(asset, preset: AVAssetExportPresetHighestQuality, to: output, type: .mp4,
                         name: name) { $0.videoComposition = layout }
        return true
    }

    /// Saves M4A sound no bigger than `bytes`.
    static func audio(_ input: URL, under bytes: Int, to output: URL, work: URL) async throws {
        let name = input.lastPathComponent
        if await AVURLAsset(url: input).hasNoSound { throw ConversionError.noSound(name) }
        let asset = try await open(input, video: false, work: work)
        let seconds = max(0.1, try await asset.load(.duration).seconds)
        var budget = Double(bytes) * 8 * 0.94 / seconds
        let sound = try await soundOnly(asset)
        for _ in 0..<3 {
            guard budget >= 20_000 else { break }
            // Fewer bits sound better as one channel, and very few need a lower sample rate.
            let stereo = budget >= 96_000
            let sampleRate = budget >= 40_000 ? 44_100 : 22_050
            let limit = stereo ? 256_000.0 : sampleRate == 44_100 ? 96_000 : 40_000
            try? FileManager.default.removeItem(at: output)
            try await transcode(sound, to: output, type: .m4a, name: name, video: nil, audio: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVNumberOfChannelsKey: stereo ? 2 : 1,
                AVSampleRateKey: sampleRate, AVEncoderBitRateKey: Int(min(budget, limit)),
            ])
            if OutputFile.size(of: output) <= bytes { return }
            budget = min(budget, limit) * 0.75
        }
        throw ConversionError.tooBigForTarget
    }

    /// Copies the sound and picture while leaving out location, device and other tags.
    static func removeDetails(_ input: URL, to output: URL) async throws {
        let name = input.lastPathComponent
        let types: [String: AVFileType] = ["mp4": .mp4, "mov": .mov, "m4v": .m4v, "m4a": .m4a]
        if let type = types[output.pathExtension.lowercased()] {
            let asset = AVURLAsset(url: input)
            try await export(asset, preset: AVAssetExportPresetPassthrough, to: output,
                             type: type, name: name) {
                $0.metadata = []
                $0.metadataItemFilter = .forSharing()
            }
        } else {
            try await ExternalTool.ffmpeg.run(
                ["-nostdin", "-y", "-i", input.path, "-map", "0", "-map_metadata", "-1",
                 "-map_chapters", "-1", "-c", "copy", "-fflags", "+bitexact", output.path],
                inputName: name)
        }
    }
}

private extension AVURLAsset {
    /// True only when the file opens fine and clearly contains no sound.
    var hasNoSound: Bool {
        get async {
            guard (try? await load(.isReadable)) == true,
                  let all = try? await load(.tracks), !all.isEmpty else { return false }
            return !all.contains { $0.mediaType == .audio }
        }
    }
}
