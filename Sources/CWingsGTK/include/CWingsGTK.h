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

/// File dialog (GtkFileDialog). `mode`: 0 open one file, 1 several, 2 a folder, 3 save. `filters`: one per
/// line, "Name\text\text". `done` gets the paths, one per line, or NULL if cancelled; called exactly once.
void wings_gtk_file_dialog(GtkWindow *parent, int mode, const char *title, const char *name, const char *filters,
                           void (*done)(const char *paths, void *data), void *data);
/// Message (GtkAlertDialog) with OK, and Cancel if `question`. `done` gets 1 for OK; called exactly once.
void wings_gtk_message_dialog(GtkWindow *parent, const char *title, const char *message, int question,
                              void (*done)(int ok, void *data), void *data);
/// `done` gets the clipboard's text or NULL; called exactly once.
void wings_gtk_clipboard_read(void (*done)(const char *text, void *data), void *data);
void wings_gtk_clipboard_write(const char *text);
/// Desktop notification over D-Bus (org.freedesktop.Notifications). `done` gets 0 if there is no such service;
/// called exactly once.
void wings_gtk_notify(const char *app_name, const char *title, const char *body, void (*done)(int ok, void *data), void *data);
#endif
