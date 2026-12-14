//
//  WingsShared
//
//  The contract between a Wings host and a Swift frontend: a type per command and per event, used
//  on both sides. No dependencies and no Foundation, so it compiles for the host and for
//  WebAssembly (also Embedded Swift).
//
//      struct Greet: WingsCommand, Codable {
//          typealias Output = String
//          static let name = "greet"
//          var name: String
//      }
//
//      app.commands.register(Greet.self) { greet in "Hello \(greet.name)" }   // host (Wings)
//      let text = try await Wings.invoke(Greet(name: "Chris"))               // frontend (WingsClient)
//

/// A command the frontend invokes and the host answers. The value itself is the argument.
public protocol WingsCommand: Sendable {
    /// What the host returns.
    associatedtype Output: Sendable
    /// The name the command is registered under (`wings.invoke(name, …)` in JavaScript).
    static var name: String { get }
}

/// An event the frontend sends to the host (`wings.emit(name, payload)`). The value is the payload.
public protocol WingsEvent: Sendable {
    /// Letters, digits and `-/:_` (the same rule as `EventName` in Wings).
    static var name: String { get }
}

/// Output of commands that return nothing (encoded as `null`).
public struct NoOutput: Sendable, Equatable {
    public init() {}
}

#if !hasFeature(Embedded)  // Embedded Swift has no Codable
/// Something that registers typed commands: Wings' `CommandRegistry` on the host. Lets code generated
/// by `@WingsAPI` in a shared module register an implementation without depending on Wings.
public protocol WingsCommandRegistering {
    func register<Command: WingsCommand & Decodable>(
        _ command: Command.Type,
        _ handler: @escaping @Sendable (Command) async throws -> Command.Output
    ) where Command.Output: Encodable
}

/// Something that calls typed commands on the host: `Wings.invoker` in WingsClient (frontend).
public protocol WingsCommandInvoking: Sendable {
    func invoke<Command: WingsCommand & Encodable>(_ command: Command) async throws -> Command.Output
        where Command.Output: Decodable
}

extension NoOutput: Codable {
    public init(from decoder: any Decoder) throws {
        self.init()
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encodeNil()
    }
}
#endif
