// Copyright Ryan Francesconi. All Rights Reserved. Revision History at https://github.com/ryanfrancesconi/spfk-video

#if os(macOS)
    import AVFoundation
    import Foundation
    import SPFKTesting
    import Testing

    @testable import SPFKVideo

    @MainActor
    struct VideoTransportOutputDeviceTests {
        /// Losing its device fails a player's item for good. Moving to a usable output has to bring the
        /// file back where it was, with the end and the composition the lost item carried.
        @Test func aFileThatLostItsDeviceComesBackWhereItWas() async throws {
            let transport = await VideoTransport.loaded(url: TestBundleResources.shared.sample_mov)
            try #require(transport.isReady)
            let duration = transport.duration

            transport.videoComposition = try await AVMutableVideoComposition.videoComposition(
                withPropertiesOf: AVURLAsset(url: TestBundleResources.shared.sample_mov)
            )
            transport.playbackEndTime = duration * 0.75

            let target = duration / 2
            transport.seek(to: target)
            try await waitUntil("the seek settles") { abs(transport.currentTime - target) < 0.05 }

            // A device no Mac has stands in for one that was unplugged: both fail the item alike.
            transport.outputDeviceUID = "no-such-device"
            transport.player.play()
            try await waitUntil("the item fails") { transport.player.currentItem?.status == .failed }
            transport.pause()

            transport.outputDeviceUID = nil
            try await waitUntil("the item is ready again") { transport.isReady }
            try await waitUntil("the position returns") { abs(transport.currentTime - target) < 0.25 }

            let item = try #require(transport.player.currentItem)
            #expect(!transport.isPlaying)
            #expect(item.videoComposition != nil)
            #expect(item.forwardPlaybackEndTime.isNumeric)
        }
    }
#endif
