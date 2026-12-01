import Foundation

public enum SyncPacketError: Error, Equatable, Sendable {
    case packetTooLarge, unsupportedVersion
}

/// Transport-neutral, bounded packet for paired-device snapshot delivery.
/// No network, UI selection or credentials are encoded.
public struct SyncPacket: Codable, Equatable, Sendable {
    public static let maximumBytes = 8 * 1024 * 1024
    public let schemaVersion: Int
    public let snapshot: SessionSnapshot

    public init(snapshot: SessionSnapshot) {
        schemaVersion = 1
        self.snapshot = snapshot
    }

    public func encoded() throws -> Data {
        try validate()
        let data = try JSONEncoder().encode(self)
        guard data.count <= Self.maximumBytes else { throw SyncPacketError.packetTooLarge }
        return data
    }

    public static func decode(_ data: Data) throws -> SyncPacket {
        guard data.count <= maximumBytes else { throw SyncPacketError.packetTooLarge }
        let packet = try JSONDecoder().decode(Self.self, from: data)
        try packet.validate()
        return packet
    }

    private func validate() throws {
        guard schemaVersion == 1 else { throw SyncPacketError.unsupportedVersion }
        try snapshot.validate()
    }
}
