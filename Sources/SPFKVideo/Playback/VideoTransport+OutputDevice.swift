// Copyright Ryan Francesconi. All Rights Reserved. Revision History at https://github.com/ryanfrancesconi/spfk-video

#if os(macOS)
    import AVFoundation
    import Foundation

    extension VideoTransport {
        /// The Core Audio UID of the device sound plays on, or `nil` for the system output.
        ///
        /// Name only a connected device: `AVPlayer` fails the item outright on one that is missing.
        /// An item that failed because its device was unplugged is loaded again here, at the same
        /// position and rate.
        public var outputDeviceUID: String? {
            get { player.audioOutputDeviceUniqueID }
            set {
                guard newValue != player.audioOutputDeviceUniqueID else { return }

                player.audioOutputDeviceUniqueID = newValue
                reloadFailedItem()
            }
        }

        /// A failed item never recovers, so its asset goes into a new one.
        private func reloadFailedItem() {
            guard let failed = player.currentItem, failed.status == .failed else { return }

            let time = player.currentTime()
            let rate = player.rate

            player.pause()
            seekCoalescer.cancelPending()
            install(item: AVPlayerItem(asset: failed.asset))

            if time.isNumeric {
                seekCoalescer.seek(player, to: time)
            }

            if rate != 0 {
                player.playImmediately(atRate: rate)
            }
        }
    }
#endif
