# SPFKVideo

[![Version](https://img.shields.io/github/v/tag/ryanfrancesconi/spfk-video)](https://github.com/ryanfrancesconi/spfk-video/tags)
[![Swift](https://img.shields.io/endpoint?url=https%3A%2F%2Fswiftpackageindex.com%2Fapi%2Fpackages%2Fryanfrancesconi%2Fspfk-video%2Fbadge%3Ftype%3Dswift-versions)](https://swiftpackageindex.com/ryanfrancesconi/spfk-video)
[![Platforms](https://img.shields.io/endpoint?url=https%3A%2F%2Fswiftpackageindex.com%2Fapi%2Fpackages%2Fryanfrancesconi%2Fspfk-video%2Fbadge%3Ftype%3Dplatforms)](https://swiftpackageindex.com/ryanfrancesconi/spfk-video)

Video file reading, playback control, frame extraction and trimming through AVFoundation, with no
UI and no audio or image library dependency.

## Features

- Read a file's video track properties and capture metadata, including start timecode, QuickTime
  user data and MXF
- Detect FairPlay-protected content, and check that a metadata write kept every track
- Extract frames and cache them on disk
- Playback control without drawing (`VideoTransport`)
- List a file's audio tracks
- Lossless trim and rotate/mirror by remuxing, exact to the in-point (`VideoEditRenderer`)
- Per-frame Core Image filters for playback and export, re-encoding only when one is applied
- Format conversion with AVFoundation export presets (`VideoFormatConverter`)
- MXF and professional codecs after `ProVideoFormats.register()`, where Apple's Pro Video Formats
  package is installed

## Concurrency

Swift 6 language mode with strict concurrency checking. Playback control (`VideoTransport` and its
seek helpers) is `@MainActor`; the frame cache and `VideoEditRenderer` are actors, and properties
and options are Sendable values. `VideoFormatConverter.convert` runs off the caller's actor.
Cancelling the calling task stops an export, and no progress is reported after it returns; the
`progress` closure is called from a polling task, not on the caller's actor. Reading a start
timecode blocks on an `AVAssetReader`, so it runs on a thread of its own through
`BlockingCallAdmission` rather than on the cooperative pool.

## Notes

- Cached frames are keyed by file and time, with no freshness check. Delete a file's cached frames
  after rewriting it in place.

## About

[Spongefork](https://spongefork.com) is a small software studio in Portland, Oregon. Founded in [1999](https://spongefork.com/history/) by musician and developer [Ryan Francesconi](https://ryanfrancesconi.com/), Spongefork began as a live audio improvisation instrument of the same name. From 2026, it returns as a home for media tools and experiments for anyone curating collections of sound, photos or video. Alongside the apps, Spongefork shares open source components on [GitHub](https://github.com/ryanfrancesconi).
