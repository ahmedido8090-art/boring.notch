"""Mouse and keyboard from the Mac, played on this PC with SendInput. Keys arrive by neutral name (see RemoteInput.swift)."""
import ctypes
import json
import logging
import threading
from ctypes import wintypes

log = logging.getLogger("bn")
user32 = ctypes.windll.user32

INPUT_MOUSE, INPUT_KEYBOARD = 0, 1
MOUSEEVENTF_MOVE, MOUSEEVENTF_ABSOLUTE = 0x0001, 0x8000
MOUSEEVENTF_WHEEL, MOUSEEVENTF_HWHEEL = 0x0800, 0x1000
BUTTONS = {0: (0x0002, 0x0004), 1: (0x0008, 0x0010), 2: (0x0020, 0x0040)}  # down, up
KEYEVENTF_EXTENDEDKEY, KEYEVENTF_KEYUP = 0x0001, 0x0002

ULONG_PTR = ctypes.c_size_t


class MOUSEINPUT(ctypes.Structure):
    _fields_ = [("dx", wintypes.LONG), ("dy", wintypes.LONG), ("mouseData", wintypes.DWORD), ("dwFlags", wintypes.DWORD),
                ("time", wintypes.DWORD), ("dwExtraInfo", ULONG_PTR)]


class KEYBDINPUT(ctypes.Structure):
    _fields_ = [("wVk", wintypes.WORD), ("wScan", wintypes.WORD), ("dwFlags", wintypes.DWORD), ("time", wintypes.DWORD),
                ("dwExtraInfo", ULONG_PTR)]


class HARDWAREINPUT(ctypes.Structure):
    _fields_ = [("uMsg", wintypes.DWORD), ("wParamL", wintypes.WORD), ("wParamH", wintypes.WORD)]


class INPUT(ctypes.Structure):
    class _U(ctypes.Union):
        _fields_ = [("mi", MOUSEINPUT), ("ki", KEYBDINPUT), ("hi", HARDWAREINPUT)]
    _anonymous_ = ("u",)
    _fields_ = [("type", wintypes.DWORD), ("u", _U)]


# name -> Windows virtual key. "primary" is Ctrl and "secondary" is the Windows key.
VK = {"enter": 0x0D, "tab": 0x09, "space": 0x20, "backspace": 0x08, "escape": 0x1B, "delete": 0x2E, "home": 0x24, "end": 0x23,
      "pageup": 0x21, "pagedown": 0x22, "left": 0x25, "up": 0x26, "right": 0x27, "down": 0x28, "shift": 0x10, "primary": 0x11,
      "alt": 0x12, "secondary": 0x5B, "capslock": 0x14, ";": 0xBA, "=": 0xBB, ",": 0xBC, "-": 0xBD, ".": 0xBE, "/": 0xBF,
      "`": 0xC0, "[": 0xDB, "\\": 0xDC, "]": 0xDD, "'": 0xDE, "numenter": 0x0D}
for i in range(26):
    VK[chr(97 + i)] = 0x41 + i
for i in range(10):
    VK[str(i)] = 0x30 + i
for i in range(1, 13):
    VK[f"f{i}"] = 0x6F + i
EXTENDED = {0x25, 0x26, 0x27, 0x28, 0x24, 0x23, 0x21, 0x22, 0x2E, 0x5B}


class InputInjector:
    def __init__(self, app):
        self.app = app
        self.held_keys = set()
        self.held_buttons = set()
        self.lock = threading.Lock()

    def _send(self, *inputs):
        arr = (INPUT * len(inputs))(*inputs)
        user32.SendInput(len(inputs), arr, ctypes.sizeof(INPUT))

    def _mouse(self, flags, dx=0, dy=0, data=0):
        i = INPUT(type=INPUT_MOUSE)
        i.mi = MOUSEINPUT(dx, dy, data, flags, 0, 0)
        return i

    def _key(self, vk, up):
        flags = (KEYEVENTF_EXTENDEDKEY if vk in EXTENDED else 0) | (KEYEVENTF_KEYUP if up else 0)
        i = INPUT(type=INPUT_KEYBOARD)
        i.ki = KEYBDINPUT(vk, 0, flags, 0, 0)
        return i

    def on_input(self, session, payload):
        if self.app.paused or not self.app.allow_control:
            return
        try:
            events = json.loads(payload.decode())
        except ValueError:
            return
        if not isinstance(events, list) or len(events) > 400:
            return
        with self.lock:
            for e in events:
                try:
                    self.apply(e)
                except Exception:
                    log.exception("bad input event")

    def apply(self, e):
        action = e.get("action")
        if action == "move":
            x, y = float(e["x"]), float(e["y"])
            self._send(self._mouse(MOUSEEVENTF_MOVE | MOUSEEVENTF_ABSOLUTE, int(min(1, max(0, x)) * 65535), int(min(1, max(0, y)) * 65535)))
        elif action in ("down", "up"):
            button = int(e.get("button", 0))
            if button not in BUTTONS:
                return
            if "x" in e and "y" in e:
                self._send(self._mouse(MOUSEEVENTF_MOVE | MOUSEEVENTF_ABSOLUTE, int(min(1, max(0, float(e["x"]))) * 65535), int(min(1, max(0, float(e["y"]))) * 65535)))
            self._send(self._mouse(BUTTONS[button][0 if action == "down" else 1]))
            (self.held_buttons.add if action == "down" else self.held_buttons.discard)(button)
        elif action == "scroll":
            dy, dx = float(e.get("dy", 0)), float(e.get("dx", 0))
            if dy:
                self._send(self._mouse(MOUSEEVENTF_WHEEL, data=ctypes.c_uint32(int(dy * 120)).value))
            if dx:
                self._send(self._mouse(MOUSEEVENTF_HWHEEL, data=ctypes.c_uint32(int(dx * 120)).value))
        elif action == "key":
            vk = VK.get(str(e.get("key", "")).lower())
            if vk is None:
                return
            pressed = bool(e.get("pressed", True))
            self._send(self._key(vk, not pressed))
            (self.held_keys.add if pressed else self.held_keys.discard)(vk)
        elif action == "release":
            self.release_all()

    def release_all(self):
        for vk in list(self.held_keys):
            self._send(self._key(vk, True))
        for button in list(self.held_buttons):
            self._send(self._mouse(BUTTONS[button][1]))
        self.held_keys.clear()
        self.held_buttons.clear()

    def on_connect(self, session):
        pass

    def on_disconnect(self):
        with self.lock:
            self.release_all()
