"""Shared text clipboard, and power commands, for the link."""
import ctypes
import json
import logging
import subprocess
import threading
import time
from ctypes import wintypes

log = logging.getLogger("bn")
user32 = ctypes.windll.user32
kernel32 = ctypes.windll.kernel32

user32.OpenClipboard.argtypes = [wintypes.HWND]
user32.GetClipboardData.argtypes = [wintypes.UINT]
user32.GetClipboardData.restype = wintypes.HANDLE
user32.SetClipboardData.argtypes = [wintypes.UINT, wintypes.HANDLE]
user32.SetClipboardData.restype = wintypes.HANDLE
user32.RegisterClipboardFormatW.argtypes = [wintypes.LPCWSTR]
user32.IsClipboardFormatAvailable.argtypes = [wintypes.UINT]
kernel32.GlobalAlloc.argtypes = [wintypes.UINT, ctypes.c_size_t]
kernel32.GlobalAlloc.restype = wintypes.HGLOBAL
kernel32.GlobalLock.argtypes = [wintypes.HGLOBAL]
kernel32.GlobalLock.restype = wintypes.LPVOID
kernel32.GlobalUnlock.argtypes = [wintypes.HGLOBAL]

CF_UNICODETEXT = 13
GMEM_MOVEABLE = 0x0002
MAX_LENGTH = 100_000
# Password managers set these formats on what they copy; clipboard tools are meant to leave it alone.
SECRET_FORMATS = [user32.RegisterClipboardFormatW(n) for n in
                  ("ExcludeClipboardContentFromMonitorProcessing", "CanIncludeInClipboardHistory", "CanUploadToCloudClipboard")]


def _open():
    for _ in range(10):
        if user32.OpenClipboard(None):
            return True
        time.sleep(0.02)
    return False


def read_text():
    """Returns (text or None, secret flag)."""
    if not _open():
        return None, False
    try:
        secret = bool(user32.IsClipboardFormatAvailable(SECRET_FORMATS[0]))
        if not user32.IsClipboardFormatAvailable(CF_UNICODETEXT):
            return None, secret
        handle = user32.GetClipboardData(CF_UNICODETEXT)
        if not handle:
            return None, secret
        pointer = kernel32.GlobalLock(handle)
        if not pointer:
            return None, secret
        try:
            return ctypes.wstring_at(pointer), secret
        finally:
            kernel32.GlobalUnlock(handle)
    finally:
        user32.CloseClipboard()


def write_text(text):
    data = (text + "\0").encode("utf-16-le")
    handle = kernel32.GlobalAlloc(GMEM_MOVEABLE, len(data))
    pointer = kernel32.GlobalLock(handle)
    ctypes.memmove(pointer, data, len(data))
    kernel32.GlobalUnlock(handle)
    if not _open():
        return False
    try:
        user32.EmptyClipboard()
        return bool(user32.SetClipboardData(CF_UNICODETEXT, handle))
    finally:
        user32.CloseClipboard()


class ClipboardSync:
    def __init__(self, app):
        self.app = app
        self.last_seq = user32.GetClipboardSequenceNumber()
        self.running = False

    @property
    def share(self):
        return self.app.settings.get("clipboard", True)

    def on_connect(self, session):
        self.last_seq = user32.GetClipboardSequenceNumber()  # what was copied before connecting stays private
        self.running = True
        threading.Thread(target=self.watch, args=(session,), daemon=True).start()

    def on_disconnect(self):
        self.running = False

    def watch(self, session):
        while self.running and session.alive:
            seq = user32.GetClipboardSequenceNumber()
            if seq != self.last_seq:
                self.last_seq = seq
                if self.share and not self.app.paused:
                    text, secret = read_text()
                    if text and not secret and len(text) <= MAX_LENGTH:
                        session.send_json("clipboard", {"text": text})
            time.sleep(0.3)

    def on_clipboard(self, session, payload):
        if not self.share or self.app.paused:
            return
        try:
            text = json.loads(payload.decode()).get("text")
        except ValueError:
            return
        if isinstance(text, str) and 0 < len(text) <= MAX_LENGTH:
            current, _ = read_text()
            if current != text and write_text(text):
                self.last_seq = user32.GetClipboardSequenceNumber()  # so it isn't sent straight back


class Power:
    """Power commands from the Mac, and a way to send them to it."""

    def __init__(self, app):
        self.app = app

    def on_power(self, session, payload):
        if self.app.paused or not self.app.allow_control:
            return
        try:
            action = json.loads(payload.decode()).get("action")
        except ValueError:
            return
        log.info("power command from the Mac: %s", action)
        if action == "lock":
            user32.LockWorkStation()
        elif action == "sleep":
            # Sleep, not hibernate. (Waking it again needs Wake-on-LAN, which isn't set up.)
            ctypes.windll.powrprof.SetSuspendState(False, False, False)
        elif action == "restart":
            subprocess.Popen(["shutdown", "/r", "/t", "5"], creationflags=0x08000000)
        elif action == "shutdown":
            subprocess.Popen(["shutdown", "/s", "/t", "5"], creationflags=0x08000000)

    def ask_mac(self, action, label):
        """Tray menu: confirm on the PC, then ask the Mac."""
        def run():
            if action in ("restart", "shutdown", "sleep"):
                answer = user32.MessageBoxW(0, f"{label}?", "Boring Notch", 0x04 | 0x20 | 0x10000)  # Yes/No, question
                if answer != 6:
                    return
            session = self.app.session
            if session:
                session.send_json("power", {"action": action})
        threading.Thread(target=run, daemon=True).start()

    def on_connect(self, session):
        pass

    def on_disconnect(self):
        pass

    def menu_items(self):
        return [("Mac: lock", lambda: self.ask_mac("lock", "Lock the Mac")),
                ("Mac: sleep", lambda: self.ask_mac("sleep", "Put the Mac to sleep")),
                ("Mac: restart", lambda: self.ask_mac("restart", "Restart the Mac")),
                ("Mac: shut down", lambda: self.ask_mac("shutdown", "Shut the Mac down"))]
