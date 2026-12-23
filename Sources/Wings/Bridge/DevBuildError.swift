//
//  DevBuildError.swift
//  Wings
//
//  Dev mode with a Swift frontend: when `wings dev` can't build it, the window keeps the last page that
//  worked. The CLI leaves the compiler's errors in the frontend folder, and the host shows them over the page.
//

import Foundation

public enum DevBuildError {
    /// Written by `wings dev` below the served folder. In `app/`, because a successful build replaces that
    /// folder and so removes the file. (WingsCLI has a copy of this path; it doesn't depend on Wings.)
    public static let path = "app/.build-error.txt"

    /// The error text in the frontend folder, or nil after a successful build.
    static func read(in frontend: URL) -> String? {
        guard let text = try? String(contentsOf: frontend.appending(path: path), encoding: .utf8) else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// JavaScript that shows `error` over the page, once. A reload removes it. Text only, no markup.
    static func overlayScript(_ error: String) -> String {
        let text = (try? JSONEncoder().encode(error)).map { String(decoding: $0, as: UTF8.self) } ?? "\"\""
        return """
        (() => {
          const id = "wings-build-error";
          const box = document.getElementById(id) ?? document.createElement("pre");
          box.id = id;
          box.textContent = \(text);
          box.style.cssText = "position:fixed;inset:auto 0 0 0;z-index:2147483647;margin:0;padding:16px;max-height:60vh;"
            + "overflow:auto;background:#2b0b0b;color:#ffd7d7;font:12px/1.5 ui-monospace,monospace;white-space:pre-wrap;"
            + "border-top:3px solid #ff5f56;user-select:text;-webkit-user-select:text";
          (document.body ?? document.documentElement).append(box);
        })();
        """
    }
}
