// Copyright Ryan Francesconi. All Rights Reserved. Revision History at https://github.com/ryanfrancesconi/spfk-video

import AVFoundation
import CoreGraphics
import Foundation

/// The frame a video shows at a time.
public struct ExtractedVideoFrame: Sendable {
    public let requestedTime: TimeInterval

    /// When the frame starts being shown.
    public let actualTime: TimeInterval

    public let image: CGImage

    public init(requestedTime: TimeInterval, actualTime: TimeInterval, image: CGImage) {
        self.requestedTime = requestedTime
        self.actualTime = actualTime
        self.image = image
    }
}

extension VideoFrameExtractor {
    /// The frames shown at `times`, at native size and upright, in the order of `times`.
    ///
    /// Pass every time wanted from one video in one call: a generator per frame is 2.4 to 6 times
    /// slower. A time at or past the end of the video track, or whose frame fails to extract
    /// (logged), is absent.
    ///
    /// - Throws: ``VideoFrameExtractionError/assetNotPlayable(_:)`` when AVFoundation cannot play the
    ///   file, and `CancellationError` when the task is cancelled.
    public static func exactFrames(from url: URL, at times: [TimeInterval]) async throws -> [ExtractedVideoFrame] {
        let extracted = try await extract(
            from: url,
            at: times,
            maximumSize: nil,
            tolerance: 0,
            requestTime: exactRequestTime(for:)
        )

        try Task.checkCancellation()

        return times.compactMap { time in
            extracted[time].map {
                ExtractedVideoFrame(requestedTime: time, actualTime: $0.actualTime.seconds, image: $0.image)
            }
        }
    }

    /// Never earlier than `seconds`: a time rounded down off a frame's start asks for the frame before.
    private static func exactRequestTime(for seconds: TimeInterval) -> CMTime {
        CMTime(seconds: seconds + 1e-6, preferredTimescale: 1_000_000_000)
    }
}
