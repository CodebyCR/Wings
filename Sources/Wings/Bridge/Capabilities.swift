//
//  Capabilities.swift
//  Wings
//
//  What one window's page may call: an allowlist of commands and events, checked by the `Dispatcher`
//  (and `BinaryIPC`) after origin and key, before anything is looked up. Platform independent.
//

/// The commands and events a window's page may use (`WindowOptions.capabilities`).
///
/// ```swift
/// WindowOptions(title: "Viewer", capabilities: Capabilities(commands: ["loadDocument"], events: []))
/// ```
/// Limits what the page can ask of Swift. Not a wall between windows: their pages share one origin, so
/// they still share web storage and can message each other (`BroadcastChannel`).
public struct Capabilities: Sendable, Equatable {
    /// Names for `wings.invoke`, `wings.stream` and `wings.invokeBinary`; nil allows every command.
    public var commands: Set<String>?
    /// Event names the page may send with `wings.emit`; nil allows every event. Listening is always allowed.
    public var events: Set<String>?

    public init(commands: Set<String>? = nil, events: Set<String>? = nil) {
        self.commands = commands
        self.events = events
    }

    /// Everything the app registered (the default).
    public static let all = Capabilities()
    /// No commands, no events to Swift.
    public static let none = Capabilities(commands: [], events: [])

    /// Why command or stream `name` is refused. The same answer whether or not the command exists.
    func refusal(command name: String) -> CommandError? {
        if commands?.contains(name) ?? true { return nil }
        return CommandError(code: "forbidden_command", message: "This window may not call '\(name)'.")
    }

    func refusal(event name: String) -> CommandError? {
        if events?.contains(name) ?? true { return nil }
        return CommandError(code: "forbidden_event", message: "This window may not send the event '\(name)'.")
    }

    /// These capabilities plus `names`.
    func allowing(commands names: Set<String>) -> Capabilities {
        Capabilities(commands: commands?.union(names), events: events)
    }
}
