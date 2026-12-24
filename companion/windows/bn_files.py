"""Files over the link, in both directions. Same rules as the Mac side (Shared/FileTransfer.swift):
64 KB numbered chunks, a SHA-256 at the end, a name that can't leave its folder, and a '.part' file until it checks out."""
import hashlib
import json
import logging
import os
import re
import struct
import threading
import time
import uuid
from pathlib import Path

log = logging.getLogger("bn")
CHUNK = 64 * 1024
MAX_SIZE = 8 * 1024 ** 3
MAX_OFFERS = 4
RESERVED = {"CON", "PRN", "AUX", "NUL"} | {f"COM{i}" for i in range(1, 10)} | {f"LPT{i}" for i in range(1, 10)}


def safe_name(raw: str) -> str:
    name = re.split(r"[\\/]", str(raw))[-1]
    name = "".join(c for c in name if ord(c) >= 32 and c not in '<>:"|?*').strip(" .").replace("..", "_")
    if len(name) > 120:
        stem, ext = os.path.splitext(name)
        name = (stem[:100] + ext) if 0 < len(ext) <= 13 else name[:120]
    if not name:
        return "file"
    if os.path.splitext(name)[0].upper() in RESERVED:
        return "_" + name
    return name


def unique_name(name: str, exists) -> str:
    if not exists(name):
        return name
    stem, ext = os.path.splitext(name)
    n = 1
    while exists(f"{stem} ({n}){ext}"):
        n += 1
    return f"{stem} ({n}){ext}"


def pack_chunk(file_id: int, offset: int, data: bytes) -> bytes:
    return struct.pack(">IQ", file_id, offset) + data


def unpack_chunk(payload: bytes):
    if len(payload) <= 12:
        return None
    file_id, offset = struct.unpack(">IQ", payload[:12])
    return file_id, offset, payload[12:]


def downloads_folder() -> Path:
    return Path(os.environ.get("USERPROFILE", str(Path.home()))) / "Downloads"


class Files:
    """Receives files from the Mac and sends files to it. Progress is kept for the window to show."""

    def __init__(self, app):
        self.app = app
        self.incoming = {}  # id -> dict
        self.lock = threading.Lock()
        self.cancelled = set()
        self.transfer = None  # {"text", "fraction", "done"} for the window
        self.last_received = None
        self.next_id = int(time.time()) % 1_000_000 * 100

    def note(self, text, fraction=None):
        self.transfer = {"text": text, "fraction": fraction, "at": time.time()}

    # -- receiving
    def on_offer(self, session, payload):
        try:
            offer = json.loads(payload.decode())
            file_id, size, name = int(offer["id"]) & 0xFFFFFFFF, int(offer["size"]), safe_name(offer["name"])
        except (ValueError, KeyError, TypeError):
            return

        def refuse(reason):
            session.send_json("fileCancel", {"id": file_id, "reason": reason})

        if self.app.paused or not self.app.allow_files:
            return refuse("off")
        folder = downloads_folder()
        if size < 0 or size > MAX_SIZE or len(self.incoming) >= MAX_OFFERS or file_id in self.incoming:
            return refuse("too big")
        try:
            folder.mkdir(parents=True, exist_ok=True)
            part = folder / f".bn-{uuid.uuid4().hex}.part"
            handle = open(part, "wb")
        except OSError:
            return refuse("can't write")
        self.incoming[file_id] = {"handle": handle, "part": part, "name": name, "size": size, "got": 0, "hash": hashlib.sha256(), "next_note": 0}
        self.note(f"Receiving {name}", 0)

    def on_chunk(self, session, payload):
        chunk = unpack_chunk(payload)
        entry = self.incoming.get(chunk[0]) if chunk else None
        if not entry:
            return
        file_id, offset, data = chunk
        if offset != entry["got"] or entry["got"] + len(data) > entry["size"]:
            return self.abort(session, file_id, "out of order")
        try:
            entry["handle"].write(data)
        except OSError:
            return self.abort(session, file_id, "disk")
        entry["got"] += len(data)
        entry["hash"].update(data)
        if entry["got"] >= entry["next_note"]:
            entry["next_note"] = entry["got"] + 512 * 1024
            self.note(f"Receiving {entry['name']}", entry["got"] / max(1, entry["size"]))

    def on_done(self, session, payload):
        try:
            done = json.loads(payload.decode())
            file_id = int(done["id"]) & 0xFFFFFFFF
            digest = str(done["sha256"]).lower()
        except (ValueError, KeyError, TypeError):
            return
        entry = self.incoming.pop(file_id, None)
        if not entry:
            return
        entry["handle"].close()
        if entry["got"] != entry["size"] or entry["hash"].hexdigest() != digest:
            self.remove(entry["part"])
            self.note(f"{entry['name']} arrived damaged, so it was discarded")
            return self.app.activity(f"{entry['name']} arrived damaged and was discarded")
        folder = entry["part"].parent
        name = unique_name(entry["name"], lambda n: (folder / n).exists())
        try:
            os.replace(entry["part"], folder / name)
        except OSError:
            self.remove(entry["part"])
            return self.note(f"Couldn't save {entry['name']}")
        self.last_received = str(folder / name)
        self.note(f"Received {name} in Downloads")
        self.app.activity(f"Received {name}")
        self.app.notify("File received", f"{name} is in your Downloads folder")

    def on_cancel(self, session, payload):
        try:
            cancel = json.loads(payload.decode())
            file_id = int(cancel["id"]) & 0xFFFFFFFF
        except (ValueError, KeyError, TypeError):
            return
        self.cancelled.add(file_id)
        entry = self.incoming.pop(file_id, None)
        if entry:
            entry["handle"].close()
            self.remove(entry["part"])
            self.note(f"{entry['name']} was cancelled")
        elif cancel.get("reason") == "off":
            self.note("The Mac isn't accepting files")

    def abort(self, session, file_id, reason):
        entry = self.incoming.pop(file_id, None)
        if entry:
            entry["handle"].close()
            self.remove(entry["part"])
        session.send_json("fileCancel", {"id": file_id, "reason": reason})
        self.note(f"A file transfer failed ({reason})")

    @staticmethod
    def remove(path):
        try:
            os.remove(path)
        except OSError:
            pass

    def on_connect(self, session):
        pass

    def on_disconnect(self):
        for entry in list(self.incoming.values()):
            entry["handle"].close()
            self.remove(entry["part"])
        self.incoming.clear()

    # -- sending (called from the window's upload, with a file-like `source`)
    def send(self, name, size, source):
        session = self.app.session
        if not session:
            self.note("Connect to the Mac first")
            return False
        if self.app.paused:
            self.note("Sharing is paused")
            return False
        if size > MAX_SIZE:
            self.note("That file is too big to send")
            return False
        self.next_id += 1
        file_id = self.next_id & 0xFFFFFFFF
        name = safe_name(name)
        session.send_json("fileOffer", {"id": file_id, "name": name, "size": size})
        digest, offset, started = hashlib.sha256(), 0, time.time()
        self.note(f"Sending {name}", 0)
        while True:
            data = source.read(CHUNK)
            if not data:
                break
            if file_id in self.cancelled or not session.alive:
                self.cancelled.discard(file_id)
                self.note(f"Not sent: {name}")
                return False
            digest.update(data)
            if not session.send("fileChunk", pack_chunk(file_id, offset, data)):
                self.note(f"Couldn't send {name}")
                return False
            offset += len(data)
            # Steadier while the Mac is watching this PC: the picture matters more than the file.
            busy = self.app.session is not None and getattr(self.app, "screen_busy", lambda: False)()
            if busy:
                time.sleep(0.02)
            if offset % (CHUNK * 8) == 0:
                self.note(f"Sending {name}", offset / max(1, size))
        session.send_json("fileDone", {"id": file_id, "sha256": digest.hexdigest()})
        self.note(f"Sent {name}")
        self.app.activity(f"Sent {name} to {session.name}")
        return True


