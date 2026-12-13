//
//  CommandRegistry.swift
//  Wings
//
//  Typed commands the frontend can invoke: the Swift side of `wings.invoke(name, args)`.
//  Platform independent, so every host (macOS today, Linux/Windows later) shares it.
//

import Foundation

/// Arguments for commands that take none (`wings.invoke("name")`).
public struct NoArguments: Codable, Sendable {
    public init() {}
}

/// An error the frontend receives as a rejected promise (`{ code, message }`).
public struct CommandError: Error, Codable, Sendable, Equatable {
    public var code: String
    public var message: String

    public init(code: String, message: String) {
        self.code = code
        self.message = message
    }

    static func unknownCommand(_ name: String) -> CommandError {
        CommandError(code: "unknown_command", message: "No command named '\(name)' is registered.")
    }

    static func invalidArguments(_ name: String, _ error: Error) -> CommandError {
        CommandError(code: "invalid_arguments", message: "Arguments for '\(name)' could not be decoded: \(error)")
    }

    static func failed(_ name: String, _ error: Error) -> CommandError {
        CommandError(code: "command_failed", message: "'\(name)' failed: \(error.localizedDescription)")
    }
}

/// Holds the commands of an app. Only registered commands are reachable from JavaScript;
/// there is no generic "call any Swift" path.
public final class CommandRegistry: @unchecked Sendable {
    public typealias RawHandler = @Sendable (Data) async throws(CommandError) -> Data

    private let lock = NSLock()
    private var handlers: [String: RawHandler] = [:]
    private let decoder = JSONDecoder()
    private let encoder = JSONEncoder()

    public init() {}

    /// Registers `name`. Arguments are decoded from the JSON the frontend passes,
    /// the result is encoded back to JSON. Registering a name again replaces the handler.
    public func register<Arguments: Decodable & Sendable, Output: Encodable & Sendable>(
        _ name: String,
        _ handler: @escaping @Sendable (Arguments) async throws -> Output
    ) {
        let decoder = decoder
        let encoder = encoder
        let raw: RawHandler = { (data: Data) async throws(CommandError) -> Data in
            let arguments: Arguments
            do {
                arguments = try decoder.decode(Arguments.self, from: data.isEmpty ? Data("{}".utf8) : data)
            } catch {
                throw .invalidArguments(name, error)
            }
            do {
                return try encoder.encode(try await handler(arguments))
            } catch let error as CommandError {
                throw error
            } catch {
                throw .failed(name, error)
            }
        }
        lock.withLock { handlers[name] = raw }
    }

    /// Convenience for commands without arguments.
    public func register<Output: Encodable & Sendable>(
        _ name: String,
        _ handler: @escaping @Sendable () async throws -> Output
    ) {
        register(name) { (_: NoArguments) in try await handler() }
    }

    public var commandNames: [String] {
        lock.withLock { handlers.keys.sorted() }
    }

    /// Runs a command with JSON arguments and returns its JSON result.
    public func invoke(_ name: String, arguments: Data) async throws(CommandError) -> Data {
        guard let handler = lock.withLock({ handlers[name] }) else {
            throw .unknownCommand(name)
        }
        return try await handler(arguments)
    }
}
