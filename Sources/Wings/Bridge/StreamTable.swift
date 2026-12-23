//
//  StreamTable.swift
//  Wings
//
//  Streams from Swift to the page: a stream command returns an `AsyncSequence`, the page iterates
//  it with `for await (const x of wings.stream(name, args))`. Pull based: every `next()` in the page
//  asks Swift for exactly one element, so a slow page never makes Swift buffer. Platform independent.
//

import Foundation

/// One open stream, type erased: hands out encoded elements until the sequence ends.
protocol StreamCursor: Sendable {
    /// The next element as JSON, or nil at the end.
    func next() async throws(CommandError) -> Data?
}

/// Owns the iterator of one sequence. Calls are serialized: a second `next()` while one is
/// running is refused instead of touching the iterator concurrently.
actor SequenceCursor<Sequence: AsyncSequence & Sendable>: StreamCursor where Sequence.Element: Encodable & Sendable {
    private var iterator: Sequence.AsyncIterator?
    private var finished = false
    private let name: String

    init(_ sequence: Sequence, name: String) {
        self.iterator = sequence.makeAsyncIterator()
        self.name = name
    }

    func next() async throws(CommandError) -> Data? {
        if finished { return nil }
        guard var current = iterator else {
            throw CommandError(code: "stream_busy", message: "'\(name)' is already waiting for its next element.")
        }
        iterator = nil
        defer { iterator = current }
        do {
            guard let element = try await current.next(isolation: self) else {
                finished = true
                return nil
            }
            return try JSONEncoder().encode(element)
        } catch let error as CommandError {
            finished = true
            throw error
        } catch is CancellationError {
            finished = true
            throw CommandError(code: "stream_cancelled", message: "'\(name)' was cancelled.")
        } catch {
            finished = true
            throw CommandError(code: "command_failed", message: "'\(name)' failed: \(error.localizedDescription)")
        }
    }
}

/// The open streams of one page. The host cancels all of them when the page goes away.
public actor StreamTable {
    /// Open streams per page; more is almost always a leak in the page.
    public let limit: Int

    private var cursors: [Int: any StreamCursor] = [:]
    /// Which page opened each stream.
    private var pages: [Int: Int] = [:]
    private nonisolated let page = PageCounter()
    private var running: [Int: Task<Data?, any Error>] = [:]
    private var nextID = 1

    public init(limit: Int = 256) {
        self.limit = limit
    }

    public var openCount: Int { cursors.count }

    /// Whether a `next` for stream `id` is currently waiting for its element (for tests).
    func isWaiting(_ id: Int) -> Bool { running[id] != nil }

    /// Number of the page the window shows now. Read it when a request arrives.
    nonisolated var currentPage: Int { page.value }

    /// The page reloaded, navigated or its window closed: closes its streams, but none the next page opens.
    /// Synchronous, so requests that arrive afterwards already count as the next page's.
    nonisolated func pageGone() {
        let next = page.advance()
        Task { await self.cancelStreams(before: next) }
    }

    private func cancelStreams(before page: Int) {
        for (id, owner) in pages where owner < page { cancel(id) }
    }

    /// `page`: the page that asked for the stream; the current one if nil. If it is gone, nobody would
    /// ever close the stream, so it isn't opened.
    func open(_ cursor: any StreamCursor, page: Int? = nil) throws(CommandError) -> Int {
        let owner = page ?? currentPage
        guard owner == currentPage else {
            throw CommandError(code: "stream_cancelled", message: "The page that opened the stream is gone.")
        }
        guard cursors.count < limit else {
            throw CommandError(code: "too_many_streams", message: "More than \(limit) streams are open; close some with break or return().")
        }
        let id = nextID
        nextID += 1
        cursors[id] = cursor
        pages[id] = owner
        return id
    }

    /// The next element of stream `id` as JSON, nil at the end (the stream is then closed).
    func next(_ id: Int) async throws(CommandError) -> Data? {
        guard let cursor = cursors[id] else {
            throw CommandError(code: "unknown_stream", message: "No open stream with id \(id).")
        }
        if running[id] != nil {
            throw CommandError(code: "stream_busy", message: "Stream \(id) is already waiting for its next element.")
        }
        // A task of its own, so `cancel` can interrupt a sequence that is waiting.
        let task = Task<Data?, any Error> { try await cursor.next() }
        running[id] = task
        let result = await task.result
        running[id] = nil
        switch result {
        case .success(let data?):
            return data
        case .success(nil):
            close(id)
            return nil
        case .failure(let error):
            close(id)
            throw error as? CommandError ?? CommandError(code: "command_failed", message: "\(error)")
        }
    }

    /// Closes stream `id`; a waiting `next` ends with `stream_cancelled`. Unknown ids are ignored.
    public func cancel(_ id: Int) {
        running.removeValue(forKey: id)?.cancel()
        close(id)
    }

    private func close(_ id: Int) {
        cursors[id] = nil
        pages[id] = nil
    }

    /// Closes every stream.
    public func cancelAll() {
        for task in running.values { task.cancel() }
        running.removeAll()
        cursors.removeAll()
        pages.removeAll()
    }
}

/// Counts the pages a window has shown.
private final class PageCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var number = 0

    var value: Int { lock.withLock { number } }
    func advance() -> Int { lock.withLock { number += 1; return number } }
}
