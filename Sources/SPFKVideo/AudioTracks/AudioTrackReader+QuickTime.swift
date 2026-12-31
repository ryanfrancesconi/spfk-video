// Copyright Ryan Francesconi. All Rights Reserved. Revision History at https://github.com/ryanfrancesconi/spfk-video

import AVFoundation
import Foundation

extension AudioTrackReader {
    /// The first audio track's format and length when `url` holds a QuickTime movie AVFoundation
    /// can decode; `nil` for any other file.
    ///
    /// A caller asks here before Core Audio: `AVAudioFile`, `ExtAudioFile` and `AudioFile` can each keep
    /// a QuickTime file open after a successful close (macOS 27.2), which blocks ejecting its disk.
    public static func quickTimeFormat(of url: URL) async -> AudioTrackFormat? {
        guard isQuickTime(url),
              let track = try? await AVURLAsset(url: url).loadTracks(withMediaType: .audio).first,
              (try? await track.load(.isDecodable)) == true
        else { return nil }

        return await format(of: track)
    }

    /// By content, since a movie renamed `.mp4` is kept open too: the `qt  ` brand, or a classic
    /// movie, which starts with another atom and has no `ftyp`.
    static func isQuickTime(_ url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }

        guard let header = try? handle.read(upToCount: 12), header.count == 12 else { return false }

        let type = String(decoding: header[4 ..< 8], as: UTF8.self)

        return type == "ftyp"
            ? String(decoding: header[8 ..< 12], as: UTF8.self) == "qt  "
            : ["moov", "mdat", "wide", "free", "skip", "pnot"].contains(type)
    }
}
