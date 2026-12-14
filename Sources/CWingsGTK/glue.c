#ifdef __linux__
#include "CWingsGTK.h"
#include <glib-unix.h>
#include <sys/eventfd.h>

// libdispatch's hooks for CoreFoundation's run loop (exported, declared in its private headers).
extern int _dispatch_get_main_queue_handle_4CF(void);
extern void _dispatch_main_queue_callback_4CF(void *msg);

static gboolean wings_drain_main_queue(gint fd, GIOCondition condition, gpointer data) {
    eventfd_t value;
    (void)eventfd_read(fd, &value); // reset the signal; non-blocking
    _dispatch_main_queue_callback_4CF(NULL);
    return G_SOURCE_CONTINUE;
}

void wings_gtk_attach_main_queue(void) {
    int fd = _dispatch_get_main_queue_handle_4CF();
    g_unix_fd_add(fd, G_IO_IN, wings_drain_main_queue, NULL);
    // Work queued before the loop started.
    g_idle_add_once((GSourceOnceFunc)_dispatch_main_queue_callback_4CF, NULL);
}

gulong wings_signal_connect(gpointer instance, const char *signal, GCallback handler, gpointer data) {
    return g_signal_connect(instance, signal, handler, data);
}
#endif
