// C API of the Windows host: Win32 windows with Microsoft Edge WebView2. The C++ side (webview2_host.cpp)
// owns COM, the message loop and WebView2; Swift (WindowsPlatform/WindowsWindow) only answers callbacks.
// Strings are UTF-8. Empty on other platforms.
#pragma once
#ifdef _WIN32
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct WingsWinWindow WingsWinWindow;
typedef struct WingsWinRequest WingsWinRequest;

/// What a window reports. `context` comes back as the first argument.
typedef struct {
    void *context;
    /// The page finished loading.
    void (*load_finished)(void *context);
    /// A new document replaced the page, or the browser process failed.
    void (*page_gone)(void *context);
    /// A navigation starts; return 1 to cancel it. `main_frame` is 0 for iframes.
    int (*navigation_starting)(void *context, const char *url, int main_frame);
    /// `target="_blank"` / `window.open`: never opened by WebView2 itself.
    void (*new_window)(void *context, const char *url);
    /// A request of the app's scheme; answer it (now or later) with `wings_win_request_respond`.
    void (*scheme_request)(void *context, WingsWinRequest *request);
    /// A message from `window.chrome.webview.postMessage` (used for `evaluate` results).
    void (*web_message)(void *context, const char *message);
    /// The window became active (focused).
    void (*activated)(void *context);
    /// The window is gone; the pointer is invalid after this call.
    void (*closed)(void *context);
} WingsWinCallbacks;

typedef struct {
    const char *title;
    int width, height;
    int resizable;
    int min_width, min_height; // 0: none
    const char *bridge_script; // injected at document creation
    int developer_tools;
    int transparent;
} WingsWinWindowOptions;

/// COM, DPI awareness, the window class, and the WebView2 environment with `scheme` registered as a
/// secure custom scheme. Returns 0 on success; else writes a message (free with wings_win_free).
int wings_win_init(const char *scheme, char **error);
/// Runs the message loop (and Swift's main queue) until the last window closed or `wings_win_quit`.
void wings_win_run(void);
void wings_win_quit(void);
void wings_win_open_url(const char *url);
void wings_win_free(void *pointer);

/// Menu bar for windows created afterwards. `virtual_key` 0: no shortcut handling (label only).
/// `modifiers`: 1 Ctrl, 2 Shift, 4 Alt.
void wings_win_menus_reset(void);
void wings_win_menus_add_menu(const char *title);
void wings_win_menus_add_item(const char *title, int command, unsigned virtual_key, int modifiers);
void wings_win_menus_add_separator(void);
void wings_win_menus_set_handler(void *context, void (*handler)(void *context, int command));

WingsWinWindow *wings_win_window_new(const WingsWinWindowOptions *options, WingsWinCallbacks callbacks);
void wings_win_window_navigate(WingsWinWindow *window, const char *url);
void wings_win_window_run_script(WingsWinWindow *window, const char *script);
void wings_win_window_reload(WingsWinWindow *window);
/// Editor command in the focused frame as if from a key binding: "Undo", "Redo", "Cut", "Copy", "Paste",
/// "SelectAll" (letters only).
void wings_win_window_editing_command(WingsWinWindow *window, const char *command);
void wings_win_window_set_title(WingsWinWindow *window, const char *title);
/// Free the results with wings_win_free.
char *wings_win_window_title(WingsWinWindow *window);
char *wings_win_window_url(WingsWinWindow *window);
int wings_win_window_is_active(WingsWinWindow *window);
void wings_win_window_client_size(WingsWinWindow *window, int *width, int *height);
void wings_win_window_focus(WingsWinWindow *window);
void wings_win_window_minimize(WingsWinWindow *window);
void wings_win_window_close(WingsWinWindow *window);

/// File dialog over `window`. `mode`: 0 open one file, 1 several, 2 a folder, 3 save. `filters`: one per
/// line, "Name\text\text". `done` gets the paths, one per line, or NULL if cancelled. It is called exactly
/// once, on another thread: dialogs run their own message loop there, so the app's keeps running.
void wings_win_file_dialog(WingsWinWindow *window, int mode, const char *title, const char *name, const char *filters,
                           void (*done)(const char *paths, void *data), void *data);
/// Message over `window` with OK, and Cancel if `question`. `style`: 0 info, 1 warning, 2 error. `done` gets 1
/// for OK; called exactly once, on another thread.
void wings_win_message_dialog(WingsWinWindow *window, const char *title, const char *message, int style, int question,
                              void (*done)(int ok, void *data), void *data);
/// For page tests: presses OK or Cancel in this process's open dialogs, like a click. Returns 0 if none is open.
int wings_win_close_dialog(int ok);
/// The clipboard's text or NULL; free with wings_win_free.
char *wings_win_clipboard_read(void);
void wings_win_clipboard_write(const char *text);

/// Whether the message loop ends when the last window closed (default 1).
void wings_win_set_quits_with_last_window(int quits);
/// Tray icon with a menu. Items: `command` 0 adds a separator. `icon`: .ico file or NULL. `show` adds or
/// updates the icon and returns 0 if there is no notification area.
void wings_win_tray_set_handler(void *context, void (*handler)(void *context, int command));
void wings_win_tray_menu_reset(void);
void wings_win_tray_menu_add(const char *title, int command);
int wings_win_tray_show(const char *icon, const char *tooltip);
void wings_win_tray_remove(void);
/// Toast notification in the name of `app`; it stays in the notification center. Registers the program's id under
/// HKCU. Returns 0 if the user turned notifications off or it couldn't be shown.
int wings_win_notify(const char *app, const char *title, const char *body);

const char *wings_win_request_method(WingsWinRequest *request);
const char *wings_win_request_url(WingsWinRequest *request);
/// "Name: value\n" lines.
const char *wings_win_request_headers(WingsWinRequest *request);
size_t wings_win_request_body(WingsWinRequest *request, const uint8_t **bytes);
/// Answers and frees the request. `headers`: "Name: value\r\n" lines.
void wings_win_request_respond(WingsWinRequest *request, int status, const char *headers, const uint8_t *body, size_t length);

#ifdef __cplusplus
}
#endif
#endif
