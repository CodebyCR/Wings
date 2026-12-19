#include "CWingsSupport.h"
#include <stdio.h>

void wings_stdout_line_buffered(void) {
#ifdef _WIN32
    // The MSVC runtime treats _IOLBF as full buffering: lines would show up late (wings dev, page tests).
    setvbuf(stdout, NULL, _IONBF, 0);
#else
    setvbuf(stdout, NULL, _IOLBF, 0);
#endif
}
void wings_stdout_flush(void) { fflush(stdout); }
