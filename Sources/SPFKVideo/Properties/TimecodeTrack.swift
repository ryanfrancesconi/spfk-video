// Copyright Ryan Francesconi. All Rights Reserved. Revision History at https://github.com/ryanfrancesconi/spfk-video

import AVFoundation
import CoreMedia
import Foundation
import SwiftTimecode

enum TimecodeTrackError: Error {
    case cannotRead((any Error)?)
    case unsupportedFormat(FourCharCode)
    case unsupportedRate
}

/// A stretch of a timecode track that counts without a break: `value` labels the frame at `start`,
/// and the count goes on from there until the next run.
struct TimecodeRun: Sendable {
    var start: CMTime
    var value: TimecodeValue
    let format: CMFormatDescription

    /// A track's runs on the asset's own timeline, its edit list applied. Blocks until they are read.
    static func read(_ track: AVAssetTrack, of asset: AVAsset, limit: Int = .max) throws -> [TimecodeRun] {
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        reader.add(output)

        guard reader.startReading() else { throw TimecodeTrackError.cannotRead(reader.error) }
        defer { reader.cancelReading() }

        var runs: [TimecodeRun] = []

        while runs.count < limit, let buffer = output.copyNextSampleBuffer() {
            guard let value = try TimecodeValue(buffer), let format = buffer.formatDescription else { continue }

            let trim = buffer.trimDurationAtStart
            let moved = trim > .zero ? try value.moved(by: trim, on: TimecodeClock(format)) : value
            runs.append(TimecodeRun(start: buffer.outputPresentationTimeStamp, value: moved, format: format))
        }

        if reader.status == .failed { throw TimecodeTrackError.cannotRead(reader.error) }

        return runs
    }

    /// The runs labeling `range`, their starts relative to it. The first always starts at zero, counted
    /// back when its run begins after the range does.
    static func clip(_ runs: [TimecodeRun], to range: CMTimeRange) throws -> [TimecodeRun] {
        var clipped: [TimecodeRun] = []

        for (index, run) in runs.enumerated() {
            if index + 1 < runs.count, runs[index + 1].start <= range.start + TimecodeClock.tolerance { continue }

            guard !clipped.isEmpty else {
                let value = try run.value.moved(by: range.start - run.start, on: TimecodeClock(run.format))
                clipped.append(TimecodeRun(start: .zero, value: value, format: run.format))
                continue
            }

            guard run.start < range.end else { break }
            clipped.append(TimecodeRun(start: run.start - range.start, value: run.value, format: run.format))
        }

        return clipped
    }
}

/// How a timecode track counts, which can differ from its video's rate.
struct TimecodeClock {
    /// Half a tick of the 600 timescale a trim is rounded to, so a cut meant for a frame can land this
    /// far ahead of it.
    static let tolerance = CMTime(value: 1, timescale: 1200)

    let frameDuration: CMTime
    let framesPerDay: Int
    let isDrop: Bool

    init(frameDuration: CMTime, quanta: Int, isDrop: Bool) throws {
        guard frameDuration.isNumeric, frameDuration > .zero, quanta > 0 else { throw TimecodeTrackError.unsupportedRate }

        self.frameDuration = frameDuration
        self.isDrop = isDrop

        // Drop frame skips two labels a minute, except each tenth, per 30 frames a second.
        framesPerDay = quanta * 86400 - (isDrop ? quanta / 30 * 2592 : 0)
    }

    init(_ format: CMFormatDescription) throws {
        try self.init(
            frameDuration: CMTimeCodeFormatDescriptionGetFrameDuration(format),
            quanta: Int(CMTimeCodeFormatDescriptionGetFrameQuanta(format)),
            isDrop: CMTimeCodeFormatDescriptionGetTimeCodeFlags(format) & kCMTimeCodeFlag_DropFrame != 0
        )
    }

    /// The whole frames in `offset`, rounded down: a label belongs to the frame on screen.
    func frames(in offset: CMTime) -> Int {
        // The extra microsecond absorbs Double error at exactly the tolerance.
        let seconds = offset.seconds + Self.tolerance.seconds + 0.000_001
        return Int((seconds / frameDuration.seconds).rounded(.down))
    }

