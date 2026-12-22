// Copyright Ryan Francesconi. All Rights Reserved. Revision History at https://github.com/ryanfrancesconi/spfk-video

import AVFoundation
import CoreGraphics
import CoreMedia
import Foundation
import Testing

@testable import SPFKVideo

// MARK: - Synthetic video fixture for tests

enum VideoTestFixtureError: Error {
    case pixelBufferPoolUnavailable(index: Int)
    case writerStopped(index: Int, status: AVAssetWriter.Status, underlying: (any Error)?)
    case pixelBufferAllocationFailed(index: Int, status: CVReturn)
    case appendFailed(index: Int, underlying: (any Error)?)
}

enum VideoTestFixture {
    /// Generates a synthetic H.264 MP4 video at a temporary path.
    ///
    /// Each frame is a solid color that shifts across the duration, providing distinct
    /// per-second content without requiring a bundled binary asset. Call sites are
    /// responsible for cleaning up the returned URL with `FileManager.removeItem`.
    ///
    /// - Parameters:
    ///   - duration: Video duration in seconds.
    ///   - size: Output frame dimensions. Must be even values for H.264 encoding.
    static func makeTestVideo(
        duration: TimeInterval = 10.0,
        size: CGSize = CGSize(width: 640, height: 360)
    ) async throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString + ".mp4")

        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)

        let videoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: Int(size.width),
            AVVideoHeightKey: Int(size.height),
        ]
        let writerInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        writerInput.expectsMediaDataInRealTime = false

        let pixelBufferAttrs: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB,
            kCVPixelBufferWidthKey as String: Int(size.width),
            kCVPixelBufferHeightKey as String: Int(size.height),
        ]
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: writerInput,
            sourcePixelBufferAttributes: pixelBufferAttrs
        )

        writer.add(writerInput)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)

        let frameRate = 30
        let timescale: CMTimeScale = 600
        let totalFrames = Int(duration) * frameRate

        // A file shorter than `duration` gives its caller no way to tell, so every failure below
        // throws rather than stopping early.
        do {
            for i in 0..<totalFrames {
                // A failed writer never becomes ready again, so waiting on it alone would spin forever.
                while !writerInput.isReadyForMoreMediaData {
                    guard writer.status == .writing else {
                        throw VideoTestFixtureError.writerStopped(
                            index: i, status: writer.status, underlying: writer.error
                        )
                    }
                    await Task.yield()
                }

                let presentationTime = CMTime(
                    value: CMTimeValue(i * Int(timescale) / frameRate),
                    timescale: timescale
                )

                guard let pool = adaptor.pixelBufferPool else {
                    throw VideoTestFixtureError.pixelBufferPoolUnavailable(index: i)
                }
                var pixelBuffer: CVPixelBuffer?
                let status = CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &pixelBuffer)
                guard status == kCVReturnSuccess, let pixelBuffer else {
                    throw VideoTestFixtureError.pixelBufferAllocationFailed(index: i, status: status)
                }

                fillPixelBuffer(pixelBuffer, frameIndex: i, totalFrames: totalFrames)

                guard adaptor.append(pixelBuffer, withPresentationTime: presentationTime) else {
                    throw VideoTestFixtureError.appendFailed(index: i, underlying: writer.error)
                }
            }
        } catch {
            writer.cancelWriting()
            try? FileManager.default.removeItem(at: url)
            throw error
        }

        writerInput.markAsFinished()

        await withCheckedContinuation { continuation in
            writer.finishWriting { continuation.resume() }
        }

        if let error = writer.error {
            try? FileManager.default.removeItem(at: url)
            throw error
        }

        return url
    }

    /// Adds a 25 fps timecode track to the QuickTime movie at `url`, a sample for each (start, frame count).
    static func addTimecode(_ samples: [(start: TimeInterval, count: UInt32)], to url: URL) async throws {
        var description: CMFormatDescription?
        CMTimeCodeFormatDescriptionCreate(
            allocator: kCFAllocatorDefault, timeCodeFormatType: kCMTimeCodeFormatType_TimeCode32,
            frameDuration: CMTime(value: 1, timescale: 25), frameQuanta: 25, flags: kCMTimeCodeFlag_24HourMax,
            extensions: nil, formatDescriptionOut: &description
        )

        let format = try #require(description)
        let movie = AVMutableMovie(url: url, options: nil)
        movie.defaultMediaDataStorage = AVMediaDataStorage(url: url)

        let track = try #require(movie.addMutableTrack(withMediaType: .timecode, copySettingsFrom: nil))
        let duration = try await movie.load(.duration)
        let starts = samples.map { CMTime(seconds: $0.start, preferredTimescale: 600) } + [duration]

        for (index, sample) in samples.enumerated() {
            let run = TimecodeRun(start: starts[index], value: .frames(sample.count), format: format)
            let buffer = try VideoExport.sampleBuffer(for: run, duration: starts[index + 1] - starts[index])
            try track.append(buffer, decodeTime: nil, presentationTime: nil)
        }

        let range = CMTimeRange(start: .zero, duration: duration)
        try #require(track.insertMediaTimeRange(range, into: range))
        try movie.writeHeader(to: url, fileType: .mov, options: .addMovieHeaderToDestination)
    }

    private static func fillPixelBuffer(
        _ buffer: CVPixelBuffer,
        frameIndex: Int,
        totalFrames: Int
    ) {
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }

        let width = CVPixelBufferGetWidth(buffer)
        let height = CVPixelBufferGetHeight(buffer)
        let bytesPerRow = CVPixelBufferGetBytesPerRow(buffer)
        guard let baseAddress = CVPixelBufferGetBaseAddress(buffer) else { return }

        let progress = CGFloat(frameIndex) / CGFloat(max(totalFrames - 1, 1))

        guard let context = CGContext(
            data: baseAddress,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
        ) else { return }

        context.setFillColor(red: progress, green: 0.3, blue: 1.0 - progress, alpha: 1.0)
        context.fill(CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height)))
    }
}
