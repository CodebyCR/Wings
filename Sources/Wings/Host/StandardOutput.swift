//
//  StandardOutput.swift
//  Wings
//
//  Line buffering and flushing for the C `stdout` that `print` writes to (see CWingsSupport).
//

import CWingsSupport

public enum StandardOutput {
    /// One line at a time, so tools reading a pipe (`wings dev`) see messages right away and in order.
    public static func makeLineBuffered() {
        wings_stdout_line_buffered()
    }

    public static func flush() {
        wings_stdout_flush()
    }
}