    /// `count` moved by `frames`, wrapped at 24 hours.
    func wrapped(_ count: Int, adding frames: Int) -> Int {
        let sum = (count + frames) % framesPerDay
        return sum < 0 ? sum + framesPerDay : sum
    }
}

/// One `tmcd` media sample: a big-endian frame count (`tmcd`), or big-endian hours, minutes,
/// seconds and frames in 16 bits each (`tc64`).
enum TimecodeValue: Equatable, Sendable {
    case frames(UInt32)
    case components(h: UInt16, m: UInt16, s: UInt16, f: UInt16)

    /// Nil for a buffer holding no sample data.
    init?(_ buffer: CMSampleBuffer) throws {
        guard let block = CMSampleBufferGetDataBuffer(buffer),
              let format = CMSampleBufferGetFormatDescription(buffer),
              buffer.totalSampleSize > 0
        else { return nil }

        func bigEndian<T: FixedWidthInteger>(_: T.Type) -> T? {
            var value: T = 0
            let status = withUnsafeMutableBytes(of: &value) { bytes in
                bytes.baseAddress.map {
                    CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: MemoryLayout<T>.size, destination: $0)
                } ?? kCMBlockBufferBadPointerParameterErr
            }
            return status == kCMBlockBufferNoErr ? T(bigEndian: value) : nil
        }

        switch format.mediaSubType {
        case .timeCode32:
            guard let frames = bigEndian(UInt32.self) else { return nil }
            self = .frames(frames)

        case .timeCode64:
            guard let raw = bigEndian(UInt64.self) else { return nil }
            self = .components(
                h: UInt16(truncatingIfNeeded: raw >> 48), m: UInt16(truncatingIfNeeded: raw >> 32),
                s: UInt16(truncatingIfNeeded: raw >> 16), f: UInt16(truncatingIfNeeded: raw)
            )

        default:
            throw TimecodeTrackError.unsupportedFormat(format.mediaSubType.rawValue)
        }
    }

    /// The bytes the sample stores.
    var sampleData: Data {
        switch self {
        case let .frames(count):
            withUnsafeBytes(of: count.bigEndian) { Data($0) }
        case let .components(h, m, s, f):
            [h, m, s, f].reduce(into: Data()) { data, field in
                withUnsafeBytes(of: field.bigEndian) { data.append(contentsOf: $0) }
            }
        }
    }

    func timecode(at rate: TimecodeFrameRate) throws -> Timecode {
        switch self {
        case let .frames(count):
            try Timecode(.frames(Int(count)), at: rate)
        case let .components(h, m, s, f):
            try Timecode(.components(h: Int(h), m: Int(m), s: Int(s), f: Int(f)), at: rate)
        }
    }

    /// The label of the frame on screen `offset` after this one, in the same format.
    func moved(by offset: CMTime, on clock: TimecodeClock) throws -> TimecodeValue {
        let frames = clock.frames(in: offset)
        guard frames != 0 else { return self }

        switch self {
        case let .frames(count):
            return .frames(UInt32(clock.wrapped(Int(count), adding: frames)))

        case .components:
            guard let rate = TimecodeFrameRate(frameDuration: clock.frameDuration, drop: clock.isDrop) else {
                throw TimecodeTrackError.unsupportedRate
            }

            let count = try clock.wrapped(timecode(at: rate).frameCount.wholeFrames, adding: frames)
            let moved = try Timecode(.frames(count), at: rate).components
            return .components(h: UInt16(moved.hours), m: UInt16(moved.minutes), s: UInt16(moved.seconds), f: UInt16(moved.frames))
        }
    }
}

private extension CMSampleBuffer {
    /// What an edit list cuts from the front of the sample.
    var trimDurationAtStart: CMTime {
        guard let value = CMGetAttachment(self, key: kCMSampleBufferAttachmentKey_TrimDurationAtStart, attachmentModeOut: nil),
              CFGetTypeID(value) == CFDictionaryGetTypeID()
        else { return .zero }

        let time = CMTimeMakeFromDictionary(unsafeDowncast(value, to: CFDictionary.self))
        return time.isNumeric ? time : .zero
    }
}
