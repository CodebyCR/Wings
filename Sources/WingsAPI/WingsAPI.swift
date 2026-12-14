//
//  WingsAPI
//
//  Describe an app's commands once, as a protocol in a module shared by host and Swift frontend:
//
//      @WingsAPI
//      public protocol CounterAPI: Sendable {
//          func stats() async throws -> CounterStats
//          func greet(name: String) async throws -> String
//      }
//
//      CounterAPICommands.register(Counter(), on: app.commands)   // host (Wings)
//      let api = CounterAPICommands.Client(Wings.invoker)          // frontend (WingsClient)
//      let stats = try await api.stats()
//
//  JavaScript frontends call the same commands by name: wings.invoke("greet", { name: "Chris" }).
//

@_exported import WingsShared

/// Generates `<Protocol>Commands`: a `WingsCommand` type per method, `register(_:on:)` for the host
/// and a `Client` conforming to the protocol for Swift frontends. Methods must be `async throws`,
/// non-generic and uniquely named; the method name is the command name.
@attached(peer, names: suffixed(Commands))
public macro WingsAPI() = #externalMacro(module: "WingsAPIMacros", type: "WingsAPIMacro")
