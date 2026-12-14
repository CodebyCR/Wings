// C glue for the Linux host where Swift can't reach: libdispatch's main queue inside the GLib loop,
// and GObject calls that are macros or variadic. Empty on other platforms.
#pragma once
#ifdef __linux__
#include <gtk/gtk.h>
#include <webkit/webkit.h>

/// Runs Swift's main queue (and so `@MainActor` work) from the GLib main loop: libdispatch signals
/// pending work on an eventfd, which becomes a GLib source.
void wings_gtk_attach_main_queue(void);

/// `g_signal_connect` (a macro in C).
gulong wings_signal_connect(gpointer instance, const char *signal, GCallback handler, gpointer data);
#endif
