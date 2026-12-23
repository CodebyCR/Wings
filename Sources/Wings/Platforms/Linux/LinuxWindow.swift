//
//  LinuxWindow.swift
//  Wings
//
//  Linux window: a GtkWindow with a WebKitWebView (WebKitGTK 6.0), the bridge script (main frame,
//  document start), the `wings://` scheme and the navigation rules, wired to the shared `WebViewSetup`.
//  Messages use the fetch transport: WebKitGTK's message handler doesn't tell which frame or origin
//  sent a message (board card 81).
//

#if os(Linux)
import CWebKitGTK
import CWingsGTK
import Foundation

@MainActor
final class LinuxWindow: PlatformWindow {
    weak var delegate: (any PlatformWindowDelegate)?
    private unowned let platform: LinuxPlatform
    private let setup: WebViewSetup
    private let options: WindowOptions
    private let window: UnsafeMutablePointer<GtkWidget>
    private let webViewWidget: UnsafeMutablePointer<GtkWidget>
    private var closed = false

    /// Web view → window, for the scheme handler (one per web context, shared by all windows).
    private static var byWebView: [UnsafeMutableRawPointer: LinuxWindow] = [:]

    init(platform: LinuxPlatform, options: WindowOptions, setup: WebViewSetup) {
        self.platform = platform
        self.setup = setup
        self.options = options
        window = gtk_application_window_new(platform.application)
        webViewWidget = webkit_web_view_new()

        let script = webkit_user_script_new(
            setup.bridgeScript, WEBKIT_USER_CONTENT_INJECT_TOP_FRAME, WEBKIT_USER_SCRIPT_INJECT_AT_DOCUMENT_START, nil, nil
        )
        webkit_user_content_manager_add_script(webkit_web_view_get_user_content_manager(webView), script)
        webkit_user_script_unref(script)
        let settings = webkit_web_view_get_settings(webView)
        webkit_settings_set_enable_developer_extras(settings, setup.developerTools ? 1 : 0)
        // Like WKWebView: script-triggered `target="_blank"`/`window.open` reach the navigation policy
        // (own pages → new Wings window, web → browser) instead of being dropped as popups.
        webkit_settings_set_javascript_can_open_windows_automatically(settings, 1)
        if options.transparent {
            var clear = GdkRGBA(red: 0, green: 0, blue: 0, alpha: 0)
            webkit_web_view_set_background_color(webView, &clear)
        }

        gtk_window_set_title(gtkWindow, options.title)
        gtk_window_set_default_size(gtkWindow, Int32(options.width), Int32(options.height))
        gtk_window_set_resizable(gtkWindow, options.resizable ? 1 : 0)
        if options.minWidth != nil || options.minHeight != nil {
            gtk_widget_set_size_request(webViewWidget, Int32(options.minWidth ?? -1), Int32(options.minHeight ?? -1))
        }
        gtk_window_set_child(gtkWindow, webViewWidget)
        gtk_application_window_set_show_menubar(UnsafeMutableRawPointer(window).assumingMemoryBound(to: GtkApplicationWindow.self), 1)

        Self.byWebView[UnsafeMutableRawPointer(webViewWidget)] = self
        connectSignals()
        gtk_window_present(gtkWindow)
    }

    private var gtkWindow: UnsafeMutablePointer<GtkWindow> {
        UnsafeMutableRawPointer(window).assumingMemoryBound(to: GtkWindow.self)
    }

    private var webView: UnsafeMutablePointer<WebKitWebView> {
        UnsafeMutableRawPointer(webViewWidget).assumingMemoryBound(to: WebKitWebView.self)
    }

    // MARK: PlatformWindow

    var title: String {
        get { gtk_window_get_title(gtkWindow).map { String(cString: $0) } ?? "" }
        set { gtk_window_set_title(gtkWindow, newValue) }
    }

    var url: URL? {
        webkit_web_view_get_uri(webView).flatMap { URL(string: String(cString: $0)) }
    }

    var isKey: Bool { gtk_window_is_active(gtkWindow) != 0 }
    var isFront: Bool { platform.frontWindow === self }

