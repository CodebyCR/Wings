//
//  NativeDialogs.swift
//  Wings
//
//  What the C layers of Linux and Windows need for dialogs: filters as text and callbacks that resume an
//  async call. (macOS talks to AppKit directly.)
//

#if os(Linux) || os(Windows)
import Foundation

extension FileDialog {
    /// Same numbers in CWingsGTK.h and CWingsWebView2.h.
    var nativeMode: Int32 {
        switch kind {
        case .openFile: 0
        case .openFiles: 1
        case .openFolder: 2
        case .saveFile: 3
        }
    }

    var suggestedName: String? {
        if case .saveFile(let name) = kind { name } else { nil }
    }

    /// One filter per line: `Name\text\text`.
    var nativeFilters: String {
        filters.filter { !$0.extensions.isEmpty }.map { filter in
            ([filter.name] + filter.extensions)
                .map { String($0.map { $0.isNewline || $0 == "\t" ? " " : $0 }) }.joined(separator: "\t")
        }.joined(separator: "\n")
    }
}

extension MessageDialog {
    var nativeStyle: Int32 {
        switch style {
        case .info: 0
        case .warning: 1
        case .error: 2
        }
    }
}

/// Carries a continuation through a C callback, which must come exactly once (on any thread).
final class DialogReply<Value: Sendable>: Sendable {
    private let continuation: CheckedContinuation<Value, Never>

    private init(_ continuation: CheckedContinuation<Value, Never>) {
        self.continuation = continuation
    }

    @MainActor
    static func wait(_ start: @MainActor (UnsafeMutableRawPointer) -> Void) async -> Value {
        await withCheckedContinuation { start(Unmanaged.passRetained(DialogReply($0)).toOpaque()) }
    }

    static func finish(_ data: UnsafeMutableRawPointer?, _ value: Value) {
        Unmanaged<DialogReply<Value>>.fromOpaque(data!).takeRetainedValue().continuation.resume(returning: value)
    }
}

/// Paths from C, one per line (a file name with a line break isn't supported and never matches a real file).
func dialogURLs(_ text: UnsafePointer<CChar>?) -> [URL] {
    text.map { String(cString: $0) }?.split(separator: "\n").map { URL(fileURLWithPath: String($0)) } ?? []
}
#endif
