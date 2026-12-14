import Foundation
import Testing
@testable import Wings

/// After Tauri's `created_window_navigation_is_scoped`: our origin stays in the window,
/// web links go to the browser, everything else is cancelled.
@Suite("Navigation")
struct NavigationPolicyTests {
    let policy = NavigationPolicy(allowedOrigins: [Origin(scheme: "wings", host: "app")])

    func decide(_ url: String, mainFrame: Bool = true) throws -> NavigationDecision {
        policy.decide(try #require(URL(string: url)), isMainFrame: mainFrame)
    }

    @Test(arguments: ["wings://app/", "wings://app/sub/page.html?x=1#top", "WINGS://APP/index.html"])
    func ownOriginStays(url: String) throws {
        #expect(try decide(url) == .allow)
        #expect(try decide(url, mainFrame: false) == .allow)
    }

    @Test(arguments: [
        "https://example.com/", "http://localhost:5173/", "mailto:someone@example.com", "tel:+491234",
        "https://app/", "HTTPS://EXAMPLE.COM",
    ])
    func webLinksOpenInTheBrowser(url: String) throws {
        #expect(try decide(url) == .openExternally)
    }

    @Test(arguments: [
        "wings://evil/", "wings://app.evil/", "wings://app:1/", "file:///etc/passwd", "javascript:alert(1)",
        "data:text/html,<script>1</script>", "about:blank", "about:srcdoc", "ftp://example.com/", "x-custom://y",
    ])
    func everythingElseIsCancelledInTheMainFrame(url: String) throws {
        #expect(try decide(url) == .cancel)
    }

    @Test func iframesMayBeEmptyButNeverForeign() throws {
        #expect(try decide("about:blank", mainFrame: false) == .allow)
        #expect(try decide("about:srcdoc", mainFrame: false) == .allow)
        for url in ["https://example.com/", "wings://evil/", "data:text/html,hi", "javascript:1", "file:///tmp/x"] {
            #expect(try decide(url, mainFrame: false) == .cancel, "\(url)")
        }
    }

    @Test func defaultContentSecurityPolicyIsStrict() {
        let directives = Dictionary(
            uniqueKeysWithValues: ContentSecurityPolicy.default.split(separator: ";").map { part in
                let words = part.split(separator: " ").map(String.init)
                return (words[0], Set(words.dropFirst()))
            }
        )
        #expect(directives["default-src"] == ["'self'"])
        #expect(directives["script-src"] == ["'self'", "'wasm-unsafe-eval'"]) // no inline, no eval, no remote
        #expect(directives["object-src"] == ["'none'"])
        #expect(directives["frame-src"] == ["'self'"])
        #expect(directives["frame-ancestors"] == ["'self'"])
        #expect(directives["base-uri"] == ["'self'"])
    }
}