    func load(_ url: URL) {
        webkit_web_view_load_uri(webView, url.absoluteString)
    }

    func runScript(_ script: String) {
        webkit_web_view_evaluate_javascript(webView, script, -1, nil, nil, nil, nil, nil)
    }

    func evaluate(_ functionBody: String) async throws -> Any? {
        let result: String? = try await withCheckedThrowingContinuation { continuation in
            let box = Unmanaged.passRetained(ContinuationBox(continuation)).toOpaque()
            webkit_web_view_call_async_javascript_function(webView, functionBody, -1, nil, nil, nil, nil, { source, result, data in
                let box = Unmanaged<ContinuationBox>.fromOpaque(data!).takeRetainedValue()
                var error: UnsafeMutablePointer<GError>?
                let view = UnsafeMutableRawPointer(source!).assumingMemoryBound(to: WebKitWebView.self)
                let value = webkit_web_view_call_async_javascript_function_finish(view, result, &error)
                if let error {
                    let message = error.pointee.message.map { String(cString: $0) } ?? "JavaScript error"
                    g_error_free(error)
                    box.continuation.resume(throwing: JavaScriptError(message: message))
                    return
                }
                box.continuation.resume(returning: LinuxWindow.json(of: value))
                if let value { g_object_unref(UnsafeMutableRawPointer(value)) }
            }, box)
        }
        // Strings come back as strings; anything else as its JSON, decoded.
        guard let result else { return nil }
        if result.hasPrefix("s:") { return String(result.dropFirst(2)) }
        return try? JSONSerialization.jsonObject(with: Data(result.dropFirst(2).utf8), options: [.fragmentsAllowed])
    }

    /// "s:<string>", "j:<json>", or nil for null/undefined.
    private nonisolated static func json(of value: OpaquePointer?) -> String? {
        guard let value, jsc_value_is_undefined(value) == 0, jsc_value_is_null(value) == 0 else { return nil }
        if jsc_value_is_string(value) != 0 {
            let text = jsc_value_to_string(value)
            defer { g_free(text) }
            return "s:" + (text.map { String(cString: $0) } ?? "")
        }
        let json = jsc_value_to_json(value, 0)
        defer { g_free(json) }
        return json.map { "j:" + String(cString: $0) }
    }

    func reload() {
        webkit_web_view_reload(webView)
    }

    func focus() {
        platform.frontWindow = self
        gtk_window_present(gtkWindow)
    }

    func close() {
        gtk_window_close(gtkWindow)
    }

    func minimize() {
        gtk_window_minimize(gtkWindow)
    }

    /// WebKit editing command ("Copy", "Paste", "SelectAll", "Undo" …) in this window's page.
    func editingCommand(_ command: String) {
        webkit_web_view_execute_editing_command(webView, command)
    }

    func chooseFiles(_ dialog: FileDialog) async -> [URL] {
        await DialogReply<[URL]>.wait { data in
            wings_gtk_file_dialog(gtkWindow, dialog.nativeMode, dialog.title, dialog.suggestedName, dialog.nativeFilters, { paths, data in
                DialogReply<[URL]>.finish(data, dialogURLs(paths))
            }, data)
        }
    }

    func show(_ dialog: MessageDialog) async -> Bool {
        await DialogReply<Bool>.wait { data in
            wings_gtk_message_dialog(gtkWindow, dialog.title, dialog.message, dialog.isQuestion ? 1 : 0, { ok, data in
                DialogReply<Bool>.finish(data, ok != 0)
            }, data)
        }
    }

    var testInfo: PageTestRunner.WindowInfo {
        PageTestRunner.WindowInfo(
            label: "", title: title, url: url?.absoluteString ?? "",
            width: Double(gtk_widget_get_width(webViewWidget)), height: Double(gtk_widget_get_height(webViewWidget)),
            minWidth: options.minWidth ?? 0, minHeight: options.minHeight ?? 0,
            titlebarTransparent: false, titleVisible: true, fullSizeContent: false, opaque: !options.transparent,
            isKey: isKey, isFront: isFront
        )
    }

    // MARK: Signals

