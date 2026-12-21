// Copyright Ryan Francesconi. All Rights Reserved. Revision History at https://github.com/ryanfrancesconi/spfk-video

import Foundation
import SPFKBase
import SPFKTesting
import Testing

@testable import SPFKVideo

@Suite(.tags(.file))
struct VideoCaptureMetadataTests {
    private let mov = TestBundleResources.shared.sample_mov
    private let qtmeta = TestBundleResources.shared.qtmeta_mov

    // MARK: - Reading

    @Test func readsTheOffsetAndAltitudeOfAnIPhoneStyleFile() async throws {
        let capture = try #require(await VideoCaptureMetadata.read(from: mov))

        #expect(capture == VideoCaptureMetadata(
            creationDate: Date(timeIntervalSince1970: 1_785_697_200),
            creationTimeZoneOffset: -25200,
            latitude: 45.5152,
            longitude: -122.6784,
            altitude: 15,
            make: "Spongefork",
            model: "SPFKTestFixture",
            software: "make-video-fixture.swift"
        ))
    }

    @Test func aFileWithoutCaptureMetadataReadsAsNil() async {
        #expect(await VideoCaptureMetadata.read(from: TestBundleResources.shared.sample_mkv) == nil)
    }

    // MARK: - parseCreationDate

    @Test(arguments: [
        ("2026-08-02T12:00:00-0700", -25200),
        ("2026-08-02T12:00:00-07:00", -25200),
        ("2026-08-03T00:30:00+05:30", 19800),
        ("2026-08-02T19:00:00Z", 0),
    ])
    func parsesTheInstantAndItsOffset(string: String, offset: Int) throws {
        let parsed = try #require(VideoCaptureMetadata.parseCreationDate(string))
        #expect(parsed.date == Date(timeIntervalSince1970: 1_785_697_200))
        #expect(parsed.offset == offset)
    }

    /// Without an offset the instant is unknown, so the caller falls back to AVFoundation's date.
    @Test(arguments: ["2026-08-02T12:00:00", "2026-13-02T12:00:00-0700", "2026"])
    func rejectsADateItCannotPlace(string: String) {
        #expect(VideoCaptureMetadata.parseCreationDate(string) == nil)
    }

    // MARK: - The persisted QuickTime user data

    /// Both products persist this value, so reading the offset and altitude must not change it.
    @Test func theStoredUserDataKeepsItsValues() async throws {
        let userData = try #require(await VideoTrackReader.read(from: mov).quickTimeUserData)

        #expect(userData == QuickTimeUserData(
            latitude: 45.5152,
            longitude: -122.6784,
            deviceMake: "Spongefork",
            deviceModel: "SPFKTestFixture",
            deviceSoftware: "make-video-fixture.swift",
            creationDate: Date(timeIntervalSince1970: 1_785_697_200)
        ))
    }

    @Test func theStoredUserDataOfALegacyFileKeepsItsValues() async {
        let userData = await VideoTrackReader.read(from: qtmeta).quickTimeUserData
        #expect(userData == QuickTimeUserData(deviceSoftware: "Lavf63.1.100"))
    }

    // MARK: - parseISO6709

    @Test func parseISO6709ParsesPositiveLatitudeNegativeLongitude() {
        let result = VideoCaptureMetadata.parseISO6709("+37.3349-122.0090+000.000/")
        #expect(result.latitude == 37.3349)
        #expect(result.longitude == -122.0090)
        #expect(result.altitude == 0)
    }

    @Test func parseISO6709ParsesNegativeLatitudePositiveLongitude() {
        let result = VideoCaptureMetadata.parseISO6709("-33.8688+151.2093/")
        #expect(result.latitude == -33.8688)
        #expect(result.longitude == 151.2093)
    }

    @Test func parseISO6709ParsesWithoutAltitude() {
        let result = VideoCaptureMetadata.parseISO6709("+45.3496-121.8368/")
        #expect(result.latitude == 45.3496)
        #expect(result.longitude == -121.8368)
        #expect(result.altitude == nil)
    }

    @Test func parseISO6709ReturnsNilForMalformedString() {
        let result = VideoCaptureMetadata.parseISO6709("not a coordinate")
        #expect(result.latitude == nil)
        #expect(result.longitude == nil)
    }

    @Test func parseISO6709ReturnsNilForEmptyString() {
        let result = VideoCaptureMetadata.parseISO6709("")
        #expect(result.latitude == nil)
        #expect(result.longitude == nil)
    }

    @Test func parseISO6709ParsesNegativeAltitude() {
        let result = VideoCaptureMetadata.parseISO6709("+31.5590+035.4732-430.500/")
        #expect(result.latitude == 31.5590)
        #expect(result.longitude == 35.4732)
        #expect(result.altitude == -430.5)
    }
}
