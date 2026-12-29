#if DEBUG
@preconcurrency import AVFoundation
import CoreGraphics
import CoreMedia
import ImageIO
import UniformTypeIdentifiers

/// A Live Photo made of nothing but colours: a JPEG and a film with a silent
/// soundtrack that carry the same name, as a camera writes them. The photograph is
/// green. In the film the ground is blue and a white bar goes from left to right.
///
/// Also compiled on the Mac by itself, to put such a pair into an invented library.
enum LivePair {
    struct Failed: Error {}

    static func make(
        in folder: URL, named name: String, size: CGSize = CGSize(width: 720, height: 960),
        seconds: Double = 3, photograph: CGImage? = nil
    ) async throws -> [URL] {
        let id = UUID().uuidString
        let files = ["jpg", "mov"].map { folder.appending(path: "\(name).\($0)") }
        for file in files { try? FileManager.default.removeItem(at: file) }
        // A film has far fewer pixels than its photograph.
        let share = min(1, 1_440 / max(size.width, size.height))
        let film = CGSize(
            width: (size.width * share / 2).rounded() * 2,
            height: (size.height * share / 2).rounded() * 2
        )
        try writeStill(photograph ?? picture(size, ground: (0, 0.7, 0.2)), id: id, to: files[0])
        try await writeFilm(film, seconds: seconds, id: id, over: photograph, to: files[1])
        return files
    }

    /// - Parameter bar: how far the white bar has gone, 0...1. None in the photograph.
    private static func picture(
        _ size: CGSize, ground: (CGFloat, CGFloat, CGFloat), bar: CGFloat? = nil,
        over photograph: CGImage? = nil, in context: CGContext? = nil
    ) throws -> CGImage? {
        guard let context = context ?? CGContext(
            data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
                | CGBitmapInfo.byteOrder32Little.rawValue
        ) else { throw Failed() }
        context.setFillColor(red: ground.0, green: ground.1, blue: ground.2, alpha: 1)
        context.fill(CGRect(origin: .zero, size: size))
        if let photograph { context.draw(photograph, in: CGRect(origin: .zero, size: size)) }
        if let bar {
            context.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
            context.fill(CGRect(
                x: bar * size.width * 0.85, y: 0, width: size.width * 0.15, height: size.height
            ))
        }
        return context.makeImage()
    }

    private static func writeStill(_ image: CGImage?, id: String, to file: URL) throws {
        guard let image, let target = CGImageDestinationCreateWithURL(
            file as CFURL, UTType.jpeg.identifier as CFString, 1, nil
        ) else { throw Failed() }
        CGImageDestinationAddImage(target, image, [
            kCGImagePropertyMakerAppleDictionary: ["17": id],
        ] as CFDictionary)
        guard CGImageDestinationFinalize(target) else { throw Failed() }
    }

    private static func writeFilm(
        _ size: CGSize, seconds: Double, id: String, over photograph: CGImage?, to file: URL
    ) async throws {
        let writer = try AVAssetWriter(outputURL: file, fileType: .mov)
        let name = AVMutableMetadataItem()
        name.identifier = .quickTimeMetadataContentIdentifier
        name.dataType = kCMMetadataBaseDataType_UTF8 as String
        name.value = id as NSString
        writer.metadata = [name]

        let film = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: Int(size.width), AVVideoHeightKey: Int(size.height),
        ])
        let pixels = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: film, sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: Int(size.width),
                kCVPixelBufferHeightKey as String: Int(size.height),
            ]
        )
        let sound = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44_100,
            AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 64_000,
        ])
        // Where in the film the photograph was taken.
        let still = "mdta/com.apple.quicktime.still-image-time"
        let int8 = kCMMetadataBaseDataType_SInt8 as String
        var format: CMFormatDescription?
        CMMetadataFormatDescriptionCreateWithMetadataSpecifications(
            allocator: nil, metadataType: kCMMetadataFormatType_Boxed,
            metadataSpecifications: [[
                kCMMetadataFormatDescriptionMetadataSpecificationKey_Identifier as String: still,
                kCMMetadataFormatDescriptionMetadataSpecificationKey_DataType as String: int8,
            ]] as CFArray, formatDescriptionOut: &format
        )
        let times = AVAssetWriterInput(
            mediaType: .metadata, outputSettings: nil, sourceFormatHint: format
        )
        let time = AVAssetWriterInputMetadataAdaptor(assetWriterInput: times)
        for input in [film, sound, times] {
            input.expectsMediaDataInRealTime = true
            writer.add(input)
        }
        guard writer.startWriting() else { throw writer.error ?? Failed() }
        writer.startSession(atSourceTime: .zero)
        let taken = AVMutableMetadataItem()
        taken.identifier = AVMetadataIdentifier(rawValue: still)
        taken.dataType = int8
        taken.value = 0 as NSNumber
        time.append(AVTimedMetadataGroup(items: [taken], timeRange: CMTimeRange(
            start: CMTime(seconds: seconds / 2, preferredTimescale: 600),
            duration: CMTime(value: 1, timescale: 600)
        )))
        times.markAsFinished()

        let count = Int(seconds * 30)
        for frame in 0..<count {
            guard let pool = pixels.pixelBufferPool else { throw Failed() }
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
            guard let buffer else { throw Failed() }
            CVPixelBufferLockBaseAddress(buffer, [])
            let context = CGContext(
                data: CVPixelBufferGetBaseAddress(buffer), width: Int(size.width),
                height: Int(size.height), bitsPerComponent: 8,
                bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
                    | CGBitmapInfo.byteOrder32Little.rawValue
            )
            _ = try picture(
                size, ground: (0, 0.2, 0.9), bar: CGFloat(frame) / CGFloat(count),
                over: photograph, in: context
            )
            CVPixelBufferUnlockBaseAddress(buffer, [])
            try await room(in: film)
            pixels.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 30))
        }
        film.markAsFinished()
        for second in 0..<Int(seconds) {
            try await room(in: sound)
            sound.append(try silence(at: second))
        }
        sound.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? Failed() }
    }

    private static func room(in input: AVAssetWriterInput) async throws {
        for _ in 0..<2_000 where !input.isReadyForMoreMediaData {
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    private static func silence(at second: Int) throws -> CMSampleBuffer {
        let rate = 44_100
        let format = try CMAudioFormatDescription(audioStreamBasicDescription: .init(
            mSampleRate: Double(rate), mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
            mBytesPerPacket: 2, mFramesPerPacket: 1, mBytesPerFrame: 2,
            mChannelsPerFrame: 1, mBitsPerChannel: 16, mReserved: 0
        ))
        let block = try CMBlockBuffer(length: rate * 2)
        try block.fillDataBytes(with: 0)
        return try CMSampleBuffer(
            dataBuffer: block, formatDescription: format, numSamples: rate,
            presentationTimeStamp: CMTime(value: CMTimeValue(second), timescale: 1),
            packetDescriptions: []
        )
    }
}
#endif