    private func connectSignals() {
        let me = Unmanaged.passUnretained(self).toOpaque()

        typealias LoadChanged = @convention(c) (UnsafeMutableRawPointer?, UInt32, UnsafeMutableRawPointer?) -> Void
        let loadChanged: LoadChanged = { _, event, data in
            let window = Unmanaged<LinuxWindow>.fromOpaque(data!).takeUnretainedValue()
            MainActor.assumeIsolated {
                switch event {
                case WEBKIT_LOAD_COMMITTED.rawValue: window.delegate?.webViewPageGone()
                case WEBKIT_LOAD_FINISHED.rawValue: window.delegate?.webViewDidFinishLoad()
                default: break
                }
            }
        }
        wings_signal_connect(webViewWidget, "load-changed", unsafeBitCast(loadChanged, to: GCallback.self), me)

        typealias Terminated = @convention(c) (UnsafeMutableRawPointer?, UInt32, UnsafeMutableRawPointer?) -> Void
        let terminated: Terminated = { _, _, data in
            let window = Unmanaged<LinuxWindow>.fromOpaque(data!).takeUnretainedValue()
            MainActor.assumeIsolated { window.delegate?.webViewPageGone() }
        }
        wings_signal_connect(webViewWidget, "web-process-terminated", unsafeBitCast(terminated, to: GCallback.self), me)

        typealias DecidePolicy = @convention(c) (UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, UInt32, UnsafeMutableRawPointer?) -> Int32
        let decidePolicy: DecidePolicy = { _, decision, type, data in
            let window = Unmanaged<LinuxWindow>.fromOpaque(data!).takeUnretainedValue()
            return MainActor.assumeIsolated { window.decide(decision!, type: type) ? 1 : 0 }
        }
        wings_signal_connect(webViewWidget, "decide-policy", unsafeBitCast(decidePolicy, to: GCallback.self), me)

        typealias CloseRequest = @convention(c) (UnsafeMutableRawPointer?, UnsafeMutableRawPointer?) -> Int32
        let closeRequest: CloseRequest = { _, data in
            let window = Unmanaged<LinuxWindow>.fromOpaque(data!).takeUnretainedValue()
            MainActor.assumeIsolated { window.didClose() }
            return 0 // let GTK close it
        }
        wings_signal_connect(window, "close-request", unsafeBitCast(closeRequest, to: GCallback.self), me)
    }

    /// `decide-policy`: true when handled here.
    private func decide(_ decision: UnsafeMutableRawPointer, type: UInt32) -> Bool {
        guard type == WEBKIT_POLICY_DECISION_TYPE_NAVIGATION_ACTION.rawValue
                || type == WEBKIT_POLICY_DECISION_TYPE_NEW_WINDOW_ACTION.rawValue else { return false }
        let policyDecision = decision.assumingMemoryBound(to: WebKitPolicyDecision.self)
        let navigation = OpaquePointer(decision)
        guard let action = webkit_navigation_policy_decision_get_navigation_action(navigation),
              let request = webkit_navigation_action_get_request(action),
              let raw = webkit_uri_request_get_uri(request),
              let url = URL(string: String(cString: raw)) else {
            webkit_policy_decision_ignore(policyDecision)
            return true
        }
        let newWindow = type == WEBKIT_POLICY_DECISION_TYPE_NEW_WINDOW_ACTION.rawValue
        // WebKitGTK doesn't say which frame navigates; frames that leave the app's origins are stopped
        // by the CSP (frame-src) and the scheme handler's 404 for foreign hosts.
        switch setup.navigation.decide(url, isMainFrame: true) {
        case .allow:
            if newWindow {
                webkit_policy_decision_ignore(policyDecision)
                delegate?.webViewRequestsWindow(for: url)
            } else {
                webkit_policy_decision_use(policyDecision)
            }
        case .openExternally:
            webkit_policy_decision_ignore(policyDecision)
            delegate?.webViewOpensExternally(url)
        case .cancel:
            webkit_policy_decision_ignore(policyDecision)
        }
        return true
    }

    private func didClose() {
        guard !closed else { return }
        closed = true
        webkit_web_view_stop_loading(webView)
        Self.byWebView[UnsafeMutableRawPointer(webViewWidget)] = nil
        delegate?.windowDidClose()
        platform.windowClosed(self)
    }

