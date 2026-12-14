// Fixture for wings-typegen: a shared module with the shapes the generator has to handle.
// Not compiled; read by Scripts/check-types.sh and WingsTypeGenTests.

import WingsAPI

public enum Priority: String, Codable, Sendable {
    case low, normal
    case high = "urgent"
}

public enum Level: Int, Codable, Sendable {
    case one = 1, two = 2
}

public struct Note: Codable, Sendable {
    public var id: Int
    public var text: String
    public var tags: [String]
    public var priority: Priority
    public var due: Date?
    public var attachments: [String: Data]
    public var level: Level
    public var computed: Int { id * 2 }
    public static let maxLength = 500
    public let kind = "note"
}

public struct Renamed: Codable, Sendable {
    public var internalName: String
    public var skipped: Bool = false

    enum CodingKeys: String, CodingKey {
        case internalName = "public_name"
    }
}

public struct NoteSaved: WingsEvent, Codable {
    public static let name = "notes/saved"
    public var note: Note
}

@WingsAPI
public protocol NotesAPI: Sendable {
    func add(_ text: String, priority: Priority, due: Date?) async throws -> Note
    func list(tags: [String]) async throws -> [Note]
    func find(id: Int) async throws -> Note?
    func rename(_ renamed: Renamed) async throws -> Renamed
    func clear() async throws
}
