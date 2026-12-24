// Copyright Ryan Francesconi. All Rights Reserved. Revision History at https://github.com/ryanfrancesconi/spfk-video

import AVFoundation
import Foundation

/// Playback control for a single video: load, play, pause, seek and speed.
///
/// Owns an `AVPlayer` and nothing visual, so the same transport drives an inline preview or a
/// detached window without knowing either exists. A view observes ``eventHandler`` and reads back
/// whatever it needs; the transport never reaches into a view.
///
/// **This does not drive the playhead.** A playhead animation is seeded from the player's timebase
/// so the render server can carry the motion -- see `PlaybackAnimation(player:)` in spfk-ui. The
/// transport's job is to report *when* the seed became stale (``Event/rateChanged``,
/// ``Event/didSeek``), not to interpolate position itself.
@MainActor
public final class VideoTransport {
    /// Everything a view needs to know to re-read state. Deliberately one handler with an event
    /// enum rather than a closure per concern, matching the convention across these packages.
    public enum Event: Sendable, Equatable {
        /// A file finished loading, or failed to. Speeds and duration are only meaningful after this.
        case readyChanged
        /// Playback started, stopped, or changed speed. Any playhead seed is now stale.
        case rateChanged
        /// A seek completed. Any playhead seed is now stale.
        case didSeek
        /// Playback reached the end of the segment.
        case reachedEnd
        /// Output level or mute changed.
        case volumeChanged
        /// The file's audio tracks finished loading. Separate from ``readyChanged`` because the
        /// track read is asynchronous and lands after it.
        case audioTracksChanged
    }

    public var eventHandler: ((Event) -> Void)?

    public let player = AVPlayer()

    public private(set) var url: URL?

    /// Applied to the current item. ``load(url:)`` and ``unload()`` clear it: a composition is built
    /// from one asset.
    public var videoComposition: AVVideoComposition? {
        didSet { player.currentItem?.videoComposition = videoComposition }
    }

    /// The loaded item's asset, to build a ``videoComposition`` from.
    public var asset: AVAsset? {
        player.currentItem?.asset
    }

    /// The speed `play()` will use. Setting this while playing changes speed immediately.
    ///
    /// A speed the current item cannot manage is kept as the *selection* but not applied, so
    /// switching to a file that supports it resumes the user's intent rather than silently
    /// resetting them to 1x.
    public var speed: PlaybackSpeed = .normal {
        didSet {
            guard speed != oldValue else { return }
            guard isPlaying else { return }
            applySpeed()
        }
    }

    /// Output level, 0...1.
    ///
    /// Clamped rather than trusted: `AVPlayer.volume` outside that range is undefined, and a slider
    /// bound to a resizing view can hand over a value fractionally past either end.
    public var volume: Float {
        get { player.volume }
        set {
            player.volume = min(max(0, newValue), 1)
            eventHandler?(.volumeChanged)
        }
    }

    /// Silences output without disturbing ``volume``, so unmuting returns to the level the user set
    /// rather than to whatever a slider was last dragged to.
    public var isMuted: Bool {
        get { player.isMuted }
        set {
            player.isMuted = newValue
            eventHandler?(.volumeChanged)
        }
    }

    private var statusObservation: NSKeyValueObservation?
    private var rateObservation: NSKeyValueObservation?
    private var timeControlObservation: NSKeyValueObservation?

    /// `nonisolated(unsafe)` because `deinit` has to remove the observer and cannot hop to the main
    /// actor to do it. The token is written only from main-actor methods, and `deinit` runs when no
    /// other reference survives, so there is no concurrent access to guard against.
    private nonisolated(unsafe) var endObserver: (any NSObjectProtocol)?

    public init() {
        player.actionAtItemEnd = .pause

        seekCoalescer.onSettled = { [weak self] in self?.eventHandler?(.didSeek) }

        rateObservation = player.observe(\.rate, options: [.new, .old]) { [weak self] _, change in
            guard change.newValue != change.oldValue else { return }
            MainActor.assumeIsolated { self?.eventHandler?(.rateChanged) }
        }

        // `rate` alone is not enough for anything that reads the timebase. It flips to its target
        // the instant playback is *requested*, while the timebase's effective rate stays zero until
        // playback actually begins -- so a listener that anchors an animation on `rate` gets no
        // usable clock and silently falls back to whatever coarse updates it has. `timeControlStatus`
        // reaching `.playing` is the moment the timebase is live.
        timeControlObservation = player.observe(\.timeControlStatus, options: [.new, .old]) {
            [weak self] _, change in
            guard change.newValue != change.oldValue else { return }
            MainActor.assumeIsolated { self?.eventHandler?(.rateChanged) }
        }
    }

