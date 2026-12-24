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


MAX_IMAGE = 3 * 1024 * 1024
CF_DIB = 8
MAX_HISTORY = 40
MAX_HISTORY_IMAGE_BYTES = 48 * 1024 * 1024


def read_image():
    """A copied picture as PNG bytes, or None."""
    try:
        import io
        from PIL import Image, ImageGrab
        picture = ImageGrab.grabclipboard()
        if not isinstance(picture, Image.Image):
            return None
        out = io.BytesIO()
        picture.save(out, "PNG")
        return out.getvalue()
    except Exception:
        return None


def write_image(png):
    """Puts a PNG on the clipboard as a bitmap (what Paint, Word and most apps read) and as PNG (keeps transparency)."""
    try:
        import io
        from PIL import Image
        picture = Image.open(io.BytesIO(png))
        flat = io.BytesIO()
        picture.convert("RGB").save(flat, "BMP")
        dib = flat.getvalue()[14:]  # a clipboard bitmap is a BMP file without its 14-byte file header
        png_format = user32.RegisterClipboardFormatW("PNG")

        def block(data):
            handle = kernel32.GlobalAlloc(GMEM_MOVEABLE, len(data))
            pointer = kernel32.GlobalLock(handle)
            ctypes.memmove(pointer, data, len(data))
            kernel32.GlobalUnlock(handle)
            return handle

        first, second = block(dib), block(png)
        if not _open():
            return False
        try:
            user32.EmptyClipboard()
            ok = bool(user32.SetClipboardData(CF_DIB, first))
            user32.SetClipboardData(png_format, second)
            return ok
        finally:
            user32.CloseClipboard()
    except Exception:
        log.exception("couldn't put a picture on the clipboard")
        return False


class History:
    """The last things copied on either machine, newest first, so they can be picked up again from the window."""

    def __init__(self):
        self.items = []
        self.lock = threading.Lock()
        self.counter = 0

    def add(self, source, text=None, png=None):
        with self.lock:
            if text is not None and self.items and self.items[0].get("text") == text:
                return
            self.counter += 1
            self.items.insert(0, {"id": self.counter, "source": source, "text": text, "png": png, "time": time.time()})
            del self.items[MAX_HISTORY:]
            # Pictures are the heavy part: keep only as many as fit the budget.
            total = 0
            for item in self.items:
                if item["png"]:
                    total += len(item["png"])
                    if total > MAX_HISTORY_IMAGE_BYTES:
                        item["png"] = None
                        item["gone"] = True

    def listing(self):
        with self.lock:
            return [{"id": i["id"], "source": i["source"], "kind": "image" if (i["png"] or i.get("gone")) and i["text"] is None else "text",
                     "text": (i["text"] or "")[:400], "time": i["time"], "gone": bool(i.get("gone"))} for i in self.items]

    def get(self, item_id):
        with self.lock:
            return next((i for i in self.items if i["id"] == item_id), None)

    def clear(self):
        with self.lock:
            self.items.clear()


class ClipboardSync:
    def __init__(self, app):
        self.app = app
        self.last_seq = user32.GetClipboardSequenceNumber()
        self.running = False
        self.history = History()
        self.pending = None

    @property
    def share(self):
        return self.app.settings.get("clipboard", True)

    def on_connect(self, session):
        self.pending = None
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
                text, secret = read_text()
                png = None if text or secret else read_image()
                if text and not secret and len(text) <= MAX_LENGTH:
                    self.history.add("pc", text=text)
                    if self.share and not self.app.paused:
                        session.send_json("clipboard", {"text": text})
                elif png:
                    self.history.add("pc", png=png)
                    if self.share and not self.app.paused and len(png) <= MAX_IMAGE:
                        self.pending = png
            # A picture is a big message on the shared connection: while a screen is being watched it waits.
            busy = getattr(self.app, "screen_busy", lambda: False)() or (getattr(self.app, "viewer", None) and self.app.viewer.is_open())
            if self.pending and not busy and self.share and not self.app.paused:
                session.send("clipboardImage", self.pending)
                self.pending = None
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
            self.history.add("mac", text=text)
            if current != text and write_text(text):
                self.last_seq = user32.GetClipboardSequenceNumber()  # so it isn't sent straight back

    def on_clipboard_image(self, session, payload):
        if not self.share or self.app.paused or not (0 < len(payload) <= MAX_IMAGE):
            return
        self.history.add("mac", png=bytes(payload))
        if write_image(bytes(payload)):
            self.last_seq = user32.GetClipboardSequenceNumber()

    def copy_back(self, item_id):
        """Puts an older item back on this PC's clipboard (without sending it on to the Mac)."""
        item = self.history.get(item_id)
        if not item:
            return False
        ok = write_text(item["text"]) if item["text"] is not None else bool(item["png"]) and write_image(item["png"])
        if ok:
            self.last_seq = user32.GetClipboardSequenceNumber()
        return ok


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
