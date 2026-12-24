"""The companion's window. A tiny web server on this PC only (127.0.0.1), shown in an Edge app window.

Only this PC can reach it, every request must carry a secret that is new each time the companion starts, and the Host and
Origin headers are checked, so a web page open in a browser can't drive it."""
import json
import logging
import os
import secrets
import socket
import subprocess
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, unquote, urlparse

log = logging.getLogger("bn")
TITLE = "Boring Notch Companion"
EDGE_PATHS = [r"C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe", r"C:\Program Files\Microsoft\Edge\Application\msedge.exe"]
NO_WINDOW = 0x08000000
QUALITIES = ("auto", "sharp", "balanced", "fast")

_state = {"server": None, "port": 0, "token": secrets.token_urlsafe(24), "app": None}


def autostart_state():
    try:
        out = subprocess.run(["schtasks", "/query", "/tn", "BNCompanion", "/fo", "csv", "/nh"], capture_output=True, text=True, creationflags=NO_WINDOW, timeout=10).stdout
        if not out.strip():
            return None
        return "disabled" not in out.lower()
    except Exception:
        return None


def set_autostart(on):
    subprocess.run(["schtasks", "/change", "/tn", "BNCompanion", "/enable" if on else "/disable"], capture_output=True, creationflags=NO_WINDOW, timeout=10)


class Handler(BaseHTTPRequestHandler):
    server_version = "BNCompanion"
    protocol_version = "HTTP/1.1"

    def log_message(self, *args):
        pass

    @property
    def app(self):
        return _state["app"]

    # -- safety
    def allowed(self, need_token=True):
        host = self.headers.get("Host", "")
        if host not in (f"127.0.0.1:{_state['port']}", f"localhost:{_state['port']}"):
            return False
        origin = self.headers.get("Origin")
        if origin and origin not in (f"http://127.0.0.1:{_state['port']}", f"http://localhost:{_state['port']}"):
            return False
        if not need_token:
            return True
        cookie = self.headers.get("Cookie", "")
        return any(part.strip() == f"bn={_state['token']}" for part in cookie.split(";"))

    def reply(self, code, body=b"", content_type="application/json", headers=None):
        if isinstance(body, (dict, list)):
            body = json.dumps(body).encode()
        elif isinstance(body, str):
            body = body.encode()
        self.send_response(code)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("Content-Security-Policy", "default-src 'self'; style-src 'self' 'unsafe-inline'; script-src 'self' 'unsafe-inline'; img-src 'self' data:")
        for k, v in (headers or {}).items():
            self.send_header(k, v)
        self.end_headers()
        self.wfile.write(body)

    # -- routes
    def do_GET(self):
        url = urlparse(self.path)
        if not self.allowed(need_token=False):
            return self.reply(403, {"error": "forbidden"})
        if url.path == "/":
            given = parse_qs(url.query).get("t", [""])[0]
            headers = {}
            if given and secrets.compare_digest(given, _state["token"]):
                headers["Set-Cookie"] = f"bn={_state['token']}; Path=/; HttpOnly; SameSite=Strict"
            elif not self.allowed():
                return self.reply(403, "Open this from the companion's tray icon.", "text/plain")
            from bn_ui_page import PAGE
            return self.reply(200, PAGE, "text/html; charset=utf-8", headers)
        if not self.allowed():
            return self.reply(403, {"error": "forbidden"})
        if url.path == "/api/state":
            return self.reply(200, build_state(self.app))
        if url.path == "/api/clips":
            clip = getattr(self.app, "clip", None)
            return self.reply(200, clip.history.listing() if clip else [])
        if url.path.startswith("/clip/") and url.path.endswith(".png"):
            clip = getattr(self.app, "clip", None)
            try:
                item = clip.history.get(int(url.path[6:-4])) if clip else None
            except ValueError:
                item = None
            if item and item["png"]:
                return self.reply(200, item["png"], "image/png")
            return self.reply(404, {"error": "gone"})
        self.reply(404, {"error": "not found"})

    def do_POST(self):
        url = urlparse(self.path)
        if not self.allowed() or self.headers.get("X-BN") != "1":
            return self.reply(403, {"error": "forbidden"})
        try:
            if url.path == "/api/send":
                return self.upload()
            length = int(self.headers.get("Content-Length", "0"))
            if length > 65536:
                return self.reply(413, {"error": "too large"})
            body = json.loads(self.rfile.read(length) or b"{}")
            result = handle_action(self.app, url.path, body)
            self.reply(200 if result is not None else 404, result if result is not None else {"error": "unknown"})
        except Exception:
            log.exception("window request failed: %s", url.path)
            self.reply(500, {"error": "failed"})

    def upload(self):
        length = int(self.headers.get("Content-Length", "0"))
        name = unquote(self.headers.get("X-Name", "file"))
        remaining = length

        class Source:
            def read(_, n):
                nonlocal remaining
                if remaining <= 0:
                    return b""
                data = self.rfile.read(min(n, remaining))
                remaining -= len(data)
                return data

        files = getattr(self.app, "files", None)
        if not files:
            return self.reply(503, {"error": "files unavailable"})
        ok = files.send(name, length, Source())
        while remaining > 0:  # drain what wasn't read, so the connection stays usable
            if not self.rfile.read(min(65536, remaining)):
                break
            remaining -= 65536
        self.reply(200, {"ok": bool(ok)})


class LocalServer(ThreadingHTTPServer):
    daemon_threads = True

    def server_bind(self):
        # The standard server looks up its own host name here, which can stall for seconds. Not needed for 127.0.0.1.
        self.socket.bind(self.server_address)
        self.server_address = self.socket.getsockname()
        self.server_name, self.server_port = "127.0.0.1", self.server_address[1]


