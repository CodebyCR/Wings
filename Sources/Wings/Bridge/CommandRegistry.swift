//
//  CommandRegistry.swift
//  Wings
//
//  Typed commands the frontend can invoke: the Swift side of `wings.invoke(name, args)`.
//  Platform independent, so every host (macOS today, Linux/Windows later) shares it.
//

import Foundation
@_exported import WingsShared

extension CommandRegistry: WingsCommandRegistering {}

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

    typealias RawStreamHandler = @Sendable (Data) async throws(CommandError) -> any StreamCursor

    private let lock = NSLock()
    private var handlers: [String: RawHandler] = [:]
    private var streamHandlers: [String: RawStreamHandler] = [:]
    typealias RawBinaryHandler = @Sendable (Data, BinaryPayload) async throws(CommandError) -> BinaryPayload
    private var binaryHandlers: [String: RawBinaryHandler] = [:]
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

    /// Registers a typed command from a shared module: the command value is the argument,
    /// `Command.Output` the result. `app.commands.register(Greet.self) { greet in … }`
    public func register<Command: WingsCommand & Decodable>(
        _ command: Command.Type,
        _ handler: @escaping @Sendable (Command) async throws -> Command.Output
    ) where Command.Output: Encodable {
        register(Command.name) { (arguments: Command) in try await handler(arguments) }
    }

    /// Convenience for commands without arguments.
    public func register<Output: Encodable & Sendable>(
        _ name: String,
        _ handler: @escaping @Sendable () async throws -> Output
    ) {
        register(name) { (_: NoArguments) in try await handler() }
    }

    /// Registers a stream command: `handler` returns an `AsyncSequence` that the page iterates with
    /// `for await (const value of wings.stream(name, args))`. Each element is encoded to JSON.
    /// Leaving the loop in the page cancels the sequence (its task is cancelled, `onTermination` runs).
    public func registerStream<Arguments: Decodable & Sendable, Sequence: AsyncSequence & Sendable>(
        _ name: String,
        _ handler: @escaping @Sendable (Arguments) async throws -> Sequence
    ) where Sequence.Element: Encodable & Sendable {
        let decoder = decoder
        let raw: RawStreamHandler = { (data: Data) async throws(CommandError) -> any StreamCursor in
            let arguments: Arguments
            do {
                arguments = try decoder.decode(Arguments.self, from: data.isEmpty ? Data("{}".utf8) : data)
            } catch {
                throw .invalidArguments(name, error)
            }
            do {
                return SequenceCursor(try await handler(arguments), name: name)
            } catch let error as CommandError {
                throw error
            } catch {
                throw .failed(name, error)
            }
        }
        lock.withLock { streamHandlers[name] = raw }
    }

    /// Convenience for stream commands without arguments.
    public func registerStream<Sequence: AsyncSequence & Sendable>(
        _ name: String,
        _ handler: @escaping @Sendable () async throws -> Sequence
    ) where Sequence.Element: Encodable & Sendable {
        registerStream(name) { (_: NoArguments) in try await handler() }
    }

    /// Registers a binary command: the page sends raw bytes with
    /// `wings.invokeBinary(name, body, args)` (body: Blob, ArrayBuffer, typed array or string) and gets a
    /// `Blob` back. Small JSON `arguments` travel alongside. No Base64, no JSON around the bytes.
    public func registerBinary<Arguments: Decodable & Sendable>(
        _ name: String,
        _ handler: @escaping @Sendable (Arguments, BinaryPayload) async throws -> BinaryPayload
    ) {
        let decoder = decoder
        let raw: RawBinaryHandler = { (data: Data, body: BinaryPayload) async throws(CommandError) -> BinaryPayload in
            let arguments: Arguments
            do {
                arguments = try decoder.decode(Arguments.self, from: data.isEmpty ? Data("{}".utf8) : data)
            } catch {
                throw .invalidArguments(name, error)
            }
            do {
                return try await handler(arguments, body)
            } catch let error as CommandError {
                throw error
            } catch {
                throw .failed(name, error)
            }
        }
        lock.withLock { binaryHandlers[name] = raw }
    }

    /// Convenience for binary commands without arguments.
    public func registerBinary(
        _ name: String,
        _ handler: @escaping @Sendable (BinaryPayload) async throws -> BinaryPayload
    ) {
        registerBinary(name) { (_: NoArguments, body: BinaryPayload) in try await handler(body) }
    }

    /// Runs binary command `name`.
    func invokeBinary(_ name: String, arguments: Data, body: BinaryPayload) async throws(CommandError) -> BinaryPayload {
        guard let handler = lock.withLock({ binaryHandlers[name] }) else {
            throw CommandError(code: "unknown_command", message: "No binary command named '\(name)' is registered.")
        }
        return try await handler(arguments, body)
    }

    public var binaryCommandNames: [String] {
        lock.withLock { binaryHandlers.keys.sorted() }
    }

    public var commandNames: [String] {
        lock.withLock { handlers.keys.sorted() }
    }

    public var streamNames: [String] {
        lock.withLock { streamHandlers.keys.sorted() }
    }

    /// Starts stream command `name`; the returned cursor yields its elements.
    func openStream(_ name: String, arguments: Data) async throws(CommandError) -> any StreamCursor {
        guard let handler = lock.withLock({ streamHandlers[name] }) else {
            throw CommandError(code: "unknown_command", message: "No stream command named '\(name)' is registered.")
        }
        return try await handler(arguments)
    }

    /// Runs a command with JSON arguments and returns its JSON result.
    public func invoke(_ name: String, arguments: Data) async throws(CommandError) -> Data {
        guard let handler = lock.withLock({ handlers[name] }) else {
            throw .unknownCommand(name)
        }
        return try await handler(arguments)
    }
}
