import Foundation
import Testing
@testable import Wings

@Suite("Dev mode")
struct DevServerTests {
    let vite = URL(string: "http://localhost:5173")!

    @Test func withoutConfigurationTheBundleLoads() {
        #expect(DevServer.resolve(configured: nil, environment: [:], isDebugBuild: true) == .bundled)
        #expect(DevServer.resolve(configured: nil, environment: ["WINGS_DEV_URL": ""], isDebugBuild: true) == .bundled)
    }

    @Test func usesTheConfiguredOrEnvironmentURL() {
        #expect(DevServer.resolve(configured: vite, environment: [:], isDebugBuild: true) == .devServer(vite))
        let other = URL(string: "https://127.0.0.1:3000/app/")!
        #expect(DevServer.resolve(configured: vite, environment: ["WINGS_DEV_URL": other.absoluteString], isDebugBuild: true)
                == .devServer(other))
    }

    @Test func releaseBuildsNeverUseADevServer() {
        guard case .ignored(let reason) = DevServer.resolve(configured: vite, environment: [:], isDebugBuild: false) else {
            Issue.record("expected .ignored")
            return
        }
        #expect(reason.contains("debug builds"))
        guard case .ignored = DevServer.resolve(
            configured: nil, environment: ["WINGS_DEV_URL": vite.absoluteString], isDebugBuild: false
        ) else {
            Issue.record("expected .ignored for the environment variable too")
            return
        }
    }

    @Test(arguments: ["localhost:5173", "file:///tmp/index.html", "wings://app/", "ws://localhost:5173", "http://", "nonsense"])
    func onlyHTTPURLsAreAccepted(raw: String) {
        guard case .ignored(let reason) = DevServer.resolve(configured: nil, environment: ["WINGS_DEV_URL": raw], isDebugBuild: true) else {
            Issue.record("\(raw) should be ignored")
            return
        }
        #expect(reason.contains("http(s)"))
    }

    @Test func devOriginIsAllowedExactly() async throws {
        let registry = CommandRegistry()
        registry.register("ping") { "pong" }
        let origins: Set<Origin> = [Origin(scheme: "wings", host: "app"), try #require(Origin(vite))]
        let dispatcher = Dispatcher(registry: registry, allowedOrigins: origins, invokeKey: "k")
        let policy = NavigationPolicy(allowedOrigins: origins)

        for allowed in ["http://localhost:5173", "http://localhost:5173/src/main.js", "wings://app"] {
            let request = InvokeRequest(command: "ping", origin: URL(string: allowed), isMainFrame: true, invokeKey: "k")
            #expect(dispatcher.check(request) == nil, "\(allowed)")
            #expect(policy.decide(URL(string: allowed)!, isMainFrame: true) == .allow, "\(allowed)")
        }
        for refused in ["http://localhost:5174", "http://127.0.0.1:5173", "https://localhost:5173", "http://localhost"] {
            let request = InvokeRequest(command: "ping", origin: URL(string: refused), isMainFrame: true, invokeKey: "k")
            #expect(dispatcher.check(request)?.code == "forbidden_origin", "\(refused)")
            #expect(policy.decide(URL(string: refused)!, isMainFrame: true) == .openExternally, "\(refused)")
        }
    }

    @Test func testsRunInDebugConfiguration() {
        #expect(DevServer.isDebugBuild)
    }
}
