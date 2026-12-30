// Windows host: Win32 windows with Microsoft Edge WebView2 behind the C API in CWingsWebView2.h.
// COM stays here; Swift answers callbacks. WebView2Loader.dll is loaded at runtime (next to the exe),
// so nothing is linked against the SDK. Headers: Scripts/windows/fetch-webview2.ps1 → vendor/.
#ifdef _WIN32
#ifndef UNICODE
#define UNICODE
#endif
#ifndef _UNICODE
#define _UNICODE
#endif
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>
#include <shellapi.h>
#include <shlwapi.h>
#include <shobjidl.h>
#include <wrl.h>
#include <roapi.h>
#include <windows.data.xml.dom.h>
#include <windows.ui.notifications.h>

#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>
#include <thread>
#include <vector>

#include "vendor/WebView2.h"
#include "vendor/WebView2EnvironmentOptions.h"
#include "CWingsWebView2.h"

using Microsoft::WRL::Callback;
using Microsoft::WRL::ComPtr;
using Microsoft::WRL::Make;

// libdispatch's hooks for CoreFoundation's run loop: Swift's main queue (and so @MainActor work)
// runs when this event is signalled.
extern "C" void *_dispatch_get_main_queue_handle_4CF(void);
extern "C" void _dispatch_main_queue_callback_4CF(void *msg);

namespace {

std::wstring widen(const char *text) {
    if (!text || !*text) return std::wstring();
    int count = MultiByteToWideChar(CP_UTF8, 0, text, -1, nullptr, 0);
    std::wstring result(count > 0 ? count - 1 : 0, L'\0');
    if (count > 1) MultiByteToWideChar(CP_UTF8, 0, text, -1, &result[0], count);
    return result;
}

std::string narrow(const wchar_t *text) {
    if (!text || !*text) return std::string();
    int count = WideCharToMultiByte(CP_UTF8, 0, text, -1, nullptr, 0, nullptr, nullptr);
    std::string result(count > 0 ? count - 1 : 0, '\0');
    if (count > 1) WideCharToMultiByte(CP_UTF8, 0, text, -1, &result[0], count, nullptr, nullptr);
    return result;
}

char *duplicate(const std::string &text) {
    char *copy = static_cast<char *>(std::malloc(text.size() + 1));
    std::memcpy(copy, text.c_str(), text.size() + 1);
    return copy;
}

/// Takes a CoTaskMem string from WebView2 and returns UTF-8.
std::string take(LPWSTR text) {
    std::string result = narrow(text);
    if (text) CoTaskMemFree(text);
    return result;
}

const wchar_t *kWindowClass = L"WingsWindow";

struct MenuItem {
    std::wstring title;
    int command = 0; // 0: separator
    unsigned key = 0;
    int modifiers = 0;
};
struct Menu {
    std::wstring title;
    std::vector<MenuItem> items;
};

typedef HRESULT(STDAPICALLTYPE *CreateEnvironmentFunction)(
    PCWSTR, PCWSTR, ICoreWebView2EnvironmentOptions *, ICoreWebView2CreateCoreWebView2EnvironmentCompletedHandler *);

std::wstring g_scheme;
ComPtr<ICoreWebView2Environment> g_environment;
std::vector<WingsWinWindow *> g_waiting; // windows created before the environment was ready
int g_open_windows = 0;
bool g_quits_with_last_window = true;
std::vector<Menu> g_menus;
void *g_menu_context = nullptr;
void (*g_menu_handler)(void *, int) = nullptr;

void report(const char *what, HRESULT result) {
    std::fprintf(stderr, "Wings (WebView2): %s failed (0x%08lx)\n", what, static_cast<unsigned long>(result));
    std::fflush(stderr);
}

} // namespace

struct WingsWinWindow {
    HWND hwnd = nullptr;
    WingsWinCallbacks callbacks{};
    ComPtr<ICoreWebView2Controller> controller;
    ComPtr<ICoreWebView2> webview;
    std::wstring bridge_script;
    std::wstring pending_url;
    /// Last URL asked for: WebView2 reports about:blank until the navigation commits.
    std::wstring requested_url;
    bool developer_tools = true;
    bool transparent = false;
    int min_width = 0, min_height = 0;
    bool closed = false;
};

struct WingsWinRequest {
    ComPtr<ICoreWebView2WebResourceRequestedEventArgs> args;
    ComPtr<ICoreWebView2Deferral> deferral;
    std::string method, url, headers;
    std::vector<uint8_t> body;
};

