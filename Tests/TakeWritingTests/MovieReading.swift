import AVFoundation
import NotchPrompterKit

/// What a finished movie holds, read back from the file.
struct MovieReading: Sendable {

    struct Sound: Sendable {
        /// When each click plays, in seconds.
        let clicks: [Double]
        let duration: Double
        /// The rate the file is encoded at.
        let sampleRate: Double?
    }

    let duration: CMTime
    let size: PixelSize
    let flashes: [Double]
    let pictureTimes: [Double]
    /// How long the picture track shows something.
    let pictureDuration: Double
    let sounds: [Sound]

    init(_ url: URL) async throws {
        let asset = AVURLAsset(url: url)
        duration = try await asset.load(.duration)
        var pictureTimes: [Double] = []
        var flashes: [Double] = []
        guard let video = try await asset.loadTracks(withMediaType: .video).first else { throw CancellationError() }
        let natural = try await video.load(.naturalSize)
        size = PixelSize(width: Int(natural.width), height: Int(natural.height))
        pictureDuration = try await video.load(.timeRange).end.seconds
        var wasLight = false
        try Self.read(video, of: asset, settings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        ]) { sample in
            guard let pixels = sample.imageBuffer else { return }
            CVPixelBufferLockBaseAddress(pixels, .readOnly)
            defer { CVPixelBufferUnlockBaseAddress(pixels, .readOnly) }
            guard let luma = CVPixelBufferGetBaseAddressOfPlane(pixels, 0)?.load(as: UInt8.self) else { return }
            let time = sample.presentationTimeStamp.seconds
            pictureTimes.append(time)
            let isLight = luma > 128
            if isLight, !wasLight { flashes.append(time) }
            wasLight = isLight
        }
        self.pictureTimes = pictureTimes
        self.flashes = flashes
        var sounds: [Sound] = []
        for track in try await asset.loadTracks(withMediaType: .audio) {
            let (range, formats) = try await track.load(.timeRange, .formatDescriptions)
            sounds.append(Sound(
                clicks: try Self.clicks(in: track, of: asset),
                duration: range.end.seconds,
                sampleRate: formats.first?.audioStreamBasicDescription?.mSampleRate
            ))
        }
        self.sounds = sounds
    }

    private static func clicks(in track: AVAssetTrack, of asset: AVAsset) throws -> [Double] {
        var clicks: [(time: Double, level: Float)] = []
        try read(track, of: asset, settings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsNonInterleaved: false, AVNumberOfChannelsKey: 1, AVSampleRateKey: 48_000
        ]) { sample in
            guard let block = sample.dataBuffer else { return }
            var samples = [Float](repeating: 0, count: block.dataLength / MemoryLayout<Float>.size)
            CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: block.dataLength, destination: &samples)
            for (index, level) in samples.enumerated() where abs(level) > 0.2 {
                let time = sample.presentationTimeStamp.seconds + Double(index) / 48_000
                if let last = clicks.last, time - last.time < 0.05 {
                    if abs(level) > last.level { clicks[clicks.count - 1] = (time, abs(level)) }
                } else {
                    clicks.append((time, abs(level)))
                }
            }
        }
        return clicks.map(\.time)
    }

    private static func read(
        _ track: AVAssetTrack, of asset: AVAsset, settings: [String: Any], _ body: (CMSampleBuffer) -> Void
    ) throws {
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
        output.alwaysCopiesSampleData = false
        reader.add(output)
        reader.startReading()
        while let sample = output.copyNextSampleBuffer() {
            autoreleasepool { body(sample) }
        }
        if let error = reader.error { throw error }
    }
}
