// Copyright Ryan Francesconi. All Rights Reserved. Revision History at https://github.com/ryanfrancesconi/spfk-video

import AVFoundation
import Foundation
import SPFKBase

/// When, where and on what a video was captured, read from its QuickTime metadata.
///
/// Holds the time zone offset and altitude that the persisted ``QuickTimeUserData`` has no room for.
public struct VideoCaptureMetadata: Sendable, Equatable {
    public var creationDate: Date?

    /// Seconds east of UTC, or `nil` when the file's date states no offset.
    public var creationTimeZoneOffset: Int?

    /// Decimal degrees.
    public var latitude: Double?
    public var longitude: Double?

    /// Meters, negative below sea level.
    public var altitude: Double?

    public var make: String?
    public var model: String?
    public var software: String?

    public init(
        creationDate: Date? = nil,
        creationTimeZoneOffset: Int? = nil,
        latitude: Double? = nil,
        longitude: Double? = nil,
        altitude: Double? = nil,
        make: String? = nil,
        model: String? = nil,
        software: String? = nil
    ) {
        self.creationDate = creationDate
        self.creationTimeZoneOffset = creationTimeZoneOffset
        self.latitude = latitude
        self.longitude = longitude
        self.altitude = altitude
        self.make = make
        self.model = model
        self.software = software
    }
}

// MARK: - Reading

extension VideoCaptureMetadata {
    /// `nil` when the file carries none of these fields, or AVFoundation cannot open it.
    public static func read(from url: URL) async -> VideoCaptureMetadata? {
        let asset = AVURLAsset(url: url)
        guard await asset.canOpen() else { return nil }

        return await read(asset: asset, url: url)
    }

    /// Tries both QuickTime metadata keyspaces.
    ///
    /// A recent iPhone recording (iOS 26.5) stores this data under the modern `mdta` keyspace
    /// (`.quickTimeMetadata`) and none under the legacy `udta` keyspace (`.quickTimeUserData`).
    /// Older devices/software may still only populate the legacy keyspace, so it fills in only the
    /// fields still `nil`.
    static func read(asset: AVAsset, url: URL) async -> VideoCaptureMetadata? {
        var metadata = VideoCaptureMetadata()

        do {
            for item in try await asset.loadMetadata(for: .quickTimeMetadata) {
                switch item.identifier {
                case .quickTimeMetadataMake:
                    metadata.make = try await item.load(.stringValue)
                case .quickTimeMetadataModel:
                    metadata.model = try await item.load(.stringValue)
                case .quickTimeMetadataSoftware:
                    metadata.software = try await item.load(.stringValue)
                case .quickTimeMetadataCreationDate:
                    try await metadata.setCreationDate(from: item)
                case .quickTimeMetadataLocationISO6709:
                    try await metadata.setLocation(from: item)
                default:
                    continue
                }
            }
        } catch {
            Log.error("Failed to read QuickTime mdta metadata for \(url.lastPathComponent)", error)
        }

        do {
            for item in try await asset.loadMetadata(for: .quickTimeUserData) {
                switch item.identifier {
                case .quickTimeUserDataMake:
                    if metadata.make == nil { metadata.make = try await item.load(.stringValue) }
                case .quickTimeUserDataModel:
                    if metadata.model == nil { metadata.model = try await item.load(.stringValue) }
                case .quickTimeUserDataSoftware:
                    if metadata.software == nil { metadata.software = try await item.load(.stringValue) }
                case .quickTimeUserDataCreationDate:
                    if metadata.creationDate == nil { try await metadata.setCreationDate(from: item) }
                case .quickTimeUserDataLocationISO6709:
                    if metadata.latitude == nil { try await metadata.setLocation(from: item) }
                default:
                    continue
                }
            }
        } catch {
            Log.error("Failed to read QuickTime udta user data for \(url.lastPathComponent)", error)
        }

        return metadata == VideoCaptureMetadata() ? nil : metadata
    }

    /// `dateValue` has already resolved the offset away, so it is only the fallback.
    private mutating func setCreationDate(from item: AVMetadataItem) async throws {
        if let string = try await item.load(.stringValue), let parsed = Self.parseCreationDate(string) {
            creationDate = parsed.date
            creationTimeZoneOffset = parsed.offset
        } else {
            creationDate = try await item.load(.dateValue)
            creationTimeZoneOffset = nil
        }
    }

    private mutating func setLocation(from item: AVMetadataItem) async throws {
        guard let string = try await item.load(.stringValue) else { return }
        (latitude, longitude, altitude) = Self.parseISO6709(string)
    }
}

// MARK: - Parsing

extension VideoCaptureMetadata {
    /// Parses `2026-08-02T12:00:00-0700`, with or without a colon in the offset, into the instant and
    /// its offset in seconds. `nil` for a string that states no offset, whose instant is unknown.
    static func parseCreationDate(_ string: String) -> (date: Date, offset: Int)? {
        let pattern = /(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2}):(\d{2})(\.\d+)?(?:Z|([+-])(\d{2}):?(\d{2}))/

        guard let match = string.wholeMatch(of: pattern)?.output else { return nil }

        var offset = 0

        if let sign = match.8, let hours = match.9.flatMap({ Int($0) }), let minutes = match.10.flatMap({ Int($0) }) {
            offset = (hours * 3600 + minutes * 60) * (sign == "-" ? -1 : 1)
        }

        let components = DateComponents(
            calendar: Calendar(identifier: .gregorian),
            timeZone: TimeZone(secondsFromGMT: offset),
            year: Int(match.1),
            month: Int(match.2),
            day: Int(match.3),
            hour: Int(match.4),
            minute: Int(match.5),
            second: Int(match.6)
        )

        guard components.timeZone != nil, components.isValidDate, let date = components.date else { return nil }

        let fraction = match.7.flatMap { Double("0\($0)") } ?? 0
        return (date.addingTimeInterval(fraction), offset)
    }

    /// Parses an ISO 6709 location string (e.g. "+37.3349-122.0090+000.000/") into decimal-degree
    /// latitude and longitude, and the altitude in meters when the string has one.
    static func parseISO6709(_ string: String) -> (latitude: Double?, longitude: Double?, altitude: Double?) {
        let pattern = /([+-]\d+(?:\.\d+)?)([+-]\d+(?:\.\d+)?)([+-]\d+(?:\.\d+)?)?/

        guard let match = string.prefixMatch(of: pattern)?.output,
              let latitude = Double(match.1),
              let longitude = Double(match.2)
        else {
            return (nil, nil, nil)
        }

        return (latitude, longitude, match.3.flatMap { Double($0) })
    }
}