namespace {

void resize(WingsWinWindow *window) {
    if (!window->controller) return;
    RECT bounds;
    GetClientRect(window->hwnd, &bounds);
    window->controller->put_Bounds(bounds);
}

HMENU build_menu_bar() {
    if (g_menus.empty()) return nullptr;
    HMENU bar = CreateMenu();
    for (const Menu &menu : g_menus) {
        HMENU popup = CreatePopupMenu();
        for (const MenuItem &item : menu.items) {
            if (item.command == 0) AppendMenuW(popup, MF_SEPARATOR, 0, nullptr);
            else AppendMenuW(popup, MF_STRING, static_cast<UINT_PTR>(item.command), item.title.c_str());
        }
        AppendMenuW(bar, MF_POPUP, reinterpret_cast<UINT_PTR>(popup), menu.title.c_str());
    }
    return bar;
}

int modifiers_now() {
    int modifiers = 0;
    if (GetKeyState(VK_CONTROL) < 0) modifiers |= 1;
    if (GetKeyState(VK_SHIFT) < 0) modifiers |= 2;
    if (GetKeyState(VK_MENU) < 0) modifiers |= 4;
    return modifiers;
}

/// A menu command for a key press in the page, or 0.
int command_for_key(unsigned key, int modifiers) {
    for (const Menu &menu : g_menus)
        for (const MenuItem &item : menu.items)
            if (item.command != 0 && item.key != 0 && item.key == key && item.modifiers == modifiers) return item.command;
    return 0;
}

void attach_webview(WingsWinWindow *window) {
    HRESULT result = g_environment->CreateCoreWebView2Controller(
        window->hwnd,
        Callback<ICoreWebView2CreateCoreWebView2ControllerCompletedHandler>(
            [window](HRESULT error, ICoreWebView2Controller *controller) -> HRESULT {
                if (FAILED(error) || !controller) {
                    report("CreateCoreWebView2Controller", error);
                    return S_OK;
                }
                if (window->closed) {
                    controller->Close();
                    return S_OK;
                }
                window->controller = controller;
                controller->get_CoreWebView2(&window->webview);
                ICoreWebView2 *webview = window->webview.Get();

                ComPtr<ICoreWebView2Settings> settings;
                if (SUCCEEDED(webview->get_Settings(&settings))) {
                    settings->put_AreDevToolsEnabled(window->developer_tools ? TRUE : FALSE);
                    settings->put_IsStatusBarEnabled(FALSE);
                }
                if (window->transparent) {
                    ComPtr<ICoreWebView2Controller2> controller2;
                    if (SUCCEEDED(controller->QueryInterface(IID_PPV_ARGS(&controller2)))) {
                        controller2->put_DefaultBackgroundColor(COREWEBVIEW2_COLOR{0, 0, 0, 0});
                    }
                }
                webview->AddScriptToExecuteOnDocumentCreated(window->bridge_script.c_str(), nullptr);
                std::wstring filter = g_scheme + L"://*";
                webview->AddWebResourceRequestedFilter(filter.c_str(), COREWEBVIEW2_WEB_RESOURCE_CONTEXT_ALL);

                EventRegistrationToken token;
                webview->add_WebResourceRequested(
                    Callback<ICoreWebView2WebResourceRequestedEventHandler>(
                        [window](ICoreWebView2 *, ICoreWebView2WebResourceRequestedEventArgs *args) -> HRESULT {
                            auto *request = new WingsWinRequest();
                            request->args = args;
                            args->GetDeferral(&request->deferral);
                            ComPtr<ICoreWebView2WebResourceRequest> webRequest;
                            args->get_Request(&webRequest);
                            LPWSTR text = nullptr;
                            webRequest->get_Uri(&text);
                            request->url = take(text);
                            text = nullptr;
                            webRequest->get_Method(&text);
                            request->method = take(text);
                            ComPtr<ICoreWebView2HttpRequestHeaders> headers;
                            if (SUCCEEDED(webRequest->get_Headers(&headers))) {
                                ComPtr<ICoreWebView2HttpHeadersCollectionIterator> iterator;
                                if (SUCCEEDED(headers->GetIterator(&iterator))) {
                                    BOOL has = FALSE;
                                    while (SUCCEEDED(iterator->get_HasCurrentHeader(&has)) && has) {
                                        LPWSTR name = nullptr, value = nullptr;
                                        if (SUCCEEDED(iterator->GetCurrentHeader(&name, &value))) {
                                            request->headers += take(name) + ": " + take(value) + "\n";
                                        }
                                        BOOL more = FALSE;
                                        if (FAILED(iterator->MoveNext(&more)) || !more) break;
                                    }
                                }
                            }
                            ComPtr<IStream> content;
                            if (SUCCEEDED(webRequest->get_Content(&content)) && content) {
                                uint8_t buffer[64 * 1024];
                                ULONG read = 0;
                                while (SUCCEEDED(content->Read(buffer, sizeof buffer, &read)) && read > 0) {
                                    request->body.insert(request->body.end(), buffer, buffer + read);
                                }
                            }
                            window->callbacks.scheme_request(window->callbacks.context, request);
                            return S_OK;
                        }).Get(),
                    &token);

                auto navigation = [window](ICoreWebView2NavigationStartingEventArgs *args, int mainFrame) {
                    LPWSTR uri = nullptr;
                    args->get_Uri(&uri);
                    std::string url = take(uri);
                    if (window->callbacks.navigation_starting(window->callbacks.context, url.c_str(), mainFrame)) {
                        args->put_Cancel(TRUE);
                    }
                };
                webview->add_NavigationStarting(
                    Callback<ICoreWebView2NavigationStartingEventHandler>(
                        [navigation](ICoreWebView2 *, ICoreWebView2NavigationStartingEventArgs *args) -> HRESULT {
                            navigation(args, 1);
                            return S_OK;
                        }).Get(),
                    &token);
                webview->add_FrameNavigationStarting(
                    Callback<ICoreWebView2NavigationStartingEventHandler>(
                        [navigation](ICoreWebView2 *, ICoreWebView2NavigationStartingEventArgs *args) -> HRESULT {
                            navigation(args, 0);
                            return S_OK;
                        }).Get(),
                    &token);
                webview->add_NewWindowRequested(
                    Callback<ICoreWebView2NewWindowRequestedEventHandler>(
                        [window](ICoreWebView2 *, ICoreWebView2NewWindowRequestedEventArgs *args) -> HRESULT {
                            args->put_Handled(TRUE); // never a WebView2 popup
                            LPWSTR uri = nullptr;
                            args->get_Uri(&uri);
                            std::string url = take(uri);
                            window->callbacks.new_window(window->callbacks.context, url.c_str());
                            return S_OK;
                        }).Get(),
                    &token);
                webview->add_ContentLoading(
                    Callback<ICoreWebView2ContentLoadingEventHandler>(
                        [window](ICoreWebView2 *, ICoreWebView2ContentLoadingEventArgs *) -> HRESULT {
                            window->callbacks.page_gone(window->callbacks.context);
                            return S_OK;
                        }).Get(),
                    &token);
                webview->add_ProcessFailed(
                    Callback<ICoreWebView2ProcessFailedEventHandler>(
                        [window](ICoreWebView2 *, ICoreWebView2ProcessFailedEventArgs *) -> HRESULT {
                            window->callbacks.page_gone(window->callbacks.context);
                            return S_OK;
                        }).Get(),
                    &token);
                webview->add_NavigationCompleted(
                    Callback<ICoreWebView2NavigationCompletedEventHandler>(
                        [window](ICoreWebView2 *, ICoreWebView2NavigationCompletedEventArgs *) -> HRESULT {
                            window->callbacks.load_finished(window->callbacks.context);
                            return S_OK;
                        }).Get(),
                    &token);
                webview->add_WebMessageReceived(
                    Callback<ICoreWebView2WebMessageReceivedEventHandler>(
                        [window](ICoreWebView2 *, ICoreWebView2WebMessageReceivedEventArgs *args) -> HRESULT {
                            LPWSTR message = nullptr;
                            if (SUCCEEDED(args->TryGetWebMessageAsString(&message))) {
                                std::string text = take(message);
                                window->callbacks.web_message(window->callbacks.context, text.c_str());
                            }
                            return S_OK;
                        }).Get(),
                    &token);
                controller->add_AcceleratorKeyPressed(
                    Callback<ICoreWebView2AcceleratorKeyPressedEventHandler>(
                        [](ICoreWebView2Controller *, ICoreWebView2AcceleratorKeyPressedEventArgs *args) -> HRESULT {
                            COREWEBVIEW2_KEY_EVENT_KIND kind;
                            args->get_KeyEventKind(&kind);
                            if (kind != COREWEBVIEW2_KEY_EVENT_KIND_KEY_DOWN && kind != COREWEBVIEW2_KEY_EVENT_KIND_SYSTEM_KEY_DOWN) return S_OK;
                            UINT key = 0;
                            args->get_VirtualKey(&key);
                            int command = command_for_key(key, modifiers_now());
                            if (command != 0 && g_menu_handler) {
                                args->put_Handled(TRUE);
                                g_menu_handler(g_menu_context, command);
                            }
                            return S_OK;
                        }).Get(),
                    &token);

                resize(window);
                controller->put_IsVisible(TRUE);
                if (!window->pending_url.empty()) {
                    webview->Navigate(window->pending_url.c_str());
                    window->pending_url.clear();
                }
                return S_OK;
            }).Get());
    if (FAILED(result)) report("CreateCoreWebView2Controller", result);
}

LRESULT CALLBACK window_procedure(HWND hwnd, UINT message, WPARAM wparam, LPARAM lparam) {
    auto *window = reinterpret_cast<WingsWinWindow *>(GetWindowLongPtrW(hwnd, GWLP_USERDATA));
    switch (message) {
    case WM_NCCREATE: {
        auto *create = reinterpret_cast<CREATESTRUCTW *>(lparam);
        SetWindowLongPtrW(hwnd, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(create->lpCreateParams));
        break;
    }
    case WM_SIZE:
        if (window) resize(window);
        return 0;
    case WM_GETMINMAXINFO:
        if (window && (window->min_width > 0 || window->min_height > 0)) {
            RECT frame{0, 0, window->min_width, window->min_height};
            AdjustWindowRectEx(&frame, static_cast<DWORD>(GetWindowLongPtrW(hwnd, GWL_STYLE)), GetMenu(hwnd) != nullptr, 0);
            auto *info = reinterpret_cast<MINMAXINFO *>(lparam);
            if (window->min_width > 0) info->ptMinTrackSize.x = frame.right - frame.left;
            if (window->min_height > 0) info->ptMinTrackSize.y = frame.bottom - frame.top;
            return 0;
        }
        break;
    case WM_ACTIVATE:
        if (window && LOWORD(wparam) != WA_INACTIVE) window->callbacks.activated(window->callbacks.context);
        break;
    case WM_SETFOCUS:
        if (window && window->controller) window->controller->MoveFocus(COREWEBVIEW2_MOVE_FOCUS_REASON_PROGRAMMATIC);
        break;
    case WM_COMMAND:
        if (HIWORD(wparam) == 0 && g_menu_handler) {
            g_menu_handler(g_menu_context, LOWORD(wparam));
            return 0;
        }
        break;
    case WM_CLOSE:
        DestroyWindow(hwnd);
        return 0;
    case WM_DESTROY:
        if (window && !window->closed) {
            window->closed = true;
            if (window->controller) window->controller->Close();
            window->controller.Reset();
            window->webview.Reset();
            window->callbacks.closed(window->callbacks.context);
            if (--g_open_windows == 0 && g_quits_with_last_window) PostQuitMessage(0);
        }
        return 0;
    case WM_NCDESTROY:
        if (window) {
            SetWindowLongPtrW(hwnd, GWLP_USERDATA, 0);
            delete window;
        }
        break;
    }
    return DefWindowProcW(hwnd, message, wparam, lparam);
}

// Tray icon: a hidden window receives the icon's messages.

const wchar_t *kTrayClass = L"WingsTray";
const UINT kTrayMessage = WM_APP + 1;
const UINT kTrayIcon = 1;       // the app's
HWND g_tray_window = nullptr;
bool g_tray_shown = false;
NOTIFYICONDATAW g_tray_data{};
HICON g_tray_icon = nullptr; // loaded from a file, ours to destroy
std::vector<MenuItem> g_tray_items;
void *g_tray_context = nullptr;
void (*g_tray_handler)(void *, int) = nullptr;
UINT g_taskbar_created = 0;

NOTIFYICONDATAW tray_data(UINT id) {
    NOTIFYICONDATAW data{};
    data.cbSize = sizeof data;
    data.hWnd = g_tray_window;
    data.uID = id;
    data.uFlags = NIF_MESSAGE | NIF_ICON;
    data.uCallbackMessage = kTrayMessage;
    data.hIcon = LoadIconW(nullptr, MAKEINTRESOURCEW(32512)); // IDI_APPLICATION
    return data;
}

void remove_tray_icon() {
    if (g_tray_shown) Shell_NotifyIconW(NIM_DELETE, &g_tray_data);
    g_tray_shown = false;
    if (g_tray_icon) DestroyIcon(g_tray_icon);
    g_tray_icon = nullptr;
}

void show_tray_menu() {
    if (g_tray_items.empty()) return;
    HMENU menu = CreatePopupMenu();
    for (const MenuItem &item : g_tray_items) {
        if (item.command == 0) AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
        else AppendMenuW(menu, MF_STRING, static_cast<UINT_PTR>(item.command), item.title.c_str());
    }
    POINT point;
    GetCursorPos(&point);
    SetForegroundWindow(g_tray_window); // else the menu stays open when the user clicks elsewhere
    int command = TrackPopupMenu(menu, TPM_RETURNCMD | TPM_NONOTIFY | TPM_RIGHTBUTTON, point.x, point.y, 0, g_tray_window, nullptr);
    PostMessageW(g_tray_window, WM_NULL, 0, 0);
    DestroyMenu(menu);
    if (command != 0 && g_tray_handler) g_tray_handler(g_tray_context, command);
}

LRESULT CALLBACK tray_procedure(HWND hwnd, UINT message, WPARAM wparam, LPARAM lparam) {
    if (message == kTrayMessage) {
        UINT event = LOWORD(lparam);
        if (wparam == kTrayIcon && (event == WM_LBUTTONUP || event == WM_RBUTTONUP)) show_tray_menu();
        return 0;
    }
    // Explorer restarted: its icons are gone.
    if (g_taskbar_created != 0 && message == g_taskbar_created && g_tray_shown) Shell_NotifyIconW(NIM_ADD, &g_tray_data);
    return DefWindowProcW(hwnd, message, wparam, lparam);
}

bool make_tray_window() {
    if (g_tray_window) return true;
    WNDCLASSEXW windowClass{};
    windowClass.cbSize = sizeof windowClass;
    windowClass.lpfnWndProc = tray_procedure;
    windowClass.hInstance = GetModuleHandleW(nullptr);
    windowClass.lpszClassName = kTrayClass;
    RegisterClassExW(&windowClass);
    g_taskbar_created = RegisterWindowMessageW(L"TaskbarCreated");
    // Hidden but top level: message-only windows don't get the TaskbarCreated broadcast.
    g_tray_window = CreateWindowExW(0, kTrayClass, L"", WS_POPUP, 0, 0, 0, 0, nullptr, nullptr, windowClass.hInstance, nullptr);
    return g_tray_window != nullptr;
}

} // namespace

