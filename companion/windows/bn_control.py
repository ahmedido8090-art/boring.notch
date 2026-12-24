"""Control the Mac from the 'My Mac' window: this PC's mouse and keyboard, while that window has focus, are sent over the link.

Low-level hooks see the input before the window does. Clicks and keys inside the window are forwarded and kept from the player
(ffplay would otherwise treat 'q' as quit and space as pause); mouse movement is only forwarded, so the pointer still moves normally.
Alt+Tab, Alt+F4 and the Windows key always pass through, so you can never get stuck in the window.
"""
import ctypes
import logging
import queue
import threading
import time
from ctypes import wintypes

log = logging.getLogger("bn")
user32 = ctypes.windll.user32
kernel32 = ctypes.windll.kernel32

WH_KEYBOARD_LL, WH_MOUSE_LL = 13, 14
WM_KEYDOWN, WM_KEYUP, WM_SYSKEYDOWN, WM_SYSKEYUP = 0x100, 0x101, 0x104, 0x105
WM_MOUSEMOVE, WM_LBUTTONDOWN, WM_LBUTTONUP = 0x200, 0x201, 0x202
WM_RBUTTONDOWN, WM_RBUTTONUP, WM_MBUTTONDOWN, WM_MBUTTONUP = 0x204, 0x205, 0x207, 0x208
WM_MOUSEWHEEL, WM_MOUSEHWHEEL = 0x20A, 0x20E
LLKHF_ALTDOWN = 0x20

# Windows virtual key -> neutral name (the reverse of bn_input.VK). Ctrl is "primary".
NAME = {0x0D: "enter", 0x09: "tab", 0x20: "space", 0x08: "backspace", 0x1B: "escape", 0x2E: "delete", 0x24: "home", 0x23: "end",
        0x21: "pageup", 0x22: "pagedown", 0x25: "left", 0x26: "up", 0x27: "right", 0x28: "down", 0x10: "shift", 0xA0: "shift",
        0xA1: "shift", 0x11: "primary", 0xA2: "primary", 0xA3: "primary", 0x12: "alt", 0xA4: "alt", 0xA5: "alt", 0x14: "capslock",
        0xBA: ";", 0xBB: "=", 0xBC: ",", 0xBD: "-", 0xBE: ".", 0xBF: "/", 0xC0: "`", 0xDB: "[", 0xDC: "\\", 0xDD: "]", 0xDE: "'"}
for _i in range(26):
    NAME[0x41 + _i] = chr(97 + _i)
for _i in range(10):
    NAME[0x30 + _i] = str(_i)
for _i in range(1, 13):
    NAME[0x6F + _i] = f"f{_i}"


class POINT(ctypes.Structure):
    _fields_ = [("x", wintypes.LONG), ("y", wintypes.LONG)]


class MSLLHOOKSTRUCT(ctypes.Structure):
    _fields_ = [("pt", POINT), ("mouseData", wintypes.DWORD), ("flags", wintypes.DWORD), ("time", wintypes.DWORD), ("dwExtraInfo", ctypes.c_size_t)]


class KBDLLHOOKSTRUCT(ctypes.Structure):
    _fields_ = [("vkCode", wintypes.DWORD), ("scanCode", wintypes.DWORD), ("flags", wintypes.DWORD), ("time", wintypes.DWORD), ("dwExtraInfo", ctypes.c_size_t)]


