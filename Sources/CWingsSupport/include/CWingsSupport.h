// C helpers for Wings. Swift 6 refuses to read Glibc's `stdout` (a mutable C global) from Swift
// code, so the two stdio calls Wings needs live here, for every platform alike.
#pragma once

/// Makes `stdout` line-buffered: tools reading a pipe (`wings dev`) see each line right away.
void wings_stdout_line_buffered(void);
/// Flushes `stdout`.
void wings_stdout_flush(void);