extern "C" {

void wings_win_set_quits_with_last_window(int quits) { g_quits_with_last_window = quits != 0; }

void wings_win_tray_set_handler(void *context, void (*handler)(void *, int)) {
    g_tray_context = context;
    g_tray_handler = handler;
}

void wings_win_tray_menu_reset(void) { g_tray_items.clear(); }

void wings_win_tray_menu_add(const char *title, int command) {
    g_tray_items.push_back(MenuItem{widen(title), command, 0, 0});
}

int wings_win_tray_show(const char *icon, const char *tooltip) {
    if (!make_tray_window()) return 0;
    HICON old = g_tray_icon;
    g_tray_icon = nullptr;
    if (icon) {
        g_tray_icon = static_cast<HICON>(LoadImageW(nullptr, widen(icon).c_str(), IMAGE_ICON, GetSystemMetrics(SM_CXSMICON),
                                                    GetSystemMetrics(SM_CYSMICON), LR_LOADFROMFILE));
    }
    g_tray_data = tray_data(kTrayIcon);
    if (g_tray_icon) g_tray_data.hIcon = g_tray_icon;
    g_tray_data.uFlags |= NIF_TIP;
    wcsncpy_s(g_tray_data.szTip, widen(tooltip).c_str(), _TRUNCATE);
    g_tray_shown = Shell_NotifyIconW(g_tray_shown ? NIM_MODIFY : NIM_ADD, &g_tray_data) != FALSE;
    if (old) DestroyIcon(old);
    return g_tray_shown ? 1 : 0;
}

void wings_win_tray_remove(void) { remove_tray_icon(); }

namespace {

std::wstring xml_escape(const std::wstring &text) {
    std::wstring escaped;
    for (wchar_t c : text) {
        if (c == L'&') escaped += L"&amp;";
        else if (c == L'<') escaped += L"&lt;";
        else if (c == L'>') escaped += L"&gt;";
        else if (c >= 0x20 || c == L'\n' || c == L'\t') escaped += c; // XML has no other control characters
    }
    return escaped;
}

/// A string Windows Runtime only reads; `text` must outlive it.
struct RuntimeString {
    HSTRING_HEADER header{};
    HSTRING value = nullptr;
    explicit RuntimeString(const std::wstring &text) {
        WindowsCreateStringReference(text.c_str(), static_cast<UINT32>(text.size()), &header, &value);
    }
};

/// Windows shows toasts of an unpackaged program under an id that the registry gives a name: one per executable,
/// "Wings.<file name>". The entry stays when the program is gone.
std::wstring register_notification_id(const std::wstring &name) {
    wchar_t path[MAX_PATH] = {};
    GetModuleFileNameW(nullptr, path, MAX_PATH);
    PathRemoveExtensionW(path);
    std::wstring id = L"Wings.";
    for (const wchar_t *c = PathFindFileNameW(path); *c != 0 && id.size() < 128; c++) id += iswalnum(*c) ? *c : L'-';
    std::wstring key = L"Software\\Classes\\AppUserModelId\\" + id;
    LSTATUS status = RegSetKeyValueW(HKEY_CURRENT_USER, key.c_str(), L"DisplayName", REG_SZ, name.c_str(),
                                     static_cast<DWORD>((name.size() + 1) * sizeof(wchar_t)));
    if (status != ERROR_SUCCESS) report("RegSetKeyValue(AppUserModelId)", HRESULT_FROM_WIN32(status));
    return id;
}

HRESULT show_toast(const std::wstring &id, const std::wstring &xml) {
    using namespace ABI::Windows::UI::Notifications;
    using namespace ABI::Windows::Data::Xml::Dom;
    ComPtr<IInspectable> instance;
    ComPtr<IXmlDocument> document;
    ComPtr<IXmlDocumentIO> loader;
    std::wstring documentClass = RuntimeClass_Windows_Data_Xml_Dom_XmlDocument;
    HRESULT result = RoActivateInstance(RuntimeString(documentClass).value, &instance);
    if (FAILED(result) || FAILED(result = instance.As(&document)) || FAILED(result = instance.As(&loader)) ||
        FAILED(result = loader->LoadXml(RuntimeString(xml).value))) return result;

    ComPtr<IToastNotificationFactory> factory;
    ComPtr<IToastNotificationManagerStatics> manager;
    ComPtr<IToastNotification> toast;
    ComPtr<IToastNotifier> notifier;
    std::wstring toastClass = RuntimeClass_Windows_UI_Notifications_ToastNotification;
    std::wstring managerClass = RuntimeClass_Windows_UI_Notifications_ToastNotificationManager;
    if (FAILED(result = RoGetActivationFactory(RuntimeString(toastClass).value, IID_PPV_ARGS(&factory))) ||
        FAILED(result = factory->CreateToastNotification(document.Get(), &toast)) ||
        FAILED(result = RoGetActivationFactory(RuntimeString(managerClass).value, IID_PPV_ARGS(&manager))) ||
        FAILED(result = manager->CreateToastNotifierWithId(RuntimeString(id).value, &notifier))) return result;
    // Fails with "element not found" for a program that never showed a toast: then just show it.
    NotificationSetting setting = NotificationSetting_Enabled;
    if (SUCCEEDED(notifier->get_Setting(&setting)) && setting != NotificationSetting_Enabled) return E_ACCESSDENIED;
    return notifier->Show(toast.Get());
}

} // namespace

int wings_win_notify(const char *app, const char *title, const char *body) {
    std::wstring xml = L"<toast><visual><binding template=\"ToastGeneric\"><text>" + xml_escape(widen(title)) +
                       L"</text><text>" + xml_escape(widen(body)) + L"</text></binding></visual></toast>";
    HRESULT result = show_toast(register_notification_id(widen(app)), xml);
    if (FAILED(result) && result != E_ACCESSDENIED) report("Showing a notification", result);
    return SUCCEEDED(result) ? 1 : 0;
}

int wings_win_init(const char *scheme, char **error) {
    auto fail = [error](const std::string &message) {
        if (error) *error = duplicate(message);
        return 1;
    };
    CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
    SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
    g_scheme = widen(scheme);

    WNDCLASSEXW windowClass{};
    windowClass.cbSize = sizeof windowClass;
    windowClass.lpfnWndProc = window_procedure;
    windowClass.hInstance = GetModuleHandleW(nullptr);
    windowClass.hCursor = LoadCursorW(nullptr, IDC_ARROW);
    windowClass.hbrBackground = reinterpret_cast<HBRUSH>(COLOR_WINDOW + 1);
    windowClass.lpszClassName = kWindowClass;
    RegisterClassExW(&windowClass);

    // WebView2Loader.dll next to the executable (Scripts/windows/fetch-webview2.ps1 puts it there).
    wchar_t path[MAX_PATH];
    GetModuleFileNameW(nullptr, path, MAX_PATH);
    PathRemoveFileSpecW(path);
    std::wstring loaderPath = std::wstring(path) + L"\\WebView2Loader.dll";
    HMODULE loader = LoadLibraryW(loaderPath.c_str());
    if (!loader) loader = LoadLibraryW(L"WebView2Loader.dll");
    if (!loader) return fail("WebView2Loader.dll not found next to the executable (`wings dev`, `wings build [--debug]` and `wings bundle` put it there; in the Wings repository: Scripts/windows/fetch-webview2.ps1 -Copy <folder>)");
    auto create = reinterpret_cast<CreateEnvironmentFunction>(GetProcAddress(loader, "CreateCoreWebView2EnvironmentWithOptions"));
    if (!create) return fail("WebView2Loader.dll has no CreateCoreWebView2EnvironmentWithOptions");

    auto options = Make<CoreWebView2EnvironmentOptions>();
    ComPtr<ICoreWebView2EnvironmentOptions4> options4;
    if (FAILED(options.As(&options4))) return fail("WebView2 SDK without custom scheme support");
    auto registration = Make<CoreWebView2CustomSchemeRegistration>(g_scheme.c_str());
    registration->put_TreatAsSecure(TRUE);
    registration->put_HasAuthorityComponent(TRUE);
    // Any page may send requests; the host checks the Origin header of every IPC call itself.
    const wchar_t *origins[] = {L"*"};
    registration->SetAllowedOrigins(1, origins);
    ICoreWebView2CustomSchemeRegistration *registrations[] = {registration.Get()};
    options4->SetCustomSchemeRegistrations(1, registrations);

    // Own user data folder per app, under %LOCALAPPDATA%\Wings\<exe name>.
    wchar_t exe[MAX_PATH];
    GetModuleFileNameW(nullptr, exe, MAX_PATH);
    std::wstring name = PathFindFileNameW(exe);
    wchar_t local[MAX_PATH];
    DWORD length = GetEnvironmentVariableW(L"LOCALAPPDATA", local, MAX_PATH);
    std::wstring userData = length > 0 ? std::wstring(local) + L"\\Wings\\" + name : std::wstring();

    HRESULT result = create(
        nullptr, userData.empty() ? nullptr : userData.c_str(), options.Get(),
        Callback<ICoreWebView2CreateCoreWebView2EnvironmentCompletedHandler>(
            [](HRESULT error, ICoreWebView2Environment *environment) -> HRESULT {
                if (FAILED(error) || !environment) {
                    report("CreateCoreWebView2Environment (is the WebView2 Runtime installed?)", error);
                    PostQuitMessage(1);
                    return S_OK;
                }
                g_environment = environment;
                for (WingsWinWindow *window : g_waiting) {
                    if (!window->closed) attach_webview(window);
                }
                g_waiting.clear();
                return S_OK;
            }).Get());
    if (FAILED(result)) {
        char message[128];
        std::snprintf(message, sizeof message, "CreateCoreWebView2EnvironmentWithOptions failed (0x%08lx)", static_cast<unsigned long>(result));
        return fail(message);
    }
    return 0;
}

void wings_win_run(void) {
    HANDLE queue = static_cast<HANDLE>(_dispatch_get_main_queue_handle_4CF());
    _dispatch_main_queue_callback_4CF(nullptr); // work queued before the loop started
    for (;;) {
        DWORD woke = MsgWaitForMultipleObjectsEx(queue ? 1 : 0, queue ? &queue : nullptr, INFINITE, QS_ALLINPUT, MWMO_INPUTAVAILABLE);
        if (queue && woke == WAIT_OBJECT_0) _dispatch_main_queue_callback_4CF(nullptr);
        MSG message;
        while (PeekMessageW(&message, nullptr, 0, 0, PM_REMOVE)) {
            if (message.message == WM_QUIT) {
                remove_tray_icon();
                return;
            }
            TranslateMessage(&message);
            DispatchMessageW(&message);
        }
    }
}

void wings_win_quit(void) { PostQuitMessage(0); }

void wings_win_open_url(const char *url) {
    std::wstring wide = widen(url);
    ShellExecuteW(nullptr, L"open", wide.c_str(), nullptr, nullptr, SW_SHOWNORMAL);
}

void wings_win_free(void *pointer) { std::free(pointer); }

void wings_win_menus_reset(void) { g_menus.clear(); }

void wings_win_menus_add_menu(const char *title) { g_menus.push_back(Menu{widen(title), {}}); }

void wings_win_menus_add_item(const char *title, int command, unsigned virtual_key, int modifiers) {
    if (g_menus.empty() || command <= 0) return;
    g_menus.back().items.push_back(MenuItem{widen(title), command, virtual_key, modifiers});
}

void wings_win_menus_add_separator(void) {
    if (!g_menus.empty()) g_menus.back().items.push_back(MenuItem{});
}

void wings_win_menus_set_handler(void *context, void (*handler)(void *, int)) {
    g_menu_context = context;
    g_menu_handler = handler;
}

WingsWinWindow *wings_win_window_new(const WingsWinWindowOptions *options, WingsWinCallbacks callbacks) {
    auto *window = new WingsWinWindow();
    window->callbacks = callbacks;
    window->bridge_script = widen(options->bridge_script);
    window->developer_tools = options->developer_tools != 0;
    window->transparent = options->transparent != 0;
    window->min_width = options->min_width;
    window->min_height = options->min_height;

    DWORD style = WS_OVERLAPPEDWINDOW;
    if (!options->resizable) style &= ~(WS_THICKFRAME | WS_MAXIMIZEBOX);
    HMENU menu = build_menu_bar();
    RECT frame{0, 0, options->width, options->height};
    AdjustWindowRectEx(&frame, style, menu != nullptr, 0);
    std::wstring title = widen(options->title);
    window->hwnd = CreateWindowExW(
        0, kWindowClass, title.c_str(), style, CW_USEDEFAULT, CW_USEDEFAULT,
        frame.right - frame.left, frame.bottom - frame.top, nullptr, menu, GetModuleHandleW(nullptr), window);
    if (!window->hwnd) {
        report("CreateWindowExW", HRESULT_FROM_WIN32(GetLastError()));
        delete window;
        return nullptr;
    }
    ++g_open_windows;
    ShowWindow(window->hwnd, SW_SHOW);
    UpdateWindow(window->hwnd);
    if (g_environment) attach_webview(window);
    else g_waiting.push_back(window);
    return window;
}

void wings_win_window_navigate(WingsWinWindow *window, const char *url) {
    std::wstring wide = widen(url);
    window->requested_url = wide;
    if (window->webview) window->webview->Navigate(wide.c_str());
    else window->pending_url = wide;
}

void wings_win_window_run_script(WingsWinWindow *window, const char *script) {
    if (!window->webview) return;
    std::wstring wide = widen(script);
    window->webview->ExecuteScript(wide.c_str(), nullptr);
}

void wings_win_window_editing_command(WingsWinWindow *window, const char *command) {
    if (!window->webview) return;
    // A key event carrying an editor command, sent through the DevTools protocol: Chromium runs it as
    // coming from a key binding, so Paste may read the clipboard (document.execCommand may not).
    std::wstring name;
    for (const char *c = command; *c; ++c) {
        if (!((*c >= 'A' && *c <= 'Z') || (*c >= 'a' && *c <= 'z'))) return;
        name += static_cast<wchar_t>(*c);
    }
    std::wstring down = L"{\"type\":\"rawKeyDown\",\"commands\":[\"" + name + L"\"]}";
    auto ignore = [] {
        return Callback<ICoreWebView2CallDevToolsProtocolMethodCompletedHandler>(
            [](HRESULT result, LPCWSTR) -> HRESULT {
                if (FAILED(result)) report("Input.dispatchKeyEvent", result);
                return S_OK;
            });
    };
    window->webview->CallDevToolsProtocolMethod(L"Input.dispatchKeyEvent", down.c_str(), ignore().Get());
    window->webview->CallDevToolsProtocolMethod(L"Input.dispatchKeyEvent", L"{\"type\":\"keyUp\"}", ignore().Get());
}

void wings_win_window_reload(WingsWinWindow *window) {
    if (window->webview) window->webview->Reload();
}

void wings_win_window_set_title(WingsWinWindow *window, const char *title) {
    std::wstring wide = widen(title);
    SetWindowTextW(window->hwnd, wide.c_str());
}

char *wings_win_window_title(WingsWinWindow *window) {
    int length = GetWindowTextLengthW(window->hwnd);
    std::wstring title(static_cast<size_t>(length) + 1, L'\0');
    GetWindowTextW(window->hwnd, &title[0], length + 1);
    return duplicate(narrow(title.c_str()));
}

char *wings_win_window_url(WingsWinWindow *window) {
    if (!window->webview) return duplicate(narrow(window->requested_url.c_str()));
    LPWSTR source = nullptr;
    window->webview->get_Source(&source);
    std::string url = take(source);
    if ((url.empty() || url == "about:blank") && !window->requested_url.empty()) url = narrow(window->requested_url.c_str());
    return duplicate(url);
}

int wings_win_window_is_active(WingsWinWindow *window) {
    return GetForegroundWindow() == window->hwnd ? 1 : 0;
}

void wings_win_window_client_size(WingsWinWindow *window, int *width, int *height) {
    RECT bounds;
    GetClientRect(window->hwnd, &bounds);
    *width = bounds.right - bounds.left;
    *height = bounds.bottom - bounds.top;
}

void wings_win_window_focus(WingsWinWindow *window) {
    ShowWindow(window->hwnd, SW_SHOWNORMAL);
    SetForegroundWindow(window->hwnd);
    if (window->controller) window->controller->MoveFocus(COREWEBVIEW2_MOVE_FOCUS_REASON_PROGRAMMATIC);
}

void wings_win_window_minimize(WingsWinWindow *window) { ShowWindow(window->hwnd, SW_MINIMIZE); }

void wings_win_window_close(WingsWinWindow *window) { PostMessageW(window->hwnd, WM_CLOSE, 0, 0); }

namespace {

std::vector<std::string> split(const std::string &text, char separator) {
    std::vector<std::string> parts;
    size_t start = 0;
    for (;;) {
        size_t end = text.find(separator, start);
        parts.push_back(text.substr(start, end == std::string::npos ? end : end - start));
        if (end == std::string::npos) return parts;
        start = end + 1;
    }
}

void append_path(std::string &paths, IShellItem *item) {
    LPWSTR path = nullptr;
    if (FAILED(item->GetDisplayName(SIGDN_FILESYSPATH, &path))) return;
    if (!paths.empty()) paths += '\n';
    paths += take(path);
}

/// Runs the dialog and returns the chosen paths, one per line; empty if cancelled.
std::string run_file_dialog(HWND owner, int mode, const std::wstring &title, const std::wstring &name, const std::string &filters) {
    ComPtr<IFileDialog> dialog;
    HRESULT result = CoCreateInstance(mode == 3 ? CLSID_FileSaveDialog : CLSID_FileOpenDialog, nullptr,
                                      CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&dialog));
    if (FAILED(result)) {
        report("CoCreateInstance(IFileDialog)", result);
        return std::string();
    }
    FILEOPENDIALOGOPTIONS options = 0;
    dialog->GetOptions(&options);
    options |= FOS_FORCEFILESYSTEM;
    if (mode == 1) options |= FOS_ALLOWMULTISELECT;
    if (mode == 2) options |= FOS_PICKFOLDERS;
    dialog->SetOptions(options);
    if (!title.empty()) dialog->SetTitle(title.c_str());
    if (!name.empty()) dialog->SetFileName(name.c_str());

    std::vector<std::wstring> texts; // name, pattern, name, pattern …
    std::wstring extension;
    if (mode != 2 && !filters.empty()) {
        for (const std::string &line : split(filters, '\n')) {
            std::vector<std::string> fields = split(line, '\t');
            std::wstring pattern;
            for (size_t i = 1; i < fields.size(); i++) pattern += (i > 1 ? L";*." : L"*.") + widen(fields[i].c_str());
            if (pattern.empty()) continue;
            if (extension.empty()) extension = widen(fields[1].c_str());
            texts.push_back(widen(fields[0].c_str()));
            texts.push_back(pattern);
        }
    }
    std::vector<COMDLG_FILTERSPEC> specs;
    for (size_t i = 0; i < texts.size(); i += 2) specs.push_back(COMDLG_FILTERSPEC{texts[i].c_str(), texts[i + 1].c_str()});
    if (!specs.empty()) dialog->SetFileTypes(static_cast<UINT>(specs.size()), specs.data());
    if (mode == 3 && !extension.empty()) dialog->SetDefaultExtension(extension.c_str());

    std::string paths;
    if (FAILED(dialog->Show(owner))) return paths; // also when cancelled
    if (mode == 1) {
        ComPtr<IFileOpenDialog> open;
        ComPtr<IShellItemArray> items;
        DWORD count = 0;
        if (FAILED(dialog.As(&open)) || FAILED(open->GetResults(&items)) || FAILED(items->GetCount(&count))) return paths;
        for (DWORD i = 0; i < count; i++) {
            ComPtr<IShellItem> item;
            if (SUCCEEDED(items->GetItemAt(i, &item))) append_path(paths, item.Get());
        }
    } else {
        ComPtr<IShellItem> item;
        if (SUCCEEDED(dialog->GetResult(&item))) append_path(paths, item.Get());
    }
    return paths;
}

} // namespace