def install(app):
    files = Files(app)
    app.files = files
    app.features.append(files)
    app.handlers["fileOffer"] = files.on_offer
    app.handlers["fileChunk"] = files.on_chunk
    app.handlers["fileDone"] = files.on_done
    app.handlers["fileCancel"] = files.on_cancel
    app.menu_items.append(("Send a file to the Mac…", lambda: files.pick_and_send()))

    def pick_and_send():
        # A plain Windows file dialog, run off the tray thread.
        import ctypes
        from ctypes import wintypes

        class OPENFILENAME(ctypes.Structure):
            _fields_ = [("lStructSize", wintypes.DWORD), ("hwndOwner", wintypes.HWND), ("hInstance", wintypes.HINSTANCE), ("lpstrFilter", wintypes.LPCWSTR),
                        ("lpstrCustomFilter", wintypes.LPWSTR), ("nMaxCustFilter", wintypes.DWORD), ("nFilterIndex", wintypes.DWORD),
                        ("lpstrFile", wintypes.LPWSTR), ("nMaxFile", wintypes.DWORD), ("lpstrFileTitle", wintypes.LPWSTR), ("nMaxFileTitle", wintypes.DWORD),
                        ("lpstrInitialDir", wintypes.LPCWSTR), ("lpstrTitle", wintypes.LPCWSTR), ("Flags", wintypes.DWORD), ("nFileOffset", wintypes.WORD),
                        ("nFileExtension", wintypes.WORD), ("lpstrDefExt", wintypes.LPCWSTR), ("lCustData", wintypes.LPARAM), ("lpfnHook", wintypes.LPVOID),
                        ("lpTemplateName", wintypes.LPCWSTR), ("pvReserved", wintypes.LPVOID), ("dwReserved", wintypes.DWORD), ("FlagsEx", wintypes.DWORD)]

        buffer = ctypes.create_unicode_buffer(32768)
        ofn = OPENFILENAME()
        ofn.lStructSize = ctypes.sizeof(OPENFILENAME)
        ofn.lpstrFile = ctypes.cast(buffer, wintypes.LPWSTR)
        ofn.nMaxFile = 32768
        ofn.lpstrTitle = "Send a file to the Mac"
        ofn.Flags = 0x00080000 | 0x00001000 | 0x00000800  # explorer style, file must exist, path must exist
        if ctypes.windll.comdlg32.GetOpenFileNameW(ctypes.byref(ofn)):
            path = Path(buffer.value)
            threading.Thread(target=lambda: files.send(path.name, path.stat().st_size, open(path, "rb")), daemon=True).start()

    files.pick_and_send = lambda: threading.Thread(target=pick_and_send, daemon=True).start()
    app.menu_items[-1] = ("Send a file to the Mac…", files.pick_and_send)
