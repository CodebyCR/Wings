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

typedef struct {
    int mode;
    void (*done)(const char *paths, void *data);
    void *data;
} FileDialogCall;

static void append_path(GString *paths, GFile *file) {
    char *path = g_file_get_path(file); // NULL for files that aren't local
    if (path) {
        if (paths->len > 0) g_string_append_c(paths, '\n');
        g_string_append(paths, path);
        g_free(path);
    }
}

static void file_dialog_finished(GObject *source, GAsyncResult *result, gpointer user_data) {
    FileDialogCall *call = user_data;
    GtkFileDialog *dialog = GTK_FILE_DIALOG(source);
    GString *paths = g_string_new(NULL);
    if (call->mode == 1) {
        GListModel *files = gtk_file_dialog_open_multiple_finish(dialog, result, NULL);
        for (guint i = 0; files && i < g_list_model_get_n_items(files); i++) {
            GFile *file = g_list_model_get_item(files, i);
            append_path(paths, file);
            g_object_unref(file);
        }
        g_clear_object(&files);
    } else {
        GFile *file = call->mode == 2 ? gtk_file_dialog_select_folder_finish(dialog, result, NULL)
                    : call->mode == 3 ? gtk_file_dialog_save_finish(dialog, result, NULL)
                                      : gtk_file_dialog_open_finish(dialog, result, NULL);
        if (file) append_path(paths, file);
        g_clear_object(&file);
    }
    call->done(paths->len > 0 ? paths->str : NULL, call->data);
    g_string_free(paths, TRUE);
    g_free(call);
}

static GListModel *file_filters(const char *text) {
    GListStore *store = g_list_store_new(GTK_TYPE_FILE_FILTER);
    char **lines = g_strsplit(text, "\n", -1);
    for (char **line = lines; *line; line++) {
        char **fields = g_strsplit(*line, "\t", -1);
        if (fields[0] && fields[1]) {
            GtkFileFilter *filter = gtk_file_filter_new();
            gtk_file_filter_set_name(filter, fields[0]);
            for (char **suffix = fields + 1; *suffix; suffix++) gtk_file_filter_add_suffix(filter, *suffix);
            g_list_store_append(store, filter);
            g_object_unref(filter);
        }
        g_strfreev(fields);
    }
    g_strfreev(lines);
    return G_LIST_MODEL(store);
}

void wings_gtk_file_dialog(GtkWindow *parent, int mode, const char *title, const char *name, const char *filters,
                           void (*done)(const char *paths, void *data), void *data) {
    FileDialogCall *call = g_new(FileDialogCall, 1);
    *call = (FileDialogCall){mode, done, data};
    GtkFileDialog *dialog = gtk_file_dialog_new();
    if (title) gtk_file_dialog_set_title(dialog, title);
    if (name) gtk_file_dialog_set_initial_name(dialog, name);
    if (mode != 2 && filters && *filters) {
        GListModel *model = file_filters(filters);
        gtk_file_dialog_set_filters(dialog, model);
        g_object_unref(model);
    }
    switch (mode) {
    case 1: gtk_file_dialog_open_multiple(dialog, parent, NULL, file_dialog_finished, call); break;
    case 2: gtk_file_dialog_select_folder(dialog, parent, NULL, file_dialog_finished, call); break;
    case 3: gtk_file_dialog_save(dialog, parent, NULL, file_dialog_finished, call); break;
    default: gtk_file_dialog_open(dialog, parent, NULL, file_dialog_finished, call); break;
    }
    g_object_unref(dialog); // the running call keeps it
}

typedef struct {
    void (*done)(int ok, void *data);
    void *data;
} MessageCall;

static void message_finished(GObject *source, GAsyncResult *result, gpointer user_data) {
    MessageCall *call = user_data;
    GError *error = NULL;
    int button = gtk_alert_dialog_choose_finish(GTK_ALERT_DIALOG(source), result, &error);
    call->done(!error && button == 0, call->data);
    g_clear_error(&error);
    g_free(call);
}

void wings_gtk_message_dialog(GtkWindow *parent, const char *title, const char *message, int question,
                              void (*done)(int ok, void *data), void *data) {
    static const char *const ok[] = {"OK", NULL};
    static const char *const ok_cancel[] = {"OK", "Cancel", NULL};
    MessageCall *call = g_new(MessageCall, 1);
    *call = (MessageCall){done, data};
    GtkAlertDialog *dialog = gtk_alert_dialog_new("%s", title);
    if (message && *message) gtk_alert_dialog_set_detail(dialog, message);
    gtk_alert_dialog_set_buttons(dialog, question ? ok_cancel : ok);
    gtk_alert_dialog_set_default_button(dialog, 0);
    if (question) gtk_alert_dialog_set_cancel_button(dialog, 1);
    gtk_alert_dialog_choose(dialog, parent, NULL, message_finished, call);
    g_object_unref(dialog);
}

typedef struct {
    void (*done)(const char *text, void *data);
    void *data;
} ClipboardCall;

static void clipboard_finished(GObject *source, GAsyncResult *result, gpointer user_data) {
    ClipboardCall *call = user_data;
    char *text = gdk_clipboard_read_text_finish(GDK_CLIPBOARD(source), result, NULL);
    call->done(text, call->data);
    g_free(text);
    g_free(call);
}

void wings_gtk_clipboard_read(void (*done)(const char *text, void *data), void *data) {
    ClipboardCall *call = g_new(ClipboardCall, 1);
    *call = (ClipboardCall){done, data};
    gdk_clipboard_read_text_async(gdk_display_get_clipboard(gdk_display_get_default()), NULL, clipboard_finished, call);
}

void wings_gtk_clipboard_write(const char *text) {
    gdk_clipboard_set_text(gdk_display_get_clipboard(gdk_display_get_default()), text);
}

static void notify_finished(GObject *source, GAsyncResult *result, gpointer user_data) {
    MessageCall *call = user_data;
    GVariant *reply = g_dbus_connection_call_finish(G_DBUS_CONNECTION(source), result, NULL);
    call->done(reply != NULL, call->data);
    if (reply) g_variant_unref(reply);
    g_free(call);
}

void wings_gtk_notify(const char *app_name, const char *title, const char *body, void (*done)(int ok, void *data), void *data) {
    // GNotification would need an application id on the bus; Wings apps have none.
    GDBusConnection *bus = g_bus_get_sync(G_BUS_TYPE_SESSION, NULL, NULL); // shared; connects once
    if (!bus) {
        done(0, data);
        return;
    }
    MessageCall *call = g_new(MessageCall, 1);
    *call = (MessageCall){done, data};
    char *text = g_markup_escape_text(body, -1); // the body may contain markup
    g_dbus_connection_call(
        bus, "org.freedesktop.Notifications", "/org/freedesktop/Notifications", "org.freedesktop.Notifications", "Notify",
        g_variant_new("(susssasa{sv}i)", app_name, 0u, "", title, text, NULL, NULL, -1),
        G_VARIANT_TYPE("(u)"), G_DBUS_CALL_FLAGS_NONE, 5000, NULL, notify_finished, call);
    g_free(text);
    g_object_unref(bus);
}
#endif
