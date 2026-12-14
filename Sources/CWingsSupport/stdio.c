#include "CWingsSupport.h"
#include <stdio.h>

void wings_stdout_line_buffered(void) { setvbuf(stdout, NULL, _IOLBF, 0); }
void wings_stdout_flush(void) { fflush(stdout); }
