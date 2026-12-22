// Copyright Ryan Francesconi. All Rights Reserved. Revision History at https://github.com/ryanfrancesconi/spfk-video

import Foundation
import SPFKBase

/// Why ``VideoFormatConverter`` left no output.
public enum VideoConversionError: LocalizedError {
    /// The output is the input, or the file a render of it stands in for.
    case outputReplacesInput(URL)

    /// The output exists and the conflict scheme is `.error`.
    case outputExists(URL)

    /// AVFoundation cannot open the input: Matroska, WebM, Windows Media and MXF are the usual cases.
    case unreadable(URL, underlying: any Error)

    /// The input is copy-protected (FairPlay).
    case protectedContent(URL)

    /// The preset cannot be applied to this input.
    case presetUnavailable(VideoConversionPreset)

    /// The preset does not write this container for this input. `alternatives` are the extensions it does write.
    case unsupportedContainer(VideoConversionContainer, preset: VideoConversionPreset, alternatives: [String])

    case exportFailed(URL, underlying: any Error)

    /// The export completed without audio or video the input had.
    case tracksLost(URL, missing: [String])

    /// The export completed and its start timecode could not be written.
    case timecodeNotWritten(URL, underlying: any Error)

    /// The source carries a frame filter, which Passthrough cannot render.
    case filterNeedsReencode(URL)

    public var errorDescription: String? {
        switch self {
        case let .outputReplacesInput(url):
            localized("Converting \(url.lastPathComponent) would replace it. Choose a different folder or format.")

        case let .outputExists(url):
            localized("\(url.lastPathComponent) already exists.")

        case let .unreadable(url, _):
            localized("This Mac can't open .\(url.pathExtension) videos.")

        case .protectedContent:
            localized("The video is copy-protected.")

        case let .presetUnavailable(preset):
            localized("\(preset.title) can't be used for this video.")

        case let .unsupportedContainer(container, preset, alternatives):
            alternatives.isEmpty
                ? localized("\(preset.title) can't be written to .\(container.pathExtension).")
                : localized("\(preset.title) can't be written to .\(container.pathExtension) - try \(alternatives.map { ".\($0)" }.joined(separator: ", "))")

        case let .exportFailed(_, underlying):
            localized("The video could not be converted: \(underlying.messageDetail)")

        case let .tracksLost(_, missing):
            localized("Converting would have dropped its \(EssentialTrack.localizedNames(missing)).")

        case let .timecodeNotWritten(url, _):
            localized("The start timecode of \(url.lastPathComponent) could not be written, so it was not converted")

        case let .filterNeedsReencode(url):
            localized("Passthrough can't apply the adjustments to \(url.lastPathComponent). Choose a preset that re-encodes.")
        }
    }
}
