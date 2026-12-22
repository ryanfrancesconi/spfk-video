// Copyright Ryan Francesconi. All Rights Reserved. Revision History at https://github.com/ryanfrancesconi/spfk-video

import CoreMedia
import Foundation
import Testing

@testable import SPFKVideo

/// Moving a timecode value by the time cut ahead of it.
@Suite
struct TimecodeTrackTests {
    private static func time(_ seconds: Double) -> CMTime {
        CMTime(seconds: seconds, preferredTimescale: 600)
    }

    private func clock(_ quanta: Int = 25, _ frameDuration: CMTime = CMTime(value: 1, timescale: 25), isDrop: Bool = false) throws -> TimecodeClock {
        try TimecodeClock(frameDuration: frameDuration, quanta: quanta, isDrop: isDrop)
    }

    private func dropClock() throws -> TimecodeClock {
        try clock(30, CMTime(value: 1001, timescale: 30000), isDrop: true)
    }

    private func format() throws -> CMFormatDescription {
        var description: CMFormatDescription?
        CMTimeCodeFormatDescriptionCreate(
            allocator: kCFAllocatorDefault, timeCodeFormatType: kCMTimeCodeFormatType_TimeCode32,
            frameDuration: CMTime(value: 1, timescale: 25), frameQuanta: 25, flags: kCMTimeCodeFlag_24HourMax,
            extensions: nil, formatDescriptionOut: &description
        )
        return try #require(description)
    }

    /// One second is 29.97 frames: the frame on screen is the 29th, which rounding would call the 30th.
    @Test func aCutInsideAFrameKeepsThatFramesLabel() throws {
        let moved = try TimecodeValue.frames(107_893).moved(by: Self.time(1), on: dropClock())

        #expect(moved == .frames(107_922))
        #expect(try moved.timecode(at: .fps29_97d).stringValue() == "01:00:01;00")
    }

    /// A cut meant for a frame lands up to half a 600 tick ahead of it.
    @Test func aCutJustAheadOfAFrameCountsAsThatFrame() throws {
        let clock = try clock()
        let frame = CMTime(value: 10, timescale: 25)

        #expect(clock.frames(in: frame) == 10)
        #expect(clock.frames(in: frame - CMTime(value: 1, timescale: 1200)) == 10)
        #expect(clock.frames(in: frame - CMTime(value: 1, timescale: 600)) == 9)
    }

    @Test func aMovePastMidnightWraps() throws {
        let clock = try clock()
        let dropClock = try dropClock()

        #expect(try TimecodeValue.frames(UInt32(clock.framesPerDay - 1)).moved(by: Self.time(1), on: clock) == .frames(24))
        #expect(try TimecodeValue.frames(UInt32(dropClock.framesPerDay - 1)).moved(by: Self.time(1), on: dropClock) == .frames(28))
        #expect(try TimecodeValue.frames(0).moved(by: Self.time(-1), on: clock) == .frames(UInt32(clock.framesPerDay - 25)))
    }

    /// `23:59:59;29` is the last drop-frame label of a day.
    @Test func aDropFrameDayEndsAtItsLastLabel() throws {
        let last = try TimecodeValue.frames(UInt32(dropClock().framesPerDay - 1))
        #expect(try last.timecode(at: .fps29_97d).stringValue() == "23:59:59;29")
    }

    /// `tc64` stores labels, so its count skips the dropped ones: `00:00:59;29` is followed by `00:01:00;02`.
    @Test func aTC64ValueSkipsDroppedLabels() throws {
        let clock = try dropClock()
        let moved = try TimecodeValue.components(h: 0, m: 0, s: 59, f: 29).moved(by: clock.frameDuration, on: clock)

        #expect(moved == .components(h: 0, m: 1, s: 0, f: 2))
        #expect(moved.sampleData == Data([0, 0, 0, 1, 0, 0, 0, 2]))
    }

    // MARK: - Clipping

    private func runs() throws -> [TimecodeRun] {
        let format = try format()
        return [
            TimecodeRun(start: .zero, value: .frames(100), format: format),
            TimecodeRun(start: Self.time(2), value: .frames(5000), format: format),
        ]
    }

    @Test func aRangeAcrossABreakKeepsBothRuns() throws {
        let clipped = try TimecodeRun.clip(runs(), to: CMTimeRange(start: Self.time(1), end: Self.time(3)))

        #expect(clipped.map(\.value) == [.frames(125), .frames(5000)])
        #expect(clipped.map(\.start) == [.zero, Self.time(1)])
    }

    /// Starts in 1200ths of a second: on the break, half a 600 tick ahead of it, and a second after.
    @Test(arguments: [2400: 5000, 2399: 5000, 3600: 5025] as [Int64: UInt32])
    func aRangeAfterABreakStartsInTheSecondRun(start: Int64, count: UInt32) throws {
        let range = CMTimeRange(start: CMTime(value: start, timescale: 1200), end: Self.time(4))
        let clipped = try TimecodeRun.clip(runs(), to: range)

        #expect(clipped.map(\.value) == [.frames(count)])
        #expect(clipped.first?.start == .zero)
    }

    @Test func aRangeBeforeABreakDropsTheSecondRun() throws {
        let clipped = try TimecodeRun.clip(runs(), to: CMTimeRange(start: .zero, end: Self.time(2)))
        #expect(clipped.map(\.value) == [.frames(100)])
    }

    /// The label at time zero is counted back from the first one the track states.
    @Test func aRunBeginningAfterTheRangeLabelsItsStart() throws {
        let late = try TimecodeRun(start: Self.time(1), value: .frames(100), format: format())
        let clipped = try TimecodeRun.clip([late], to: CMTimeRange(start: .zero, duration: .positiveInfinity))

        #expect(clipped.map(\.value) == [.frames(75)])
        #expect(clipped.first?.start == .zero)
    }
}
