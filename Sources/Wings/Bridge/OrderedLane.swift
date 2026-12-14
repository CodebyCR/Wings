//
//  OrderedLane.swift
//  Wings
//
//  Runs async work strictly one after another, in the order it was appended. The host appends
//  synchronously when a message arrives, so events from the page reach Swift listeners in the order
//  the page sent them (each message would otherwise get its own concurrent task). Commands don't use
//  it: they may run in parallel. Platform independent.
//

import Foundation

public final class OrderedLane: @unchecked Sendable {
    private let lock = NSLock()
    private var last: Task<Void, Never>?

    public init() {}

    /// Starts `work` once everything appended earlier has finished. Call it synchronously, in
    /// arrival order; the returned task completes when `work` has run.
    @discardableResult
    public func append(_ work: @escaping @Sendable () async -> Void) -> Task<Void, Never> {
        lock.withLock {
            let previous = last
            let task = Task {
                await previous?.value
                await work()
            }
            last = task
            return task
        }
    }
}