    deinit {
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
        }
    }

    // MARK: - Loading

    public func load(url: URL) {
        unload()
        self.url = url

        install(item: AVPlayerItem(url: url))
        loadAudioTracks(for: url)
    }

    /// Makes `item` the player's, with its observers and the settings an item carries.
    func install(item: AVPlayerItem) {
        removeEndObserver()
        item.videoComposition = videoComposition
        player.replaceCurrentItem(with: item)

        statusObservation = item.observe(\.status, options: [.new]) { [weak self] _, _ in
            MainActor.assumeIsolated {
                // `item.tracks` is empty until the item is ready, so a selection made before this
                // point had nothing to enable and is applied again here.
                self?.applyAudioTrackSelection()
                self?.eventHandler?(.readyChanged)
            }
        }

        applyPlaybackEndTime()

        endObserver = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.didPlayToEndTimeNotification,
            object: item,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.eventHandler?(.reachedEnd) }
        }
    }

    public func unload() {
        player.pause()
        statusObservation = nil

        removeEndObserver()

        videoComposition = nil
        player.replaceCurrentItem(with: nil)
        url = nil
        playbackEndTime = nil

        // A seek waiting on the outgoing item names a position in a file that is gone.
        seekCoalescer.cancelPending()

        // The selection itself survives, so loading a file that carries the same track restores it.
        availableAudioTracks = []
    }

    private func removeEndObserver() {
        guard let endObserver else { return }
        NotificationCenter.default.removeObserver(endObserver)
        self.endObserver = nil
    }

    /// Re-renders the shown frame through ``videoComposition`` without seeking: a paused item redraws
    /// only when it is given a composition again.
    public func redrawVideoComposition() {
        guard let videoComposition, let item = player.currentItem else { return }
        item.videoComposition = videoComposition.mutableCopy() as? AVVideoComposition
    }

    // MARK: - State

    public var isReady: Bool {
        player.currentItem?.status == .readyToPlay
    }

    /// A pause the player makes on its own drops `rate` first and may post no `timeControlStatus`
    /// change after it, so both are read.
    public var isPlaying: Bool {
        player.rate != 0 && player.timeControlStatus != .paused
    }

    /// Seconds, or zero when nothing is loaded. An unloaded transport reporting zero rather than
    /// NaN keeps every caller from having to guard `CMTimeGetSeconds` themselves.
    public var duration: TimeInterval {
        guard let item = player.currentItem else { return 0 }
        let seconds = CMTimeGetSeconds(item.duration)
        return seconds.isFinite ? seconds : 0
    }

    public var currentTime: TimeInterval {
        let seconds = CMTimeGetSeconds(player.currentTime())
        return seconds.isFinite ? seconds : 0
    }

    /// The speeds the loaded item can actually play. Empty until the item is ready.
    public var availableSpeeds: [PlaybackSpeed] {
        guard let item = player.currentItem else { return [] }
        return PlaybackSpeed.available(on: item)
    }

    /// The speed the loaded item will actually be played at.
    ///
    /// Differs from ``speed`` only when the selection is one this item cannot manage, which is
    /// deliberately kept rather than reset - see there. **This is what a readout should show**:
    /// displaying the selection instead means a bar reading `0.25x` over a file playing at `1x`,
    /// which is knowable the moment the item is ready rather than a surprise at the first press of
    /// play.
    public var effectiveSpeed: PlaybackSpeed {
        guard let item = player.currentItem, speed.isAvailable(on: item) else {
            return .normal
        }

        return speed
    }

    // MARK: - Audio tracks

    /// The file's audio tracks. Empty until the read that ``load(url:)`` starts completes, which is
    /// announced by ``Event/audioTracksChanged``.
    public private(set) var availableAudioTracks: [AudioTrackDescription] = []

    /// Which track is heard. `nil` leaves the file's own arrangement alone, which is what a
    /// single-track file wants and what an untouched multi-track file falls back to.
    ///
    /// Kept as the *selection* even when the loaded item does not carry it, so switching to a file
    /// that does resumes the user's intent - the same rule ``speed`` follows.
    public var selectedAudioTrack: AudioTrackDescription.ID? {
        didSet {
            guard selectedAudioTrack != oldValue else { return }
            applyAudioTrackSelection()
        }
    }

    /// Enables exactly the selected audio track and disables the rest.
    ///
    /// `AVPlayerItemTrack.isEnabled` rather than `selectMediaOption(_:in:)`: an
    /// `AVMediaSelectionOption` exposes no track identifier, so mapping a chosen track onto an
    /// option means matching on display name or language - which two tracks of one language make
    /// ambiguous. Per-track enabling keys on `trackID` and works whether or not the container
    /// declares an audible group.
    ///
    /// Automatic media selection is turned off alongside, or AVFoundation re-picks by system
    /// language on a file that does declare a group and overrides the choice.
    private func applyAudioTrackSelection() {
        guard let item = player.currentItem, let selectedAudioTrack else { return }

        player.appliesMediaSelectionCriteriaAutomatically = false

        let audioTracks = item.tracks.filter { $0.assetTrack?.mediaType == .audio }

        // A selection naming no loaded track leaves the item alone rather than silencing every
        // track - a stale choice should not make the file mute.
        guard audioTracks.contains(where: { $0.matches(selectedAudioTrack) }) else { return }

        for track in audioTracks {
            track.isEnabled = track.matches(selectedAudioTrack)
        }
    }

    /// Reads the file's audio tracks, then re-applies any standing selection to the new item.
    private func loadAudioTracks(for url: URL) {
        Task { [weak self] in
            let tracks = await AudioTrackReader.read(from: url)

            guard let self, self.url == url else { return }

            availableAudioTracks = tracks
            applyAudioTrackSelection()
            eventHandler?(.audioTracksChanged)
        }
    }

    // MARK: - Transport

    public func play() {
        guard isReady else { return }

        // Restarting from the end is what a user means by pressing play there, rather than nothing
        // happening because the playhead is already parked at the last frame.
        if duration > 0, currentTime >= duration - Self.endEpsilon {
            player.seek(to: .zero)
        }

        applySpeed()
    }

    /// Seeks to `time` and plays from there, without the restart-from-the-end check ``play()``
    /// makes.
    public func play(from time: TimeInterval) {
        guard isReady else { return }

        seek(to: time)
        applySpeed()
    }

    public func pause() {
        player.pause()
    }

    /// Where forward playback stops, posting ``Event/reachedEnd`` as the file's own end does.
    /// `nil` plays to the end. Cleared by ``unload()``.
    public var playbackEndTime: TimeInterval? {
        didSet {
            guard playbackEndTime != oldValue else { return }
            applyPlaybackEndTime()
        }
    }

    private func applyPlaybackEndTime() {
        player.currentItem?.forwardPlaybackEndTime = playbackEndTime.map {
            CMTime(seconds: $0, preferredTimescale: 600)
        } ?? .invalid
    }

    public func togglePlayPause() {
        isPlaying ? pause() : play()
    }

    /// Steps whole frames, forward on a positive count and backward on a negative one.
    ///
    /// Uses `AVPlayerItem.step(byCount:)` rather than seeking by a computed frame duration, so it
    /// lands on real frame boundaries without this type needing to know the frame rate - which is
    /// not constant in every container anyway.
    ///
    /// Stepping pauses first: a frame step during playback is immediately overtaken and reads as
    /// nothing having happened.
    public func stepFrames(_ count: Int) {
        guard let item = player.currentItem, isReady, count != 0 else { return }
        guard count > 0 ? item.canStepForward : item.canStepBackward else { return }

        pause()
        item.step(byCount: count)
        eventHandler?(.didSeek)
    }

    /// Whether frame stepping is possible in a direction. Once an item is ready these do not change,
    /// even at the very start or end of the clip.
    public func canStepFrames(forward: Bool) -> Bool {
        guard let item = player.currentItem, isReady else { return false }
        return forward ? item.canStepForward : item.canStepBackward
    }

    /// Moves the playhead by `seconds` relative to where it is, clamped to the clip.
    public func step(by seconds: TimeInterval) {
        guard isReady else { return }
        pause()
        seek(to: currentTime + seconds)
    }

    /// A drag emits one seek per mouse-move, faster than `AVPlayer` can serve them. See
    /// ``AVPlayerSeekCoalescer``.
    let seekCoalescer = AVPlayerSeekCoalescer()

    public func seek(to time: TimeInterval, precise: Bool = true) {
        guard isReady else { return }

        let clamped = min(max(0, time), duration)
        let target = CMTime(seconds: clamped, preferredTimescale: 600)

        seekCoalescer.seek(player, to: target, tolerance: precise ? .zero : .positiveInfinity)
    }

    // MARK: - Private

    /// Playback within a frame of the end counts as being at the end.
    private static let endEpsilon: TimeInterval = 1.0 / 60

    private func applySpeed() {
        player.playImmediately(atRate: effectiveSpeed.rate)
    }
}

private extension AVPlayerItemTrack {
    /// Whether this is the track a neutral identifier names.
    ///
    /// `AudioTrackReader` builds its identifiers from the same `trackID`, which is what lets a
    /// listing made off the asset address a track on a live player item.
    func matches(_ id: AudioTrackDescription.ID) -> Bool {
        guard let assetTrack else { return false }
        return AudioTrackDescription.ID(persistentTrackID: assetTrack.trackID) == id
    }
}
