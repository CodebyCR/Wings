import Foundation
import Testing
@testable import Wings

/// `WingsApp` and `WingsWindow` on a fake platform: window bookkeeping, events, menus and what the
/// webview reports, without AppKit. Each platform only has to move bytes and events.
@MainActor
@Suite("App on a fake platform")
struct WingsAppTests {
    let platform = FakePlatform()
    let app: WingsApp

    init() {
        app = WingsApp(
            frontend: URL(fileURLWithPath: "/nonexistent"), options: WindowOptions(title: "Test"),
            platform: platform, transport: .fetch
        )
    }

    func launch() {
        app.launch()
    }

    @Test func opensTheMainWindowAtLaunchAndPendingOnesAfter() {
        #expect(app.openWindow("early", options: WindowOptions(title: "Early"), path: "/early.html") == nil)
        #expect(app.windows.isEmpty)
        launch()
        #expect(app.windows.map(\.label) == ["main", "early"])
        #expect(platform.windows.map(\.loaded) == [URL(string: "wings://app/"), URL(string: "wings://app/early.html")])
        #expect(app.mainWindow?.title == "Test")
    }

    @Test func webInspectorIsOnByDefaultInDebugBuildsOnly() {
        #if DEBUG
        #expect(WindowOptions(title: "Test").developerTools)
        #else
        #expect(!WindowOptions(title: "Test").developerTools)
        #endif
        #expect(WindowOptions(title: "Test", developerTools: true).developerTools)
        #expect(!WindowOptions(title: "Test", developerTools: false).developerTools)
    }

    @Test func reusesLabelsAndNumbersUnlabelledWindows() throws {
        launch()
        let settings = try #require(app.openWindow("settings", options: WindowOptions(title: "Settings")))
        #expect(app.openWindow("settings", options: WindowOptions(title: "Other")) === settings)
        #expect(platform.windows[1].focused == 1)
        #expect(app.openWindow(options: WindowOptions(title: "A"))?.label == "window-2")
        #expect(app.openWindow(options: WindowOptions(title: "B"))?.label == "window-3")
        #expect(platform.windows.count == 4)
    }

    @Test func handsEachWindowTheSameKeyAndItsOwnEndpoint() throws {
        launch()
        app.openWindow("second", options: WindowOptions(title: "Second", contentSecurityPolicy: nil))
        let (main, second) = (platform.windows[0].setup, platform.windows[1].setup)
        #expect(main.transport == .fetch && main.schemeName == "wings")
        #expect(main.bridgeScript.contains(#"const transport = "fetch";"#))
        #expect(main.ipc.dispatcher.invokeKey == second.ipc.dispatcher.invokeKey)
        #expect(main.ipc !== second.ipc)
        #expect(main.scheme.contentSecurityPolicy == ContentSecurityPolicy.default)
        #expect(second.scheme.contentSecurityPolicy == nil)
        #expect(main.navigation.allowedOrigins == [WingsApp.appOrigin])
    }

    @Test func emitsToAllWindowsOrOne() throws {
        launch()
        app.openWindow("second", options: WindowOptions(title: "Second"))
        app.emit("tick", 1)
        app.window("second")?.emit("only", "you")
        #expect(platform.windows[0].scripts == [#"window.wings?._emit("tick", 1);"#])
        #expect(platform.windows[1].scripts == [#"window.wings?._emit("tick", 1);"#, #"window.wings?._emit("only", "you");"#])
    }

    @Test func reportsPayloadsThatCannotBeEncoded() throws {
        var problems: [String] = []
        app.reportProblem = { problems.append($0) }
        launch()
        app.openWindow("second", options: WindowOptions(title: "Second"))
        app.emit("ratio", Double.nan)
        #expect(problems.count == 1) // once, not per window
        #expect(problems.first?.contains("'ratio'") == true)
        app.window("second")?.emit("limit", Double.infinity)
        #expect(problems.count == 2)
        #expect(platform.windows.allSatisfy { $0.scripts.isEmpty })
    }

    @Test func windowsKeepTheirCapabilitiesAndPassThemOn() throws {
        launch()
        let limited = Capabilities(commands: ["read"], events: [])
        app.openWindow("viewer", options: WindowOptions(title: "Viewer", capabilities: limited))
        #expect(platform.windows[0].setup.ipc.dispatcher.capabilities == .all)
        #expect(platform.windows[1].setup.ipc.dispatcher.capabilities == limited)
        // A link with target="_blank" must not lead out of the limits.
        platform.windows[1].delegate?.webViewRequestsWindow(for: URL(string: "wings://app/")!)
        #expect(platform.windows[2].setup.ipc.dispatcher.capabilities == limited)
    }

    @Test func commandsFindTheWindowThatCalled() async throws {
        app.commands.register("closeMe") { @MainActor [app] in app.callingWindow?.close() == nil }
        launch()
        app.openWindow("second", options: WindowOptions(title: "Second"))
        #expect(app.callingWindow == nil)
        _ = await platform.windows[1].setup.ipc.dispatcher.dispatch(InvokeRequest(
            command: "closeMe", origin: URL(string: "wings://app"), isMainFrame: true,
            invokeKey: platform.windows[1].setup.ipc.dispatcher.invokeKey
        ))
        #expect(app.windows.map(\.label) == ["main"])
    }

