import Foundation
@testable import SPFKVideo
import SPFKBase
import Testing

/// Pure-function unit tests for the helpers behind `VideoTrackReader.read(from:)` - no video
/// fixture needed, since these don't touch AVFoundation at all.
@Suite
struct VideoTrackReaderTests {
    // MARK: - rotationDegrees

    @Test func rotationDegreesIdentityTransformIsZero() {
        #expect(VideoTrackReader.rotationDegrees(from: .identity) == 0)
    }

    @Test func rotationDegreesQuarterTurnClockwise() {
        // 90° clockwise: a portrait phone video's typical preferredTransform.
        let transform = CGAffineTransform(rotationAngle: .pi / 2)
        #expect(VideoTrackReader.rotationDegrees(from: transform) == 90)
    }

    @Test func rotationDegreesHalfTurn() {
        let transform = CGAffineTransform(rotationAngle: .pi)
        #expect(VideoTrackReader.rotationDegrees(from: transform) == 180)
    }

    @Test func rotationDegreesThreeQuarterTurn() {
        let transform = CGAffineTransform(rotationAngle: -.pi / 2)
        let degrees = VideoTrackReader.rotationDegrees(from: transform)
        // -90° normalizes to 270°.
        #expect(degrees == 270)
    }

    @Test func rotationDegreesAlwaysNormalizesToMultipleOf90() {
        // A transform that isn't an exact multiple of 90° (e.g. a slight lens-correction
        // skew) should still snap to the nearest cardinal rotation, not return a raw angle.
        let transform = CGAffineTransform(rotationAngle: (.pi / 2) + 0.05)
        let degrees = VideoTrackReader.rotationDegrees(from: transform)
        #expect(degrees % 90 == 0)
    }

    // MARK: - fourCCString

    @Test func fourCCStringDecodesAVC1() {
        // 'a','v','c','1' packed big-endian into a FourCharCode, matching how
        // CMFormatDescriptionGetMediaSubType actually returns codec identifiers.
        let fourCC: FourCharCode = 0x61766331
        #expect(VideoTrackReader.fourCCString(fourCC) == "avc1")
    }

    @Test func fourCCStringDecodesHVC1() {
        let fourCC: FourCharCode = 0x68766331
        #expect(VideoTrackReader.fourCCString(fourCC) == "hvc1")
    }

    @Test func fourCCStringReturnsNilForNonPrintableBytes() {
        // Byte 0x00 falls outside the printable ASCII range (0x20...0x7E) this function
        // requires, so it should refuse to decode rather than return garbage.
        let fourCC: FourCharCode = 0x00000000
        #expect(VideoTrackReader.fourCCString(fourCC) == nil)
    }
}