void wings_win_file_dialog(WingsWinWindow *window, int mode, const char *title, const char *name, const char *filters,
                           void (*done)(const char *, void *), void *data) {
    HWND owner = window->hwnd;
    std::thread([owner, mode, title = widen(title), name = widen(name), filters = std::string(filters ? filters : ""), done, data] {
        HRESULT com = CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED | COINIT_DISABLE_OLE1DDE);
        std::string paths = run_file_dialog(owner, mode, title, name, filters);
        if (SUCCEEDED(com)) CoUninitialize();
        done(paths.empty() ? nullptr : paths.c_str(), data);
    }).detach();
}

void wings_win_message_dialog(WingsWinWindow *window, const char *title, const char *message, int style, int question,
                              void (*done)(int, void *), void *data) {
    HWND owner = window->hwnd;
    UINT flags = (question ? MB_OKCANCEL : MB_OK) | (style == 2 ? MB_ICONERROR : style == 1 ? MB_ICONWARNING : MB_ICONINFORMATION);
    std::thread([owner, title = widen(title), message = widen(message), flags, done, data] {
        done(MessageBoxW(owner, message.c_str(), title.c_str(), flags) == IDOK ? 1 : 0, data);
    }).detach();
}

int wings_win_close_dialog(int ok) {
    struct Search { WPARAM button; int found; } search{static_cast<WPARAM>(ok ? IDOK : IDCANCEL), 0};
    EnumWindows([](HWND hwnd, LPARAM parameter) -> BOOL {
        DWORD process = 0;
        GetWindowThreadProcessId(hwnd, &process);
        wchar_t name[16] = {};
        // "#32770" is the window class of all system dialogs, message boxes included.
        if (process != GetCurrentProcessId() || !IsWindowVisible(hwnd) || !GetClassNameW(hwnd, name, 16) ||
            wcscmp(name, L"#32770") != 0) return TRUE;
        Search *search = reinterpret_cast<Search *>(parameter);
        // The only button of an MB_OK message box has the id IDCANCEL (so that Esc closes it).
        WPARAM button = search->button == IDOK && !GetDlgItem(hwnd, IDOK) ? IDCANCEL : search->button;
        if (PostMessageW(hwnd, WM_COMMAND, button, 0)) search->found++;
        return TRUE;
    }, reinterpret_cast<LPARAM>(&search));
    return search.found > 0 ? 1 : 0;
}

