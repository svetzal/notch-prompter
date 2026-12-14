import Foundation

/// What a take's `take.json` says about its files: the one in a take's
/// folder, or the one beside the movie of a take of the camera alone.
///
/// Other tools read this, so fields are added, never renamed or removed, and
/// ``version`` goes up when a reader must treat the file differently. Every
/// file of a take starts at the same moment, time zero.
public struct TakeManifest: Codable, Equatable, Sendable {

    public static let currentVersion = 1

    public struct Script: Codable, Equatable, Sendable {
        public let title: String
        public let file: String

        public init(title: String, file: String) {
            self.title = title
            self.file = file
        }
    }

    public struct Display: Codable, Equatable, Sendable {
        public let name: String
        /// Pixels per point.
        public let scale: Double

        public init(name: String, scale: Double) {
            self.name = name
            self.scale = scale
        }
    }

    /// A moment that the person marked while the take recorded.
    public struct Marker: Codable, Equatable, Sendable {
        /// Seconds into the take.
        public let time: Double

        public init(time: Double) {
            self.time = time
        }
    }

    /// What an audio track holds.
    public enum AudioTrack: String, Codable, Sendable {
        case microphone
        case systemAudio
    }

    public struct Camera: Codable, Equatable, Sendable {
        public let file: String
        public let pixelSize: PixelSize
        /// In track order.
        public let audioTracks: [AudioTrack]
        public let droppedFrames: Int
        /// Silence put in for microphone sound that never arrived. In both files.
        public let microphoneGaps: GapTally

        public init(
            file: String = TakeFiles.camera, pixelSize: PixelSize, audioTracks: [AudioTrack],
            droppedFrames: Int, microphoneGaps: GapTally
        ) {
            self.file = file
            self.pixelSize = pixelSize
            self.audioTracks = audioTracks
            self.droppedFrames = droppedFrames
            self.microphoneGaps = microphoneGaps
        }
    }

    public struct Screen: Codable, Equatable, Sendable {
        public let file: String
        public let pixelSize: PixelSize
        /// In track order.
        public let audioTracks: [AudioTrack]
        /// Seconds. The same as the take's, unless the screen recording stopped early.
        public let duration: Double
        public let droppedFrames: Int
        /// Pictures that came too late for their own time, and show a little after it.
        public let lateFrames: Int
        /// When the picture shown from time zero was really taken, in seconds.
        public let firstPictureAt: Double
        public let systemAudioGaps: GapTally

        public init(
            file: String = TakeFiles.screen, pixelSize: PixelSize, audioTracks: [AudioTrack], duration: Double,
            droppedFrames: Int, lateFrames: Int, firstPictureAt: Double, systemAudioGaps: GapTally
        ) {
            self.file = file
            self.pixelSize = pixelSize
            self.audioTracks = audioTracks
            self.duration = duration
            self.droppedFrames = droppedFrames
            self.lateFrames = lateFrames
            self.firstPictureAt = firstPictureAt
            self.systemAudioGaps = systemAudioGaps
        }
    }

    public private(set) var version = currentVersion
    /// The wall-clock time of time zero.
    public var startedAt: Date
    /// Seconds. Missing while the take records, and after a crash.
    public var duration: Double?
    public var script: Script?
    /// Missing for a take of the camera alone.
    public var display: Display?
    public var camera: Camera?
    /// Missing when the screen gave no usable file.
    public var screen: Screen?
    /// Why the screen recording stopped early or gave no file.
    public var screenProblem: String?
    /// In time order. Missing when there are none.
    public var markers: [Marker]?

    /// A take that is about to start.
    public init(startedAt: Date, script: Script?, display: Display?) {
        self.startedAt = startedAt
        self.script = script
        self.display = display
    }

    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(date.formatted(Self.dateFormat))
        }
        return try encoder.encode(self)
    }

    public init(decoding data: Data) throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            try Date(decoder.singleValueContainer().decode(String.self), strategy: Self.dateFormat)
        }
        self = try decoder.decode(Self.self, from: data)
    }

    /// UTC with milliseconds.
    private static let dateFormat = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
}
