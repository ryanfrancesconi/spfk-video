// Copyright Ryan Francesconi. All Rights Reserved. Revision History at https://github.com/ryanfrancesconi/spfk-video

import Foundation

/// Errors thrown by ``VideoFrameExtractor``.
public enum VideoFrameExtractionError: Error {
    /// The asset at the given URL cannot be played (missing, corrupt, or unsupported format).
    case assetNotPlayable(URL)

    /// No frame could be extracted at the given time, in seconds.
    case frameNotExtracted(URL, time: TimeInterval)
}

extension VideoFrameExtractionError: LocalizedError {
    /// Plain English rather than a localized string, like the other error types here - the
    /// user-facing wording lives in the UI layer.
    public var errorDescription: String? {
        switch self {
        case let .assetNotPlayable(url):
            "\(url.lastPathComponent) can't be played"

        case let .frameNotExtracted(url, time):
            "\(url.lastPathComponent) has no readable frame at \(String(format: "%.3f", time)) seconds"
        }
    }
}
