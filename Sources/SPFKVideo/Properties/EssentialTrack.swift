// Copyright Ryan Francesconi. All Rights Reserved. Revision History at https://github.com/ryanfrancesconi/spfk-video

import Foundation

/// A kind of track whose loss a render, save or conversion reports.
enum EssentialTrack: String {
    case audio
    case video

    /// The tracks named in `rawValues`, as the object of a sentence. Translations carry their own article.
    static func localizedNames(_ rawValues: [String]) -> String {
        let tracks = Set(rawValues.compactMap(EssentialTrack.init(rawValue:)))

        return if tracks.count > 1 {
            localized("audio and video")
        } else if tracks.contains(.video) {
            localized("video")
        } else {
            localized("audio")
        }
    }
}
