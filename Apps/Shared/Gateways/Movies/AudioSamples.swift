import AVFoundation

enum AudioSamplesError: Error {
    case coreMedia(OSStatus)
}

/// Makes and changes uncompressed audio sample buffers. Thin calls to Core Media.
enum AudioSamples {

    /// Interleaved 32-bit floating point: what the app asks every audio source for.
    static func format(sampleRate: Double, channels: Int) throws -> CMAudioFormatDescription {
        let bytesPerFrame = UInt32(channels * MemoryLayout<Float>.size)
        var description = AudioStreamBasicDescription(
            mSampleRate: sampleRate,
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
            mBytesPerPacket: bytesPerFrame,
            mFramesPerPacket: 1,
            mBytesPerFrame: bytesPerFrame,
            mChannelsPerFrame: UInt32(channels),
            mBitsPerChannel: 32,
            mReserved: 0
        )
        var format: CMAudioFormatDescription?
        let status = CMAudioFormatDescriptionCreate(
            allocator: nil, asbd: &description, layoutSize: 0, layout: nil,
            magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &format
        )
        guard let format else { throw AudioSamplesError.coreMedia(status) }
        return format
    }

    /// Frames of silence in an uncompressed format, starting at `time`.
    static func silence(frames: Int, format: CMAudioFormatDescription, at time: CMTime) throws -> CMSampleBuffer {
        let stream = format.audioStreamBasicDescription ?? AudioStreamBasicDescription()
        // Without interleaving, a frame's size counts one channel only.
        let planes = stream.mFormatFlags & kAudioFormatFlagIsNonInterleaved == 0 ? 1 : stream.mChannelsPerFrame
        let byteCount = frames * Int(stream.mBytesPerFrame * planes)
        return try sample(frames: frames, byteCount: byteCount, format: format, at: time) { block in
            CMBlockBufferFillDataBytes(with: 0, blockBuffer: block, offsetIntoDestination: 0, dataLength: byteCount)
        }
    }

    /// One array per channel, woven into one buffer that starts at `time`.
    static func interleaved(_ channels: [[Float]], format: CMAudioFormatDescription, at time: CMTime) throws -> CMSampleBuffer {
        let frames = channels.first?.count ?? 0
        var woven = [Float](repeating: 0, count: frames * channels.count)
        for (offset, channel) in channels.enumerated() {
            for frame in 0..<frames {
                woven[frame * channels.count + offset] = channel[frame]
            }
        }
        let byteCount = woven.count * MemoryLayout<Float>.size
        return try sample(frames: frames, byteCount: byteCount, format: format, at: time) { block in
            woven.withUnsafeBytes { bytes in
                guard let start = bytes.baseAddress else { return noErr }
                return CMBlockBufferReplaceDataBytes(
                    with: start, blockBuffer: block, offsetIntoDestination: 0, dataLength: byteCount
                )
            }
        }
    }

    /// The buffer's floating point samples, one array per channel, or `nil` for another kind of audio.
    static func channels(of sample: CMSampleBuffer) -> [[Float]]? {
        guard let description = sample.formatDescription,
              let stream = description.audioStreamBasicDescription,
              stream.mFormatFlags & kAudioFormatFlagIsFloat != 0, stream.mBitsPerChannel == 32 else { return nil }
        let format = AVAudioFormat(cmAudioFormatDescription: description)
        let frames = AVAudioFrameCount(sample.numSamples)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: max(1, frames)) else { return nil }
        buffer.frameLength = frames
        guard CMSampleBufferCopyPCMDataIntoAudioBufferList(
            sample, at: 0, frameCount: Int32(frames), into: buffer.mutableAudioBufferList
        ) == noErr, let data = buffer.floatChannelData else { return nil }
        return (0..<Int(format.channelCount)).map { channel in
            (0..<Int(frames)).map { data[channel][$0 * buffer.stride] }
        }
    }

    /// The buffer without its first `dropped` frames, starting at `time`.
    static func trimmed(_ sample: CMSampleBuffer, dropping dropped: Int, at time: CMTime) throws -> CMSampleBuffer {
        var kept: CMSampleBuffer? = sample
        if dropped > 0 {
            let status = CMSampleBufferCopySampleBufferForRange(
                allocator: nil, sampleBuffer: sample,
                sampleRange: CFRange(location: dropped, length: sample.numSamples - dropped), sampleBufferOut: &kept
            )
            guard status == noErr else { throw AudioSamplesError.coreMedia(status) }
        }
        return try (kept ?? sample).retimed(at: time)
    }

    private static func sample(
        frames: Int, byteCount: Int, format: CMAudioFormatDescription, at time: CMTime,
        filling fill: (CMBlockBuffer) -> OSStatus
    ) throws -> CMSampleBuffer {
        var block: CMBlockBuffer?
        var status = CMBlockBufferCreateWithMemoryBlock(
            allocator: nil, memoryBlock: nil, blockLength: byteCount, blockAllocator: nil, customBlockSource: nil,
            offsetToData: 0, dataLength: byteCount, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block
        )
        guard let block else { throw AudioSamplesError.coreMedia(status) }
        status = fill(block)
        guard status == noErr else { throw AudioSamplesError.coreMedia(status) }
        var sample: CMSampleBuffer?
        status = CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: frames,
            presentationTimeStamp: time, packetDescriptions: nil, sampleBufferOut: &sample
        )
        guard let sample else { throw AudioSamplesError.coreMedia(status) }
        return sample
    }
}

extension CMSampleBuffer {

    /// The same media, starting at `time`, with each sample's duration kept unless given.
    func retimed(at time: CMTime, duration: CMTime? = nil) throws -> CMSampleBuffer {
        var timing = CMSampleTimingInfo(
            duration: duration ?? (try? sampleTimingInfo(at: 0).duration) ?? .invalid,
            presentationTimeStamp: time,
            decodeTimeStamp: .invalid
        )
        var copy: CMSampleBuffer?
        let status = CMSampleBufferCreateCopyWithNewTiming(
            allocator: nil, sampleBuffer: self, sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleBufferOut: &copy
        )
        guard let copy else { throw AudioSamplesError.coreMedia(status) }
        return copy
    }
}
