/*
 * Minimal headless TabTip.exe bridge for Wine Wayland.
 *
 * Windows touch-aware apps (such as VirtualDJ) launch TabTip.exe when a text
 * field receives focus, check visibility via IFrameworkInputPane or
 * FindWindowW("OSKMainClass"), and send WM_CLOSE to IPTip_Main_Window (or
 * OSKMainClass) when the field loses focus. Creating both invisible windows
 * and forwarding show/hide transitions to winewayland.drv lets the Wayland
 * compositor show/hide its virtual keyboard only while editing text.
 */
#define WIN32_LEAN_AND_MEAN
#include <windows.h>

#define WM_WAYLAND_SET_TEXT_INPUT 0x80001004u /* WM_WINE_FIRST_DRIVER_MSG + 4 */
#define WM_TABTIP_UPDATE_TARGET   (WM_APP + 1)
#define WATCHDOG_TIMER_ID         1

static const WCHAR IPTIP_CLASS[] = L"IPTip_Main_Window";
static const WCHAR OSK_CLASS[]   = L"OSKMainClass";

static HWND g_target;
static HWND g_iptip_hwnd;
static HWND g_osk_hwnd;
static BOOL g_closing;

static void notify_text_input(HWND hwnd, BOOL enable)
{
    if (hwnd && IsWindow(hwnd))
        PostMessageW(hwnd, WM_WAYLAND_SET_TEXT_INPUT, enable ? 1 : 0, 0);
}

static void close_all(void)
{
    HWND fg;

    if (g_closing) return;
    g_closing = TRUE;

    fg = GetForegroundWindow();
    notify_text_input(g_target, FALSE);
    if (fg && fg != g_target)
        notify_text_input(fg, FALSE);

    if (g_osk_hwnd)
    {
        HWND h = g_osk_hwnd;
        g_osk_hwnd = NULL;
        DestroyWindow(h);
    }
    if (g_iptip_hwnd)
    {
        HWND h = g_iptip_hwnd;
        g_iptip_hwnd = NULL;
        DestroyWindow(h);
    }
    PostQuitMessage(0);
}

static LRESULT CALLBACK tabtip_wndproc(HWND hwnd, UINT msg, WPARAM wparam, LPARAM lparam)
{
    switch (msg)
    {
    case WM_TABTIP_UPDATE_TARGET:
        if (wparam) g_target = (HWND)wparam;
        return 0;

    case WM_TIMER:
        if (wparam == WATCHDOG_TIMER_ID && g_target && !IsWindow(g_target))
            close_all();
        return 0;

    case WM_CLOSE:
        close_all();
        return 0;

    case WM_DESTROY:
        if (hwnd == g_iptip_hwnd) g_iptip_hwnd = NULL;
        if (hwnd == g_osk_hwnd) g_osk_hwnd = NULL;
        if (!g_iptip_hwnd && !g_osk_hwnd) PostQuitMessage(0);
        return 0;
    }

    return DefWindowProcW(hwnd, msg, wparam, lparam);
}

int WINAPI WinMain(HINSTANCE hinst, HINSTANCE hprev, LPSTR cmdline, int show)
{
    HWND fg = GetForegroundWindow();
    HWND existing = FindWindowW(IPTIP_CLASS, NULL);
    WNDCLASSW wc = {0};
    MSG msg;

    if (existing)
    {
        if (fg) PostMessageW(existing, WM_TABTIP_UPDATE_TARGET, (WPARAM)fg, 0);
        notify_text_input(fg, TRUE);
        return 0;
    }

    wc.lpfnWndProc = tabtip_wndproc;
    wc.hInstance = hinst;
    wc.lpszClassName = IPTIP_CLASS;
    if (!RegisterClassW(&wc))
        return 1;

    wc.lpszClassName = OSK_CLASS;
    if (!RegisterClassW(&wc))
        return 1;

    g_iptip_hwnd = CreateWindowExW(WS_EX_NOACTIVATE | WS_EX_TOOLWINDOW,
                                   IPTIP_CLASS, L"", WS_POPUP,
                                   0, 0, 0, 0, NULL, NULL, hinst, NULL);
    g_osk_hwnd = CreateWindowExW(WS_EX_NOACTIVATE | WS_EX_TOOLWINDOW,
                                 OSK_CLASS, L"", WS_POPUP,
                                 0, 0, 0, 0, NULL, NULL, hinst, NULL);
    if (!g_iptip_hwnd || !g_osk_hwnd)
    {
        close_all();
        return 1;
    }

    g_target = fg;
    notify_text_input(fg, TRUE);
    SetTimer(g_iptip_hwnd, WATCHDOG_TIMER_ID, 1000, NULL);

    while (GetMessageW(&msg, NULL, 0, 0) > 0)
    {
        TranslateMessage(&msg);
        DispatchMessageW(&msg);
    }

    return 0;
}