    @Test func trayItemsRunAndKeepTheAppOnlyWhileTheIconIsThere() throws {
        var ran = 0
        app.tray = Tray(items: [.action("Run") { ran += 1 }, .separator, .emit("Hello", event: "hello")], keepsAppRunning: true)
        #expect(platform.tray == nil) // waits for the launch
        launch()
        #expect(app.isTrayShown && !platform.quitsWithLastWindow)
        for item in platform.tray?.items ?? [] { if case .action(let run) = item.kind { run() } }
        #expect(ran == 1)
        #expect(platform.windows[0].scripts == [#"window.wings?._emit("hello", null);"#])

        app.mainWindow?.close()
        #expect(platform.quits == 0)
        app.openWindow("main", options: app.options)
        app.tray?.keepsAppRunning = false
        #expect(platform.quitsWithLastWindow && platform.quits == 0)
        app.tray?.keepsAppRunning = true
        app.mainWindow?.close()
        app.tray = nil // nothing left to bring the app back
        #expect(platform.quits == 1 && !app.isTrayShown)
    }

    @Test func withoutATrayOnThePlatformTheAppEndsWithItsWindows() {
        platform.hasTray = false
        app.tray = Tray(items: [], keepsAppRunning: true)
        launch()
        #expect(!app.isTrayShown && platform.quitsWithLastWindow)
        #expect(platform.quits == 0)
    }

    @Test func sendsMenuEventsToTheKeyOrFrontWindow() throws {
        app.menus = [AppMenu("Demo", [.emit("Hello", shortcut: "cmd+shift+h", event: "menu:hello")])]
        launch()
        app.openWindow("second", options: WindowOptions(title: "Second"))
        #expect(platform.installed?.appName == "Test")
        #expect(platform.installed?.menus.map(\.title) == ["Demo"])

        platform.windows[1].isFront = true
        platform.installed?.emit("menu:hello")
        #expect(platform.windows[1].scripts.last == #"window.wings?._emit("menu:hello", null);"#)

        platform.windows[0].isKey = true
        platform.installed?.emit("menu:hello")
        #expect(platform.windows[0].scripts.last == #"window.wings?._emit("menu:hello", null);"#)
    }

    @Test func followsWhatTheWebViewReports() throws {
        var loads = 0
        app.onLoad = { _ in loads += 1 }
        var opened: [URL] = []
        app.openExternally = { opened.append($0) }
        launch()
        let main = platform.windows[0]

        main.delegate?.webViewDidFinishLoad()
        #expect(loads == 1)
        main.delegate?.webViewOpensExternally(URL(string: "https://example.com")!)
        #expect(opened == [URL(string: "https://example.com")!])
        main.delegate?.webViewRequestsWindow(for: URL(string: "wings://app/second.html?x=1")!)
        #expect(platform.windows.last?.loaded == URL(string: "wings://app/second.html?x=1"))
        #expect(app.windows.count == 2)

        platform.windows.last?.delegate?.windowDidClose()
        #expect(app.windows.map(\.label) == ["main"])
    }
}

@MainActor
final class FakePlatform: Platform {
    var windows: [FakeWindow] = []
    var installed: (appName: String, menus: [AppMenu], emit: @MainActor (String) -> Void)?
    func run(onLaunch: @escaping @MainActor () -> Void) { onLaunch() }
    func makeWindow(options: WindowOptions, setup: WebViewSetup) -> any PlatformWindow {
        let window = FakeWindow(title: options.title, setup: setup)
        windows.append(window)
        return window
    }
    func installMenus(appName: String, menus: [AppMenu], emit: @escaping @MainActor (String) -> Void) {
        installed = (appName, menus, emit)
    }
    func openExternally(_ url: URL) {}
    var clipboard: String?
    func clipboardText() async -> String? { clipboard }
    func setClipboardText(_ text: String) { clipboard = text }
    var notifications: [AppNotification] = []
    func showNotification(_ notification: AppNotification, appName: String) async throws -> Bool {
        notifications.append(notification)
        return true
    }
    var hasTray = true
    var tray: Tray?
    func setTray(_ tray: Tray?) -> Bool { self.tray = tray; return hasTray && tray != nil }
    var quitsWithLastWindow = true
    var quits = 0
    func quit() { quits += 1 }
    var bundleName: String? { nil }
    func menuInfo() -> [PageTestRunner.MenuInfo] { [] }
    func performMenuItem(_ path: String) throws {}
}

@MainActor
final class FakeWindow: PlatformWindow {
    weak var delegate: (any PlatformWindowDelegate)?
    var title: String
    let setup: WebViewSetup
    var loaded: URL?
    var scripts: [String] = []
    var focused = 0
    var isKey = false
    var isFront = false

    init(title: String, setup: WebViewSetup) {
        self.title = title
        self.setup = setup
    }

    var url: URL? { loaded }
    func load(_ url: URL) { loaded = url }
    func runScript(_ script: String) { scripts.append(script) }
    func evaluate(_ functionBody: String) async throws -> Any? { nil }
    func reload() {}
    func focus() { focused += 1 }
    func close() { delegate?.windowDidClose() }
    var dialogs: [FileDialog] = []
    var messages: [MessageDialog] = []
    /// What the user picks, and whether they press OK.
    var picks: [URL] = []
    func chooseFiles(_ dialog: FileDialog) async -> [URL] { dialogs.append(dialog); return picks }
    func show(_ dialog: MessageDialog) async -> Bool { messages.append(dialog); return !picks.isEmpty }
    var testInfo: PageTestRunner.WindowInfo {
        PageTestRunner.WindowInfo(
            label: "", title: title, url: "", width: 0, height: 0, minWidth: 0, minHeight: 0,
            titlebarTransparent: false, titleVisible: true, fullSizeContent: false, opaque: true, isKey: isKey, isFront: isFront
        )
    }
}
