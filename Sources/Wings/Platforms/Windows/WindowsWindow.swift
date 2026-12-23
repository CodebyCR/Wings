//
//  WindowsWindow.swift
//  Wings
//
//  Windows window: a Win32 window with a WebView2 controller (CWingsWebView2), wired to the shared
//  `WebViewSetup`. Transport is fetch: WebView2's `postMessage` has no reply. `evaluate` results come
//  back through `postMessage`, matched by a token.
//

#if os(Windows)
import CWingsWebView2
import Foundation

@MainActor
final class WindowsWindow: PlatformWindow {
    weak var delegate: (any PlatformWindowDelegate)?
    private unowned let platform: WindowsPlatform
    private let setup: WebViewSetup
    private let options: WindowOptions
    /// Nil once the window is gone.
    private var handle: OpaquePointer?
    /// Pending `evaluate` calls: "s:<string>", "j:<json>" or nil for null/undefined.
    private var evaluations: [Int64: CheckedContinuation<String?, any Error>] = [:]
    private var nextToken: Int64 = 1

    init(platform: WindowsPlatform, options: WindowOptions, setup: WebViewSetup) {
        self.platform = platform
        self.setup = setup
        self.options = options
        let context = Unmanaged.passUnretained(self).toOpaque()
        let callbacks = WingsWinCallbacks(
            context: context,
            load_finished: { context in WindowsWindow.with(context) { $0.delegate?.webViewDidFinishLoad() } },
            page_gone: { context in WindowsWindow.with(context) { $0.delegate?.webViewPageGone() } },
            navigation_starting: { context, url, mainFrame in
                var cancel: Int32 = 1
                WindowsWindow.with(context) { cancel = $0.navigationStarting(url.map { String(cString: $0) } ?? "", mainFrame: mainFrame != 0) ? 1 : 0 }
                return cancel
            },
            new_window: { context, url in
                WindowsWindow.with(context) { $0.newWindow(url.map { String(cString: $0) } ?? "") }
            },
            scheme_request: { context, request in
                WindowsWindow.with(context) { $0.handle(request!) }
            },
            web_message: { context, message in
                WindowsWindow.with(context) { $0.webMessage(message.map { String(cString: $0) } ?? "") }
            },
            activated: { context in WindowsWindow.with(context) { $0.platform.frontWindow = $0 } },
            closed: { context in WindowsWindow.with(context) { $0.didClose() } }
        )
        handle = setup.bridgeScript.withCString { script in
            options.title.withCString { title in
                var windowOptions = WingsWinWindowOptions(
                    title: title, width: Int32(options.width), height: Int32(options.height),
                    resizable: options.resizable ? 1 : 0,
                    min_width: Int32(options.minWidth ?? 0), min_height: Int32(options.minHeight ?? 0),
                    bridge_script: script, developer_tools: setup.developerTools ? 1 : 0,
                    transparent: options.transparent ? 1 : 0
                )
                return wings_win_window_new(&windowOptions, callbacks)
            }
        }
    }

    private static func with(_ context: UnsafeMutableRawPointer?, _ body: @MainActor (WindowsWindow) -> Void) {
        let window = Unmanaged<WindowsWindow>.fromOpaque(context!).takeUnretainedValue()
        MainActor.assumeIsolated { body(window) }
    }

    // MARK: PlatformWindow

    var title: String {
        get {
            guard let handle, let raw = wings_win_window_title(handle) else { return options.title }
            defer { wings_win_free(raw) }
            return String(cString: raw)
        }
        set {
            if let handle { wings_win_window_set_title(handle, newValue) }
        }
    }

    var url: URL? {
        guard let handle, let raw = wings_win_window_url(handle) else { return nil }
        defer { wings_win_free(raw) }
        let text = String(cString: raw)
        return text.isEmpty ? nil : URL(string: text)
    }

    var isKey: Bool { handle.map { wings_win_window_is_active($0) != 0 } ?? false }
    var isFront: Bool { platform.frontWindow === self }

    func load(_ url: URL) {
        if let handle { wings_win_window_navigate(handle, url.absoluteString) }
    }

    func runScript(_ script: String) {
        if let handle { wings_win_window_run_script(handle, script) }
    }

    func evaluate(_ functionBody: String) async throws -> Any? {
        guard handle != nil else { throw JavaScriptError(message: "The window is closed.") }
        let token = nextToken
        nextToken += 1
        let report = { (ok: Bool, value: String) in
            "window.chrome.webview.postMessage(JSON.stringify({ wingsEval: \(token), ok: \(ok), \(value) }))"
        }
        let script = """
            (async () => {
            \(functionBody)
            })().then(
              (value) => \(report(true, "value: value == null ? null : typeof value === 'string' ? 's:' + value : 'j:' + JSON.stringify(value)")),
              (error) => \(report(false, "error: String((error && error.message) || error)"))
            );
            """
        let result: String? = try await withCheckedThrowingContinuation { continuation in
            evaluations[token] = continuation
            runScript(script)
        }
        guard let result else { return nil }
        if result.hasPrefix("s:") { return String(result.dropFirst(2)) }
        return try? JSONSerialization.jsonObject(with: Data(result.dropFirst(2).utf8), options: [.fragmentsAllowed])
    }

    func reload() {
        if let handle { wings_win_window_reload(handle) }
    }

