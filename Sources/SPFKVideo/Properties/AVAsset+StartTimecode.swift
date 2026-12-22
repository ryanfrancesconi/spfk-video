// Copyright Ryan Francesconi. All Rights Reserved. Revision History at https://github.com/ryanfrancesconi/spfk-video

import AVFoundation
import Foundation
import SPFKBase
import SwiftTimecode

extension AVAsset {
    /// The timecode of the asset's first frame, at `frameRate`, or at the rate the asset states
    /// when nil. Nil when the asset has no timecode track.
    func admittedStartTimecode(at frameRate: TimecodeFrameRate?) async throws -> Timecode? {
        let rate: TimecodeFrameRate = if let frameRate { frameRate } else { try await timecodeFrameRate() }

        return try await admittedTimecodeRuns(limit: 1).first?.first?.value.timecode(at: rate)
    }

    /// Each timecode track's runs, at most `limit` a track, leaving out a track that has none.
    ///
    /// The sample read blocks its thread, so it takes a shared blocking-call slot: unadmitted, as many
    /// concurrent reads as the cooperative pool has threads leave nothing to finish them.
    func admittedTimecodeRuns(
        limit: Int = .max,
        isolation: isolated (any Actor)? = #isolation
    ) async throws -> [[TimecodeRun]] {
        // Not Sendable, but immutable once loaded, and the admitted read only reads them.
        nonisolated(unsafe) let asset = self
        var tracks: [[TimecodeRun]] = []

        for track in try await loadTracks(withMediaType: .timecode) {
            nonisolated(unsafe) let track = track
            let runs = try await BlockingCallAdmission.limited.admit { try TimecodeRun.read(track, of: asset, limit: limit) }

            if runs.isNotEmpty {
                tracks.append(runs)
            }
        }

        return tracks
    }
}
