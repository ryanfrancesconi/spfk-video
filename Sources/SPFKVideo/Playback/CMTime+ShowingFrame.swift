// Copyright Ryan Francesconi. All Rights Reserved. Revision History at https://github.com/ryanfrancesconi/spfk-video

import CoreMedia
import Foundation

extension CMTime {
    /// Added to a time before finding the frame it falls in. A frame's start computed in floating
    /// point, or rounded to a timescale, can land just short of the frame.
    static let frameStartMargin: TimeInterval = 1e-6

    /// The time to ask of a player or an image generator for the frame on screen at `seconds`,
    /// never earlier than `seconds`.
    public static func showingFrame(at seconds: TimeInterval) -> CMTime {
        CMTime(seconds: seconds + frameStartMargin, preferredTimescale: 1_000_000_000)
    }
}
