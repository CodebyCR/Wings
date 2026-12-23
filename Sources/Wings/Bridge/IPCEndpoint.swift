//
//  IPCEndpoint.swift
//  Wings
//
//  Where every call from the page arrives, whichever transport carried it: a `wings://ipc` request
//  (fetch) or a message from the webview's message handler. Events from the page are answered
//  strictly in the order they arrived (`OrderedLane`); commands, streams and binary calls run in
//  parallel. Platform independent.
//

import Foundation

public final class IPCEndpoint: Sendable {
    public let dispatcher: Dispatcher
    private let events = OrderedLane()

    public init(dispatcher: Dispatcher) {
        self.dispatcher = dispatcher
    }

    /// Starts answering `request`. Call it synchronously, in the order requests arrive.
    public func handle(_ request: IPCRequest, reply: @escaping @Sendable (IPCResponse) async -> Void) {
        let dispatcher = dispatcher
        let page = dispatcher.streams.currentPage // now, not when the task gets to run
        let work: @Sendable () async -> Void = {
            await reply(await BinaryIPC.respond(to: request, dispatcher: dispatcher, page: page))
        }
        if BinaryIPC.isBridgeMessage(request), BinaryIPC.bridgeRequest(request)?.kind == .emit {
            events.append(work)
        } else {
            Task(operation: work)
        }
    }

    /// Starts answering a message from the webview's message handler (transport `.message`): the
    /// body the bridge script posted and the sending frame as the webview reports it. Returns false
    /// (and never calls `reply`) for a malformed body. Call it synchronously, in arrival order.
    public func handleMessage(
        body: Any, origin: URL?, isMainFrame: Bool, reply: @escaping @Sendable (String) async -> Void
    ) -> Bool {
        guard let request = InvokeRequest(body: body, origin: origin, isMainFrame: isMainFrame) else { return false }
        let dispatcher = dispatcher
        let page = dispatcher.streams.currentPage // now, not when the task gets to run
        let work: @Sendable () async -> Void = { await reply(await dispatcher.dispatch(request, page: page)) }
        if request.kind == .emit {
            events.append(work)
        } else {
            Task(operation: work)
        }
        return true
    }
}
