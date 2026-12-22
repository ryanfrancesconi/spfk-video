// Copyright Ryan Francesconi. All Rights Reserved. Revision History at https://github.com/ryanfrancesconi/spfk-video

import AVFoundation
import Foundation
import SPFKBase
import SPFKTesting
import Testing

@testable import SPFKVideo

/// The start timecode of what ``VideoEditRenderer`` and ``VideoFormatConverter`` write.
@Suite(.tags(.file))
final class VideoTimecodeExportTests {
    /// 60 frames at 29.97 drop frame, starting at `01:00:00;01`.
    private let source = TestBundleResources.shared.sample_timecode_offset_mov
    private let sourceStart = "01:00:00;01"

    /// One second is inside the source's frame 29.
    private let trim = TrimDescription(inPoint: 1, outPoint: 2)
    private let trimmedStart = "01:00:01;00"

    private let directory: URL

    init() throws {
        directory = FileManager.default.temporaryDirectory.appending(component: "VideoTimecodeExportTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    private func start(of url: URL) async throws -> String? {
        try #require(await VideoTrackReader.read(from: url).videoTrack).startTimecodeString
    }

    private func render(
        _ url: URL,
        _ trim: TrimDescription,
        filter: VideoFrameFilter? = nil,
        to name: String
    ) async throws -> URL {
        try await VideoEditRenderer(
            sourceURL: url, trim: trim, filter: filter, outputURL: directory.appending(component: name)
        ).render()
    }

    @Test(arguments: ["mov", "mp4", "m4v"])
    func aTrimMovesTheStart(pathExtension: String) async throws {
        let once = try await render(source, trim, to: "once.\(pathExtension)")
        #expect(try await start(of: once) == trimmedStart)

        let twice = try await render(once, TrimDescription(inPoint: 0.5, outPoint: 0), to: "twice.\(pathExtension)")
        #expect(try await start(of: twice) == "01:00:01;15")
    }

    /// The XMP toolkit adds the track's edit list offset to the stored value on every save, so a track
    /// that has one drifts.
    @Test func theWrittenTrackHasNoEditOffset() async throws {
        let output = try await render(source, trim, to: "out.mov")
        let tracks = try await AVURLAsset(url: output).loadTracks(withMediaType: .timecode)
        #expect(tracks.count == 1)

        let segments = try await #require(tracks.first).load(.segments)
        #expect(segments.map(\.timeMapping.source.start) == [.zero])
    }

    @Test(arguments: [false, true])
    func aFilteredRenderKeepsIt(isTrimmed: Bool) async throws {
        let output = try await render(
            source, isTrimmed ? trim : TrimDescription(), filter: VideoFrameFilterRenderTests.invert, to: "out.mov"
        )
        #expect(try await start(of: output) == (isTrimmed ? trimmedStart : sourceStart))
    }

    @Test(arguments: [
        (VideoConversionPreset.hevcHighestQuality, VideoConversionContainer.mp4, false),
        (.hevcHighestQuality, .mp4, true),
        (.proRes422, .mov, false),
        (.proRes422, .mov, true),
        (.passthrough, .mp4, false),
    ])
    func aConversionKeepsIt(preset: VideoConversionPreset, container: VideoConversionContainer, isTrimmed: Bool) async throws {
        let conversion = VideoConversionSource(
            input: source,
            output: directory.appending(component: "out.\(container.pathExtension)"),
            options: VideoConversionOptions(preset: preset, container: container),
            trim: isTrimmed ? trim : nil
        )
        let output = try await VideoFormatConverter(source: conversion).convert().output

        #expect(try await start(of: output) == (isTrimmed ? trimmedStart : sourceStart))
    }

    @Test(arguments: ["mov", "mp4"])
    func aBreakInTheTimecodeIsKept(pathExtension: String) async throws {
        let broken = directory.appending(component: "broken.mov")
        try FileManager.default.copyItem(at: TestBundleResources.shared.sample_mov, to: broken)
        try await VideoTestFixture.addTimecode([(0, 100), (1, 5000)], to: broken)

        let output = try await render(broken, TrimDescription(inPoint: 0.4, outPoint: 1.6), to: "out.\(pathExtension)")
        let runs = try #require(try await AVURLAsset(url: output).admittedTimecodeRuns().first)

        #expect(runs.map(\.value) == [.frames(110), .frames(5000)])
        #expect(runs.map(\.start.seconds).last.map { abs($0 - 0.6) < 0.001 } == true)
    }

    @Test func aSourceWithNoTimecodeGainsNone() async throws {
        let output = try await render(TestBundleResources.shared.sample_mov, trim, to: "out.mov")
        #expect(try await AVURLAsset(url: output).loadTracks(withMediaType: .timecode).isEmpty)
    }
}