    // MARK: wings:// scheme

    static func handleSchemeRequest(_ request: OpaquePointer?) {
        guard let request else { return }
        guard let view = webkit_uri_scheme_request_get_web_view(request),
              let window = byWebView[UnsafeMutableRawPointer(view)],
              let raw = webkit_uri_scheme_request_get_uri(request),
              let url = URL(string: String(cString: raw)) else {
            finish(request, with: IPCResponse(status: 404, headers: ["Content-Type": "text/plain"], body: Data("Not found".utf8)))
            return
        }
        let method = webkit_uri_scheme_request_get_http_method(request).map { String(cString: $0) } ?? "GET"
        let ipcRequest = IPCRequest(
            method: method, url: url, headers: headers(of: request), body: body(of: request)
        )
        g_object_ref(UnsafeMutableRawPointer(request))
        let pending = PendingRequest(request)
        let immediate = window.setup.scheme.handle(ipcRequest) { response in
            await MainActor.run {
                finish(pending.request, with: response)
                g_object_unref(UnsafeMutableRawPointer(pending.request))
            }
        }
        if let immediate {
            finish(request, with: immediate)
            g_object_unref(UnsafeMutableRawPointer(request))
        }
    }

    private static func headers(of request: OpaquePointer) -> [String: String] {
        guard let soupHeaders = webkit_uri_scheme_request_get_http_headers(request) else { return [:] }
        let collected = HeaderBox()
        let box = Unmanaged.passUnretained(collected).toOpaque()
        soup_message_headers_foreach(soupHeaders, { name, value, data in
            guard let name, let value else { return }
            Unmanaged<HeaderBox>.fromOpaque(data!).takeUnretainedValue().values[String(cString: name)] = String(cString: value)
        }, box)
        return collected.values
    }

    private static func body(of request: OpaquePointer) -> Data {
        guard let stream = webkit_uri_scheme_request_get_http_body(request) else { return Data() }
        defer { g_object_unref(UnsafeMutableRawPointer(stream)) }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            var read: gsize = 0
            let ok = buffer.withUnsafeMutableBytes {
                g_input_stream_read_all(stream, $0.baseAddress, gsize($0.count), &read, nil, nil)
            }
            if read > 0 { data.append(buffer, count: Int(read)) }
            if ok == 0 || read < buffer.count { break }
        }
        return data
    }

    private static func finish(_ request: OpaquePointer, with response: IPCResponse) {
        let bytes = response.body.withUnsafeBytes { g_bytes_new($0.baseAddress, gsize($0.count)) }
        let stream = g_memory_input_stream_new_from_bytes(bytes)
        let schemeResponse = webkit_uri_scheme_response_new(stream, gint64(response.body.count))
        webkit_uri_scheme_response_set_status(schemeResponse, UInt32(response.status), nil)
        if let type = response.headers.first(where: { $0.key.lowercased() == "content-type" })?.value {
            webkit_uri_scheme_response_set_content_type(schemeResponse, type)
        }
        let soupHeaders = soup_message_headers_new(SOUP_MESSAGE_HEADERS_RESPONSE)
        for (name, value) in response.headers {
            soup_message_headers_append(soupHeaders, name, value)
        }
        webkit_uri_scheme_response_set_http_headers(schemeResponse, soupHeaders) // takes ownership
        webkit_uri_scheme_request_finish_with_response(request, schemeResponse)
        g_object_unref(UnsafeMutableRawPointer(schemeResponse))
        g_object_unref(UnsafeMutableRawPointer(stream))
        g_bytes_unref(bytes)
    }
}

private final class ContinuationBox {
    let continuation: CheckedContinuation<String?, any Error>
    init(_ continuation: CheckedContinuation<String?, any Error>) { self.continuation = continuation }
}

private final class HeaderBox {
    var values: [String: String] = [:]
}

/// A scheme request travelling to its answer; only touched on the main actor.
private struct PendingRequest: @unchecked Sendable {
    let request: OpaquePointer
    init(_ request: OpaquePointer) { self.request = request }
}
#endif