    /// Editor command ("Copy", "Paste", "SelectAll", "Undo" …) in this window's page, run like a key
    /// binding: `document.execCommand("paste")` from a script may not read the clipboard in Chromium.
    func editingCommand(_ command: String) {
        if let handle { wings_win_window_editing_command(handle, command) }
    }

    func focus() {
        platform.frontWindow = self
        if let handle { wings_win_window_focus(handle) }
    }

    func close() {
        if let handle { wings_win_window_close(handle) }
    }

    func minimize() {
        if let handle { wings_win_window_minimize(handle) }
    }

    func chooseFiles(_ dialog: FileDialog) async -> [URL] {
        guard let handle else { return [] }
        return await DialogReply<[URL]>.wait { data in
            wings_win_file_dialog(handle, dialog.nativeMode, dialog.title, dialog.suggestedName, dialog.nativeFilters, fileDialogDone, data)
        }
    }

    func show(_ dialog: MessageDialog) async -> Bool {
        guard let handle else { return false }
        return await DialogReply<Bool>.wait { data in
            wings_win_message_dialog(handle, dialog.title, dialog.message, dialog.nativeStyle, dialog.isQuestion ? 1 : 0, messageDialogDone, data)
        }
    }

    var testInfo: PageTestRunner.WindowInfo {
        var width: Int32 = 0, height: Int32 = 0
        if let handle { wings_win_window_client_size(handle, &width, &height) }
        return PageTestRunner.WindowInfo(
            label: "", title: title, url: url?.absoluteString ?? "",
            width: Double(width), height: Double(height),
            minWidth: options.minWidth ?? 0, minHeight: options.minHeight ?? 0,
            titlebarTransparent: false, titleVisible: true, fullSizeContent: false, opaque: !options.transparent,
            isKey: isKey, isFront: isFront
        )
    }

    // MARK: Callbacks

    /// True cancels the navigation.
    private func navigationStarting(_ raw: String, mainFrame: Bool) -> Bool {
        guard let url = URL(string: raw) else { return true }
        switch setup.navigation.decide(url, isMainFrame: mainFrame) {
        case .allow:
            return false
        case .openExternally:
            delegate?.webViewOpensExternally(url)
            return true
        case .cancel:
            return true
        }
    }

    private func newWindow(_ raw: String) {
        guard let url = URL(string: raw) else { return }
        switch setup.navigation.decide(url, isMainFrame: true) {
        case .allow: delegate?.webViewRequestsWindow(for: url)
        case .openExternally: delegate?.webViewOpensExternally(url)
        case .cancel: break
        }
    }

    private func webMessage(_ message: String) {
        guard let object = try? JSONSerialization.jsonObject(with: Data(message.utf8)) as? [String: Any],
              let token = (object["wingsEval"] as? NSNumber)?.int64Value,
              let continuation = evaluations.removeValue(forKey: token) else { return }
        if (object["ok"] as? Bool) == true {
            continuation.resume(returning: object["value"] as? String)
        } else {
            continuation.resume(throwing: JavaScriptError(message: object["error"] as? String ?? "JavaScript error"))
        }
    }

    private func handle(_ request: OpaquePointer) {
        let method = String(cString: wings_win_request_method(request))
        guard let url = URL(string: String(cString: wings_win_request_url(request))) else {
            Self.respond(request, with: IPCResponse(status: 404, headers: ["Content-Type": "text/plain"], body: Data("Not found".utf8)))
            return
        }
        var headers: [String: String] = [:]
        for line in String(cString: wings_win_request_headers(request)).split(separator: "\n") {
            guard let colon = line.firstIndex(of: ":") else { continue }
            headers[String(line[..<colon])] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        var bytes: UnsafePointer<UInt8>?
        let count = wings_win_request_body(request, &bytes)
        let body = bytes.map { Data(bytes: $0, count: count) } ?? Data()
        let pending = PendingRequest(request)
        let immediate = setup.scheme.handle(IPCRequest(method: method, url: url, headers: headers, body: body)) { response in
            await MainActor.run { Self.respond(pending.request, with: response) }
        }
        if let immediate { Self.respond(request, with: immediate) }
    }

    private static func respond(_ request: OpaquePointer, with response: IPCResponse) {
        let headers = response.headers.map { "\($0.key): \($0.value)\r\n" }.joined()
        response.body.withUnsafeBytes { body in
            wings_win_request_respond(
                request, Int32(response.status), headers,
                body.baseAddress?.assumingMemoryBound(to: UInt8.self), body.count
            )
        }
    }

    private func didClose() {
        guard handle != nil else { return }
        handle = nil
        for continuation in evaluations.values {
            continuation.resume(throwing: JavaScriptError(message: "The window closed."))
        }
        evaluations.removeAll()
        delegate?.windowDidClose()
        platform.windowClosed(self)
    }
}

// The dialogs call back on their own threads. These are top-level functions on purpose: a closure written inside
// a `@MainActor` method inherits its isolation, and Swift 6 traps when it is entered from another thread.
private func fileDialogDone(_ paths: UnsafePointer<CChar>?, _ data: UnsafeMutableRawPointer?) {
    DialogReply<[URL]>.finish(data, dialogURLs(paths))
}

private func messageDialogDone(_ ok: Int32, _ data: UnsafeMutableRawPointer?) {
    DialogReply<Bool>.finish(data, ok != 0)
}

/// A scheme request travelling to its answer; only touched on the main actor.
private struct PendingRequest: @unchecked Sendable {
    let request: OpaquePointer
    init(_ request: OpaquePointer) { self.request = request }
}
#endif
