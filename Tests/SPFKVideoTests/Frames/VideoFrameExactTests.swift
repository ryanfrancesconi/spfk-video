// Copyright Ryan Francesconi. All Rights Reserved. Revision History at https://github.com/ryanfrancesconi/spfk-video

import AVFoundation
import Foundation
import SPFKBase
import SPFKTesting
import Testing

@testable import SPFKVideo

@Suite(.tags(.file))
struct VideoFrameExactTests {
    private let pattern = TestBundleResources.shared.orientation_pattern_mov

    /// Any time inside a frame's interval gives that frame, never the next one. Two of the times fall
    /// in one frame, which a single generator refuses to decode twice in a row.
    @Test func returnsTheFrameShownAtEachTimeInRequestOrder() async throws {
        let track = try #require(try await AVURLAsset(url: pattern).loadTracks(withMediaType: .video).first)
        let size = try await track.load(.naturalSize)
        let frameDuration = 1 / Double(try await track.load(.nominalFrameRate))
        let times = [30.7, 3.1, 3.9, 12.5].map { $0 * frameDuration }

        let frames = try await VideoFrameExtractor.exactFrames(from: pattern, at: times)

        #expect(frames.map(\.requestedTime) == times)
        #expect(frames.map { ($0.actualTime / frameDuration).rounded() } == [30, 3, 3, 12])
        #expect(frames.allSatisfy { $0.image.width == Int(size.width) && $0.image.height == Int(size.height) })
    }

    /// A paused player reports a frame's own start, which at 29.97 has no exact seconds. Rounding it
    /// down on the way to the generator returns the frame before.
    @Test func aFramesOwnStartReturnsThatFrame() async throws {
        let url = TestBundleResources.shared.sample_timecode_offset_mov
        let starts = (1 ..< 30).map { CMTime(value: $0 * 1001, timescale: 30000).seconds }

        let frames = try await VideoFrameExtractor.exactFrames(from: url, at: starts)

        #expect(frames.count == starts.count)
        for frame in frames {
            #expect(abs(frame.actualTime - frame.requestedTime) < 0.0001, "asked \(frame.requestedTime), got \(frame.actualTime)")
        }
    }

    @Test func aTimePastTheEndIsAbsent() async throws {
        let duration = try await VideoFrameExtractor.duration(of: pattern)
        let frames = try await VideoFrameExtractor.exactFrames(from: pattern, at: [duration + 1, 0.5])
        #expect(frames.map(\.requestedTime) == [0.5])
    }
}