def build_state(app):
    session = app.session
    files = getattr(app, "files", None)
    viewer = getattr(app, "viewer", None)
    clip_on = app.settings.get("clipboard", True)
    return {
        "pc": socket.gethostname(),
        "connected": session is not None,
        "mac": session.name if session else None,
        "since": app.connected_since,
        "now": time.time(),
        "paused": app.paused,
        "allowControl": app.allow_control,
        "allowControlMac": app.allow_control_mac,
        "clipboard": clip_on,
        "sound": app.settings.get("sound", True),
        "allowFiles": app.allow_files,
        "quality": app.quality,
        "macWatchingThis": bool(getattr(app, "screen_busy", lambda: False)()),
        "watchingMac": bool(viewer and viewer.is_open()),
        "pairing": {"open": app.pairing.is_open(), "code": app.pairing.code if app.pairing.is_open() else None, "expires": app.pairing.expires,
                    "locked": time.time() < app.pairing.locked_until},
        "paired": app.pairing.listing(),
        "activity": [{"t": t, "text": text} for t, text in reversed(app.activity_log[-60:])],
        "transfer": files.transfer if files else None,
        "received": os.path.basename(files.last_received) if files and files.last_received else None,
        "autostart": autostart_state(),
        "allowUpdates": app.allow_updates,
        "build": getattr(getattr(app, "updates", None), "build", None),
        "lastUpdate": getattr(getattr(app, "updates", None), "last", None),
    }


def handle_action(app, path, body):
    if path == "/api/set":
        key, value = body.get("key"), body.get("value")
        if key == "paused" and isinstance(value, bool):
            app.set_paused(value)
        elif key in ("allowControl", "allowControlMac", "allowFiles", "allowUpdates") and isinstance(value, bool):
            setattr(app, {"allowControl": "allow_control", "allowControlMac": "allow_control_mac", "allowFiles": "allow_files",
                          "allowUpdates": "allow_updates"}[key], value)
            app.save_settings()
            app.activity(f"{key} {'on' if value else 'off'}")
        elif key in ("clipboard", "sound") and isinstance(value, bool):
            app.settings[key] = value
            app.save_settings()
        elif key == "quality" and value in QUALITIES:
            app.quality = value
            app.save_settings()
            if getattr(app, "viewer", None):
                app.viewer.restart_quality()
        else:
            return None
        return {"ok": True}
    if path == "/api/pair/open":
        code = app.pairing.open()
        app.activity("Pairing opened")
        return {"ok": True, "code": code}
    if path == "/api/pair/close":
        app.pairing.close()
        return {"ok": True}
    if path == "/api/forget":
        if body.get("id") == "all":
            app.pairing.forget_all()
            if app.session:
                app.session.close()
        else:
            app.pairing.forget(str(body.get("id", "")))
        app.activity("Removed a paired Mac")
        return {"ok": True}
    if path == "/api/openmac":
        return {"ok": bool(getattr(app, "viewer", None) and app.viewer.open())}
    if path == "/api/power":
        action = body.get("action")
        if action in ("lock", "sleep", "restart", "shutdown") and app.session:
            app.session.send_json("power", {"action": action})
            app.activity(f"Asked the Mac to {'shut down' if action == 'shutdown' else action}")
            return {"ok": True}
        return {"ok": False}
    if path == "/api/reveal":
        files = getattr(app, "files", None)
        if files and files.last_received and os.path.exists(files.last_received):
            subprocess.Popen(["explorer", "/select,", files.last_received])
        return {"ok": True}
    if path == "/api/clip/copy":
        clip = getattr(app, "clip", None)
        return {"ok": bool(clip and clip.copy_back(int(body.get("id", 0))))}
    if path == "/api/clip/clear":
        if getattr(app, "clip", None):
            app.clip.history.clear()
        return {"ok": True}
    if path == "/api/autostart":
        set_autostart(bool(body.get("on")))
        return {"ok": True}
    if path == "/api/logs":
        os.startfile(str(Path(os.environ.get("LOCALAPPDATA", ".")) / "BNCompanion" / "data"))
        return {"ok": True}
    if path == "/api/quit":
        threading.Timer(0.3, lambda: os._exit(0)).start()
        return {"ok": True}
    return None


def find_window():
    import ctypes
    return ctypes.windll.user32.FindWindowW(None, TITLE)


def open_window(app):
    import ctypes
    hwnd = find_window()
    if hwnd:
        user32 = ctypes.windll.user32
        user32.ShowWindow(hwnd, 9)  # restore if minimised
        user32.SetForegroundWindow(hwnd)
        return
    edge = next((p for p in EDGE_PATHS if os.path.exists(p)), None)
    if not edge:
        log.info("Microsoft Edge not found, so the companion window can't open")
        return
    profile = Path(os.environ.get("LOCALAPPDATA", ".")) / "BNCompanion" / "data" / "window-profile"
    url = f"http://127.0.0.1:{_state['port']}/?t={_state['token']}"
    subprocess.Popen([edge, f"--app={url}", f"--user-data-dir={profile}", "--window-size=1040,720", "--no-first-run",
                      "--no-default-browser-check", "--disable-extensions", "--disable-features=Translate"], creationflags=NO_WINDOW)


def install(app):
    _state["app"] = app
    server = LocalServer(("127.0.0.1", 0), Handler)
    _state["server"] = server
    _state["port"] = server.server_address[1]
    threading.Thread(target=server.serve_forever, daemon=True).start()
    log.info("window server on 127.0.0.1:%d", _state["port"])
