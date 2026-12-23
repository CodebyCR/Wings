//
//  CommandContext.swift
//  Wings
//
//  Who is calling: commands and event listeners are shared by all windows, so a handler that has to
//  know its caller ("close this window", "answer only the sender") asks for the current context.
//

/// The call a handler is answering. Set while a command, stream, binary command or event listener runs,
/// also in `@WingsAPI` implementations and in tasks started with `Task { … }` (not `Task.detached`).
///
///     app.commands.register("closeMe") { @MainActor in app.callingWindow?.close() }
public struct CommandContext: Sendable, Equatable {
    /// The context of the running handler; nil outside of one.
    @TaskLocal public static var current: CommandContext?

    /// Label of the window whose page called.
    public let windowLabel: String

    public init(windowLabel: String) {
        self.windowLabel = windowLabel
    }
}
