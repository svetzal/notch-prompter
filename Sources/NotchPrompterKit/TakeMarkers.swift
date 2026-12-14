/// The moments that the person marked while a take recorded.
public struct TakeMarkers: Equatable, Sendable {

    /// In time order.
    public private(set) var all: [TakeManifest.Marker] = []

    public init() {}

    /// Marks `time`, in seconds into the take. Returns `false` for a moment
    /// before time zero, which is in none of the take's files.
    public mutating func add(at time: Double) -> Bool {
        guard time >= 0, time.isFinite else { return false }
        all.insert(.init(time: time), at: all.firstIndex { $0.time > time } ?? all.endIndex)
        return true
    }

    /// The markers that the take's files reach.
    public func within(duration: Double) -> [TakeManifest.Marker] {
        all.filter { $0.time <= duration }
    }
}

/// What the prompter says about a take's markers.
public struct MarkerNotice: Equatable, Sendable {

    /// How long a new marker stands out, in seconds.
    static let newFor = 2.0

    public let count: Int
    /// The last marker is so recent that the person may be looking for it.
    public let isNew: Bool
}
