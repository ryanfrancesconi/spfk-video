// Copyright Ryan Francesconi. All Rights Reserved. Revision History at https://github.com/ryanfrancesconi/spfk-video

import AVFoundation
import CoreMedia
import Foundation
import SPFKBase

extension VideoExport {
    enum TimecodeWriteError: Error {
        case trackRefused
        case cannotMakeSample(OSStatus)

        /// The file reads back with another start than the one written.
        case mismatch
    }

    /// Replaces the timecode tracks of the export at `url` with the source's, moved to label the frames
    /// of `timeRange`. Does nothing for a source with no timecode, or one that can't be read.
    ///
    /// The samples carry the moved values from time zero, with no edit list offset: a passthrough export
    /// leaves one, which other readers skip and the XMP toolkit adds again on every save. Rewrites the
    /// header in place, so on a throw the caller deletes the file.
    static func carryTimecode(
        from sourceURL: URL,
        to url: URL,
        as fileType: AVFileType,
        timeRange: CMTimeRange,
        isolation: isolated (any Actor)? = #isolation
    ) async throws {
        let tracks: [[TimecodeRun]]

        do {
            tracks = try await AVURLAsset(url: sourceURL).admittedTimecodeRuns().map { try TimecodeRun.clip($0, to: timeRange) }
        } catch {
            try Task.checkCancellation()
            Log.error("The timecode of \(sourceURL.lastPathComponent) could not be read", error)
            return
        }

        guard tracks.isNotEmpty else { return }

        let movie = AVMutableMovie(url: url, options: nil)
        movie.defaultMediaDataStorage = AVMediaDataStorage(url: url)

        for exported in try await movie.loadTracks(withMediaType: .timecode) {
            movie.removeTrack(exported)
        }

        let videoTracks = try await movie.loadTracks(withMediaType: .video)
        let duration = try await movie.load(.duration)

        for runs in tracks {
            let track = try addTrack(of: runs, to: movie, duration: duration)

            for video in videoTracks {
                video.addTrackAssociation(to: track, type: .timecode)
            }
        }

        try movie.writeHeader(to: url, fileType: fileType, options: .addMovieHeaderToDestination)

        let written = try await AVURLAsset(url: url).admittedTimecodeRuns(limit: 1)

        guard written.map(\.first?.value) == tracks.map(\.first?.value) else {
            throw TimecodeWriteError.mismatch
        }
    }

    /// Adds a track of `runs`, each lasting until the next and the last until `duration`.
    private static func addTrack(
        of runs: [TimecodeRun],
        to movie: AVMutableMovie,
        duration: CMTime
    ) throws -> AVMutableMovieTrack {
        guard let track = movie.addMutableTrack(withMediaType: .timecode, copySettingsFrom: nil) else {
            throw TimecodeWriteError.trackRefused
        }

        let runs = runs.filter { $0.start < duration }

        for (index, run) in runs.enumerated() {
            let end = index + 1 < runs.count ? runs[index + 1].start : duration
            try track.append(sampleBuffer(for: run, duration: end - run.start), decodeTime: nil, presentationTime: nil)
        }

        let range = CMTimeRange(start: .zero, duration: duration)
        guard track.insertMediaTimeRange(range, into: range) else { throw TimecodeWriteError.trackRefused }

        return track
    }

    static func sampleBuffer(for run: TimecodeRun, duration: CMTime) throws -> CMSampleBuffer {
        let data = run.value.sampleData
        var block: CMBlockBuffer?
        var status = CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault, memoryBlock: nil, blockLength: data.count,
            blockAllocator: kCFAllocatorDefault, customBlockSource: nil, offsetToData: 0,
            dataLength: data.count, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block
        )

        guard status == kCMBlockBufferNoErr, let block else { throw TimecodeWriteError.cannotMakeSample(status) }

        status = data.withUnsafeBytes { bytes in
            bytes.baseAddress.map {
                CMBlockBufferReplaceDataBytes(with: $0, blockBuffer: block, offsetIntoDestination: 0, dataLength: data.count)
            } ?? kCMBlockBufferBadPointerParameterErr
        }

        guard status == kCMBlockBufferNoErr else { throw TimecodeWriteError.cannotMakeSample(status) }

        return try CMSampleBuffer(
            dataBuffer: block,
            formatDescription: run.format,
            numSamples: 1,
            sampleTimings: [CMSampleTimingInfo(duration: duration, presentationTimeStamp: run.start, decodeTimeStamp: run.start)],
            sampleSizes: [data.count]
        )
    }
}