namespace {

/// Another program may hold the clipboard for a moment.
bool open_clipboard() {
    for (int attempt = 0; attempt < 10; attempt++) {
        if (OpenClipboard(nullptr)) return true;
        Sleep(10);
    }
    return false;
}

} // namespace

char *wings_win_clipboard_read(void) {
    if (!open_clipboard()) return nullptr;
    char *text = nullptr;
    if (HANDLE handle = GetClipboardData(CF_UNICODETEXT)) {
        if (const wchar_t *wide = static_cast<const wchar_t *>(GlobalLock(handle))) {
            text = duplicate(narrow(wide));
            GlobalUnlock(handle);
        }
    }
    CloseClipboard();
    return text;
}

void wings_win_clipboard_write(const char *text) {
    std::wstring wide = widen(text);
    size_t bytes = (wide.size() + 1) * sizeof(wchar_t);
    HGLOBAL memory = GlobalAlloc(GMEM_MOVEABLE, bytes);
    if (!memory) return;
    std::memcpy(GlobalLock(memory), wide.c_str(), bytes);
    GlobalUnlock(memory);
    // The clipboard owns the memory only if SetClipboardData succeeds.
    bool stored = false;
    if (open_clipboard()) {
        EmptyClipboard();
        stored = SetClipboardData(CF_UNICODETEXT, memory) != nullptr;
        CloseClipboard();
    }
    if (!stored) GlobalFree(memory);
}

const char *wings_win_request_method(WingsWinRequest *request) { return request->method.c_str(); }
const char *wings_win_request_url(WingsWinRequest *request) { return request->url.c_str(); }
const char *wings_win_request_headers(WingsWinRequest *request) { return request->headers.c_str(); }

size_t wings_win_request_body(WingsWinRequest *request, const uint8_t **bytes) {
    *bytes = request->body.empty() ? nullptr : request->body.data();
    return request->body.size();
}

void wings_win_request_respond(WingsWinRequest *request, int status, const char *headers, const uint8_t *body, size_t length) {
    if (g_environment) {
        ComPtr<IStream> stream;
        stream.Attach(SHCreateMemStream(body, static_cast<UINT>(length)));
        std::wstring wideHeaders = widen(headers);
        ComPtr<ICoreWebView2WebResourceResponse> response;
        if (SUCCEEDED(g_environment->CreateWebResourceResponse(stream.Get(), status, status < 400 ? L"OK" : L"Error", wideHeaders.c_str(), &response))) {
            request->args->put_Response(response.Get());
        }
    }
    if (request->deferral) request->deferral->Complete();
    delete request;
}

} // extern "C"
#endif
