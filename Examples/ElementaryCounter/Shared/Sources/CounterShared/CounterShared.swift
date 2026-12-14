//
//  CounterShared
//
//  Commands and events of the ElementaryCounter example, defined once for host and frontend. The
//  commands are the protocol `CounterAPI`; `@WingsAPI` generates `CounterAPICommands` with the command
//  types, `register(_:on:)` for the host and a `Client` for the Swift frontend:
//
//      CounterAPICommands.register(CounterService(…), on: app.commands)   // host
//      let api = CounterAPICommands.Client(Wings.invoker)                  // frontend
//      let stats = try await api.counterStats()
//
//  `Codable` is added only outside Embedded Swift, which has none (see the board card about Embedded
//  blockers). The frontend currently builds with the full Wasm SDK, where it is available.
//

import WingsAPI

/// Frontend → host, after every click.
public struct CounterChanged: WingsEvent, Equatable {
    public static let name = "counterChanged"
    public var count: Int

    public init(count: Int) {
        self.count = count
    }
}

/// What the host has seen.
public struct CounterStats: Sendable, Equatable {
    /// The last count the host received.
    public var lastCount: Int
    /// How many `CounterChanged` events arrived since the last reset.
    public var changes: Int

    public init(lastCount: Int = 0, changes: Int = 0) {
        self.lastCount = lastCount
        self.changes = changes
    }
}

/// The commands. The method names are the command names (`wings.invoke("counterStats")` in JavaScript).
@WingsAPI
public protocol CounterAPI: Sendable {
    /// What the host has seen.
    func counterStats() async throws -> CounterStats
    /// Resets the host's stats; fails with `nothing_to_reset` when there is nothing to reset.
    func resetCounter() async throws -> CounterStats
}

/// Host → frontend, after a reset.
public struct CounterReset: WingsEvent, Equatable {
    public static let name = "counterReset"
    public var previousCount: Int

    public init(previousCount: Int) {
        self.previousCount = previousCount
    }
}

#if !hasFeature(Embedded)
extension CounterChanged: Codable {}
extension CounterStats: Codable {}
extension CounterReset: Codable {}
#endif
