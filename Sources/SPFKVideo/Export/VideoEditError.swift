// Copyright Ryan Francesconi. All Rights Reserved. Revision History at https://github.com/ryanfrancesconi/spfk-video

import Foundation
import SPFKBase

/// Errors thrown by ``VideoEditRenderer``.
public enum VideoEditError: Error {
    /// A file already exists at the requested output URL.
    case outputExists(URL)

    /// The output URL's path extension names a container the export session cannot write.
    /// MPEG-2 transport streams (`.ts`) are the common case - readable, but not writable.
    ///
    /// - Parameter alternatives: extensions this export *can* write, so the message can offer one
    ///   rather than only refusing. Read from the session itself, which is the only thing that
    ///   knows what this build and this source support; empty when no session exists yet.
    case unsupportedOutputContainer(String, alternatives: [String])

    /// The trim window does not describe a usable range of the source, either because the
    /// in-point falls at or past the end of the asset or because the asset has no duration.
    case trimOutOfRange(inPoint: TimeInterval, outPoint: TimeInterval, duration: TimeInterval)

    /// The export session could not be created for the source asset.
    case exportUnavailable(URL)

    /// The export ran but did not complete. Carries the session's own error when it had one.
    case exportFailed(URL, underlying: (any Error)?)

    /// The export was cancelled via ``VideoEditRenderer/cancel()`` or task cancellation.
    case cancelled

    /// The export completed but the result is missing audio or video the source had.
    ///
    /// A passthrough export drops a track the destination container cannot hold and still reports
    /// success, so this is the only signal that the render is not a faithful copy. Callers replace
    /// the user's original with the render, which makes the loss permanent and silent.
    case tracksLost(URL, missing: [String])

    /// A metadata write completed and the file came back without audio or video it had before.
    /// Unlike ``tracksLost(_:missing:)``, the file was changed. See ``MediaTrackInventory``.
    case tracksLostBySave(URL, missing: [String])

    /// The export completed and a video track's matrix in the output is not the one written.
    case orientationNotWritten(URL)

    /// The export completed and its start timecode could not be written.
    case timecodeNotWritten(URL, underlying: any Error)

    /// The video's codec has no preset to re-encode it with: ProRes RAW.
    case cannotReencode(URL)

    /// A re-encode mixes audio tracks into one, and this file has more than one.
    case multipleAudioTracks(URL)
}

// MARK: - LocalizedError

extension VideoEditError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case let .outputExists(url):
            localized("A file already exists at \(url.lastPathComponent)")

        case let .unsupportedOutputContainer(pathExtension, alternatives):
            alternatives.isEmpty
                ? localized("Video edits can't be written to .\(pathExtension) files")
                : localized("Video edits can't be written to .\(pathExtension) files - try \(alternatives.map { ".\($0)" }.joined(separator: ", "))")

        case let .trimOutOfRange(inPoint, outPoint, duration):
            localized("Trim range \(Self.seconds(inPoint))-\(Self.seconds(outPoint))s is outside the file's \(Self.seconds(duration))s duration")

        case let .exportUnavailable(url):
            localized("Unable to prepare an export for \(url.lastPathComponent)")

        case let .exportFailed(url, underlying):
            if let underlying {
                localized("Failed to render \(url.lastPathComponent): \(underlying.messageDetail)")
            } else {
                localized("Failed to render \(url.lastPathComponent)")
            }

        case .cancelled:
            localized("The render was cancelled")

        case let .tracksLost(url, missing):
            localized("Rendering \(url.lastPathComponent) would have dropped its \(EssentialTrack.localizedNames(missing)) - the file was left unchanged")

        case let .tracksLostBySave(url, missing):
            localized("Saving \(url.lastPathComponent) removed its \(EssentialTrack.localizedNames(missing))")

        case let .orientationNotWritten(url):
            localized("Rendering \(url.lastPathComponent) did not keep its rotation or flip - the file was left unchanged")

        case let .timecodeNotWritten(url, _):
            localized("The start timecode of \(url.lastPathComponent) could not be written, so the file was left unchanged")

        case let .cannotReencode(url):
            localized("\(url.lastPathComponent) is ProRes RAW, which can't be re-encoded with adjustments")

        case let .multipleAudioTracks(url):
            localized("\(url.lastPathComponent) has more than one audio track, which re-encoding with adjustments would mix into one")
        }
    }

    private static func seconds(_ value: TimeInterval) -> String {
        value.formatted(.number.precision(.fractionLength(0 ... 3)))
    }
}