kernel32.GetModuleHandleW.argtypes = [wintypes.LPCWSTR]
kernel32.GetModuleHandleW.restype = wintypes.HMODULE
user32.GetMessageW.argtypes = [ctypes.POINTER(wintypes.MSG), wintypes.HWND, wintypes.UINT, wintypes.UINT]
user32.GetForegroundWindow.restype = wintypes.HWND
user32.IsWindow.argtypes = [wintypes.HWND]
user32.GetClientRect.argtypes = [wintypes.HWND, ctypes.POINTER(wintypes.RECT)]
user32.ClientToScreen.argtypes = [wintypes.HWND, ctypes.POINTER(POINT)]
HOOKPROC = ctypes.WINFUNCTYPE(ctypes.c_ssize_t, ctypes.c_int, wintypes.WPARAM, wintypes.LPARAM)
user32.SetWindowsHookExW.argtypes = [ctypes.c_int, HOOKPROC, wintypes.HINSTANCE, wintypes.DWORD]
user32.SetWindowsHookExW.restype = wintypes.HHOOK
user32.CallNextHookEx.argtypes = [wintypes.HHOOK, ctypes.c_int, wintypes.WPARAM, wintypes.LPARAM]
user32.CallNextHookEx.restype = ctypes.c_ssize_t


def window_for_process(pid):
    """The visible top-level window of a process (the player's)."""
    found = []

    @ctypes.WINFUNCTYPE(wintypes.BOOL, wintypes.HWND, wintypes.LPARAM)
    def each(hwnd, _):
        owner = wintypes.DWORD()
        user32.GetWindowThreadProcessId(hwnd, ctypes.byref(owner))
        if owner.value == pid and user32.IsWindowVisible(hwnd):
            found.append(hwnd)
        return True

    user32.EnumWindows(each, 0)
    return found[0] if found else None


