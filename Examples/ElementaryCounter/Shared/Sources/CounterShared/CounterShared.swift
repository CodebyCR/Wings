//
//  CounterShared
//
//  Command arguments, results and event payloads of the ElementaryCounter example, defined once for
//  host and frontend.
//
//  Embedded Swift has no `Codable` (it needs existentials). Until swift-serialization works there
//  (Swift 6.5, see the board), the types stay plain structs: the host adds `Codable` below, the
//  frontend converts them to and from JavaScript objects (the Wings bridge turns those into JSON).
//  Moving to swift-serialization later only swaps these conformances for `@CommonCodable`.
//

/// Event `counterChanged`, frontend → host, after every click.
public struct CounterChanged: Sendable, Equatable {
    public static let event = "counterChanged"

    public var count: Int

    public init(count: Int) {
        self.count = count
    }
}

/// Result of command `counterStats`, host → frontend.
public struct CounterStats: Sendable, Equatable {
    public static let command = "counterStats"

    /// The last count the host received.
    public var lastCount: Int
    /// How many `counterChanged` events arrived.
    public var changes: Int

    public init(lastCount: Int = 0, changes: Int = 0) {
        self.lastCount = lastCount
        self.changes = changes
    }
}

#if !hasFeature(Embedded)
extension CounterChanged: Codable {}
extension CounterStats: Codable {}
#endif
