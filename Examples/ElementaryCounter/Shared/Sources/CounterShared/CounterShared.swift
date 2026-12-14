//
//  CounterShared
//
//  Commands and events of the ElementaryCounter example, defined once for host and frontend. The
//  host registers them with `app.commands.register(CounterStatsQuery.self) { … }`, the Swift frontend
//  calls them with `try await Wings.invoke(CounterStatsQuery())`.
//
//  `Codable` is added only outside Embedded Swift, which has none (see the board card about Embedded
//  blockers). The frontend currently builds with the full Wasm SDK, where it is available.
//

import WingsShared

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

/// Asks the host for its `CounterStats`.
public struct CounterStatsQuery: WingsCommand, Equatable {
    public typealias Output = CounterStats
    public static let name = "counterStats"

    public init() {}
}

/// Resets the host's stats; fails with `nothing_to_reset` when there is nothing to reset.
public struct ResetCounter: WingsCommand, Equatable {
    public typealias Output = CounterStats
    public static let name = "resetCounter"

    public init() {}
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
extension CounterStatsQuery: Codable {}
extension ResetCounter: Codable {}
extension CounterReset: Codable {}
#endif