class MacController:
    def __init__(self, app, viewer):
        self.app = app
        self.viewer = viewer
        self.outbox = queue.Queue()
        self.active = False
        self.hwnd = None
        self.hwnd_pid = None
        self.aspect = 1.6  # the Mac's shape; the Mac tells us the real one
        self.hooks = []
        self.keep = []  # callbacks must not be garbage collected
        threading.Thread(target=self.hook_thread, daemon=True).start()
        threading.Thread(target=self.sender_thread, daemon=True).start()
        threading.Thread(target=self.focus_watcher, daemon=True).start()

    # -- which window, and is it in front
    def player_window(self):
        proc = self.viewer.proc
        if proc is None or proc.poll() is not None:
            self.hwnd = self.hwnd_pid = None
            return None
        if self.hwnd_pid != proc.pid or not self.hwnd or not user32.IsWindow(self.hwnd):
            self.hwnd = window_for_process(proc.pid)
            self.hwnd_pid = proc.pid
        return self.hwnd

    def focused(self):
        hwnd = self.player_window()
        return bool(hwnd) and user32.GetForegroundWindow() == hwnd and self.app.session is not None and not self.app.paused

    def video_rect(self, hwnd):
        rect = wintypes.RECT()
        user32.GetClientRect(hwnd, ctypes.byref(rect))
        origin = POINT(0, 0)
        user32.ClientToScreen(hwnd, ctypes.byref(origin))
        width, height = rect.right - rect.left, rect.bottom - rect.top
        if width <= 0 or height <= 0:
            return None
        vw = min(width, height * self.aspect)
        vh = vw / self.aspect
        return origin.x + (width - vw) / 2, origin.y + (height - vh) / 2, vw, vh

    def to_unit(self, hwnd, x, y):
        r = self.video_rect(hwnd)
        if not r:
            return None
        left, top, w, h = r
        if not (left <= x < left + w and top <= y < top + h):
            return None
        return (x - left) / w, (y - top) / h

    # -- the hooks
    def hook_thread(self):
        mouse_cb = HOOKPROC(self.on_mouse)
        key_cb = HOOKPROC(self.on_key)
        self.keep = [mouse_cb, key_cb]
        module = kernel32.GetModuleHandleW(None)
        self.hooks = [user32.SetWindowsHookExW(WH_MOUSE_LL, mouse_cb, module, 0), user32.SetWindowsHookExW(WH_KEYBOARD_LL, key_cb, module, 0)]
        log.info("input hooks installed: %s (error %d)", [bool(h) for h in self.hooks], ctypes.get_last_error() or kernel32.GetLastError())
        msg = wintypes.MSG()
        while user32.GetMessageW(ctypes.byref(msg), None, 0, 0) > 0:
            user32.TranslateMessage(ctypes.byref(msg))
            user32.DispatchMessageW(ctypes.byref(msg))

    def on_mouse(self, code, wparam, lparam):
        try:
            if code >= 0 and self.focused() and self.app.allow_control_mac:
                info = ctypes.cast(lparam, ctypes.POINTER(MSLLHOOKSTRUCT)).contents
                hwnd = self.hwnd
                spot = self.to_unit(hwnd, info.pt.x, info.pt.y)
                if spot:
                    x, y = spot
                    swallow = True
                    if wparam == WM_MOUSEMOVE:
                        self.outbox.put({"action": "move", "x": x, "y": y})
                        swallow = False  # the pointer keeps moving on this PC too
                    elif wparam in (WM_LBUTTONDOWN, WM_LBUTTONUP):
                        self.outbox.put({"action": "down" if wparam == WM_LBUTTONDOWN else "up", "x": x, "y": y, "button": 0})
                    elif wparam in (WM_RBUTTONDOWN, WM_RBUTTONUP):
                        self.outbox.put({"action": "down" if wparam == WM_RBUTTONDOWN else "up", "x": x, "y": y, "button": 1})
                    elif wparam in (WM_MBUTTONDOWN, WM_MBUTTONUP):
                        self.outbox.put({"action": "down" if wparam == WM_MBUTTONDOWN else "up", "x": x, "y": y, "button": 2})
                    elif wparam in (WM_MOUSEWHEEL, WM_MOUSEHWHEEL):
                        delta = ctypes.c_short(info.mouseData >> 16).value / 120.0
                        self.outbox.put({"action": "scroll", "dx": delta if wparam == WM_MOUSEHWHEEL else 0, "dy": delta if wparam == WM_MOUSEWHEEL else 0})
                    else:
                        swallow = False
                    if swallow:
                        return 1
        except Exception:
            log.exception("mouse hook")
        return user32.CallNextHookEx(None, code, wparam, lparam)

    def on_key(self, code, wparam, lparam):
        try:
            if code >= 0 and self.focused() and self.app.allow_control_mac:
                info = ctypes.cast(lparam, ctypes.POINTER(KBDLLHOOKSTRUCT)).contents
                vk, alt = info.vkCode, bool(info.flags & LLKHF_ALTDOWN)
                keep_local = vk in (0x5B, 0x5C) or (alt and vk in (0x09, 0x73))  # Windows key, Alt+Tab, Alt+F4
                name = NAME.get(vk)
                if not keep_local and name:
                    self.outbox.put({"action": "key", "key": name, "pressed": wparam in (WM_KEYDOWN, WM_SYSKEYDOWN)})
                    return 1
        except Exception:
            log.exception("key hook")
        return user32.CallNextHookEx(None, code, wparam, lparam)

    # -- sending
    def sender_thread(self):
        while True:
            first = self.outbox.get()
            batch = [first]
            time.sleep(0.006)
            while True:
                try:
                    event = self.outbox.get_nowait()
                except queue.Empty:
                    break
                if event["action"] == "move" and batch[-1]["action"] == "move":
                    batch[-1] = event  # only the newest position matters
                else:
                    batch.append(event)
            session = self.app.session
            if session:
                session.send_json("input", batch)

    def focus_watcher(self):
        """When the window loses focus (or closes), let go of anything held on the Mac."""
        was = False
        while True:
            now = self.focused()
            if was and not now:
                self.outbox.put({"action": "release"})
            was = now
            time.sleep(0.1)

    def on_status(self, cmd):
        if cmd.get("cmd") == "macInfo" and cmd.get("width") and cmd.get("height"):
            self.aspect = float(cmd["width"]) / float(cmd["height"])
            log.info("Mac screen shape %sx%s", cmd["width"], cmd["height"])
