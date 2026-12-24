"""Boring Notch companion for Windows.

A small background app: a tray icon, an encrypted (TLS) server the Mac connects to, and the features that ride
on that connection (screen, control, clipboard, power, sound). It has no other interface.
"""
import hashlib
import json
import logging
import os
import secrets
import socket
import ssl
import struct
import sys
import threading
import time
from logging.handlers import RotatingFileHandler
from pathlib import Path

import bn_link as link

DATA = Path(os.environ.get("LOCALAPPDATA", ".")) / "BNCompanion" / "data"
DATA.mkdir(parents=True, exist_ok=True)
log = logging.getLogger("bn")
log.setLevel(logging.INFO)
_handler = RotatingFileHandler(DATA / "companion.log", maxBytes=500_000, backupCount=2, encoding="utf-8")
_handler.setFormatter(logging.Formatter("%(asctime)s %(message)s"))
log.addHandler(_handler)


def write_json(path: Path, obj):
    tmp = path.with_suffix(".tmp")
    tmp.write_text(json.dumps(obj), encoding="utf-8")
    os.replace(tmp, path)


def read_json(path: Path, default):
    try:
        return json.loads(path.read_text(encoding="utf-8"))
    except Exception:
        return default


# ---------- Certificate ----------

def ensure_certificate():
    cert_path, key_path = DATA / "cert.pem", DATA / "key.pem"
    if not (cert_path.exists() and key_path.exists()):
        import datetime
        from cryptography import x509
        from cryptography.hazmat.primitives import hashes, serialization
        from cryptography.hazmat.primitives.asymmetric import ec
        from cryptography.x509.oid import NameOID
        key = ec.generate_private_key(ec.SECP256R1())
        name = x509.Name([x509.NameAttribute(NameOID.COMMON_NAME, "Boring Notch Companion")])
        now = datetime.datetime.now(datetime.timezone.utc)
        cert = (x509.CertificateBuilder().subject_name(name).issuer_name(name).public_key(key.public_key())
                .serial_number(x509.random_serial_number()).not_valid_before(now - datetime.timedelta(days=1))
                .not_valid_after(now + datetime.timedelta(days=3650)).sign(key, hashes.SHA256()))
        key_path.write_bytes(key.private_bytes(serialization.Encoding.PEM, serialization.PrivateFormat.PKCS8, serialization.NoEncryption()))
        cert_path.write_bytes(cert.public_bytes(serialization.Encoding.PEM))
        log.info("made a new certificate")
    der = ssl.PEM_cert_to_DER_cert(cert_path.read_text())
    return cert_path, key_path, hashlib.sha256(der).hexdigest()


# ---------- Pairing state ----------

class Pairing:
    """A 6-digit code that is only valid while pairing is open, with a lockout after wrong tries."""
    OPEN_SECONDS = 120
    MAX_FAILS = 5
    LOCKOUT = 300

    def __init__(self):
        self.lock = threading.Lock()
        self.code = None
        self.expires = 0.0
        self.fails = 0
        self.locked_until = 0.0
        stored = read_json(DATA / "tokens.json", [])
        # {sha256 of token: {"name", "paired", "seen"}}. Older versions stored just a list of hashes: keep those working.
        self.tokens = stored if isinstance(stored, dict) else {h: {"name": "Mac", "paired": None, "seen": None} for h in stored}

    def open(self):
        with self.lock:
            self.code = f"{secrets.randbelow(1_000_000):06d}"
            self.expires = time.time() + self.OPEN_SECONDS
            self.fails = 0
            (DATA / "pair_code.txt").write_text(self.code)
            log.info("pairing opened")
            return self.code

    def close(self):
        with self.lock:
            self.code = None
            try:
                (DATA / "pair_code.txt").unlink()
            except FileNotFoundError:
                pass

    def is_open(self):
        with self.lock:
            return self.code is not None and time.time() < self.expires and time.time() >= self.locked_until

    def try_pair(self, proof: str, fingerprint: str, name: str = "Mac"):
        """Returns (token, pc_proof) on success, or (None, reason)."""
        with self.lock:
            now = time.time()
            if now < self.locked_until:
                return None, "locked"
            if self.code is None or now >= self.expires:
                return None, "closed"
            expected = link.pairing_proof(self.code, "mac", fingerprint)
            if not link.matches(proof, expected):
                self.fails += 1
                log.info("wrong pairing code (%d)", self.fails)
                if self.fails >= self.MAX_FAILS:
                    self.locked_until = now + self.LOCKOUT
                    self.code = None
                    return None, "locked"
                return None, "wrong"
            token = secrets.token_hex(32)
            self.tokens[hashlib.sha256(token.encode()).hexdigest()] = {"name": name, "paired": time.time(), "seen": time.time()}
            write_json(DATA / "tokens.json", self.tokens)
            pc_proof = link.pairing_proof(self.code, "pc", fingerprint)
        self.close()
        log.info("paired a Mac")
        return token, pc_proof

    def valid_token(self, token: str):
        digest = hashlib.sha256(token.encode()).hexdigest()
        for known in list(self.tokens):
            if link.matches(digest, known):
                self.tokens[known]["seen"] = time.time()
                return True
        return False

    def listing(self):
        return [{"id": h[:12], "name": v.get("name", "Mac"), "paired": v.get("paired"), "seen": v.get("seen")} for h, v in self.tokens.items()]

    def forget(self, short_id: str):
        with self.lock:
            for h in [h for h in self.tokens if h[:12] == short_id]:
                del self.tokens[h]
            write_json(DATA / "tokens.json", self.tokens)
        log.info("forgot a paired Mac")

    def forget_all(self):
        with self.lock:
            self.tokens.clear()
            write_json(DATA / "tokens.json", {})
        log.info("forgot every paired Mac")


# ---------- Session ----------

class Session:
    """One authenticated Mac connection."""

    def __init__(self, sock: ssl.SSLSocket, app):
        self.sock = sock
        self.app = app
        self.send_lock = threading.Lock()
        self.alive = True
        self.authed = False
        self.name = "Mac"

    def send(self, kind: str, payload: bytes = b""):
        if not self.alive:
            return False
        try:
            with self.send_lock:
                self.sock.sendall(link.encode(kind, payload))
            return True
        except OSError:
            self.alive = False
            return False

    def send_json(self, kind: str, obj):
        return self.send(kind, json.dumps(obj).encode())

    def close(self):
        self.alive = False
        try:
            self.sock.close()
        except OSError:
            pass


class App:
    def __init__(self):
        self.cert_path, self.key_path, self.fingerprint = ensure_certificate()
        self.pairing = Pairing()
        self.session = None
        self.settings = read_json(DATA / "settings.json", {})
        self.paused = self.settings.get("paused", False)
        self.allow_control_mac = self.settings.get("allow_control_mac", True)  # this PC may control the Mac from the 'My Mac' window
        self.allow_control = self.settings.get("allow_control", True)  # the Mac may type on this PC
        self.allow_files = self.settings.get("allow_files", True)  # the Mac may put files in Downloads
        self.allow_updates = self.settings.get("allow_updates", True)  # the paired Mac may update this companion
        self.listening = threading.Event()  # set once the server accepts connections
        self.stop_tray = lambda: None  # the tray replaces this
        self.quality = self.settings.get("quality", "balanced") if self.settings.get("quality") in ("auto", "sharp", "balanced", "fast") else "balanced"
        self.connected_since = None
        self.activity_log = []  # newest last: (time, text)
        self.notify = lambda title, text: None  # the tray replaces this
        self.handlers = {}  # kind -> fn(session, payload); features register themselves
        self.features = []
        self.menu_items = []  # (label, callback) pairs that features add to the tray menu
        self.stop_event = threading.Event()

    def save_settings(self):
        self.settings.update(paused=self.paused, allow_control_mac=self.allow_control_mac, allow_control=self.allow_control,
                             allow_files=self.allow_files, allow_updates=self.allow_updates, quality=self.quality)
        write_json(DATA / "settings.json", self.settings)

    def activity(self, text: str):
        self.activity_log.append((time.time(), text))
        del self.activity_log[:-100]
        log.info("activity: %s", text)

    def set_paused(self, value: bool):
        self.paused = value
        self.save_settings()
        self.activity("Sharing paused" if value else "Sharing resumed")
        if value and self.session:
            self.session.close()

    # -- server
    def serve(self):
        ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        ctx.minimum_version = ssl.TLSVersion.TLSv1_3
        ctx.load_cert_chain(self.cert_path, self.key_path)
        server = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
        server.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        server.bind(("0.0.0.0", link.PORT))
        server.listen(4)
        log.info("listening on %d, certificate %s", link.PORT, self.fingerprint[:16])
        self.listening.set()
        while not self.stop_event.is_set():
            try:
                raw, addr = server.accept()
            except OSError:
                break
            threading.Thread(target=self.handle, args=(ctx, raw, addr), daemon=True).start()

    def handle(self, ctx, raw, addr):
        try:
            raw.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
            raw.settimeout(10)
            sock = ctx.wrap_socket(raw, server_side=True)
        except (ssl.SSLError, OSError) as e:
            log.info("TLS failed from %s: %s", addr[0], e)
            raw.close()
            return
        session = Session(sock, self)
        decoder = link.Decoder()
        try:
            while session.alive and not decoder.failed:
                data = sock.recv(65536)
                if not data:
                    break
                if session.authed:
                    sock.settimeout(None)
                for kind, payload in decoder.feed(data):
                    self.dispatch(session, kind, payload)
        except (OSError, ssl.SSLError) as e:
            log.info("connection ended: %s", e)
        finally:
            session.close()
            if self.session is session:
                self.session = None
                self.connected_since = None
                self.activity(f"{session.name} disconnected")
                for f in self.features:
                    f.on_disconnect()
                log.info("Mac disconnected")

    def dispatch(self, session: Session, kind: str, payload: bytes):
        if not session.authed:
            self.handshake(session, kind, payload)
            return
        if kind == "ping":
            session.send("pong", payload[:8] + struct.pack(">d", time.time()))
        elif kind in self.handlers:
            try:
                self.handlers[kind](session, payload)
            except Exception:
                log.exception("handler for %s failed", kind)

    def handshake(self, session: Session, kind: str, payload: bytes):
        try:
            body = json.loads(payload.decode() or "{}")
        except ValueError:
            session.close()
            return
        if kind == "hello":
            session.name = str(body.get("name", "Mac"))[:40]
            session.send_json("hello", {"v": 1, "paused": self.paused, "pairing": self.pairing.is_open()})
        elif kind == "pairProof":
            token, extra = self.pairing.try_pair(str(body.get("proof", "")), self.fingerprint, session.name)
            if token:
                session.send_json("pairResult", {"ok": True, "token": token, "proof": extra})
            else:
                session.send_json("pairResult", {"ok": False, "reason": extra})
                if extra in ("wrong", "locked"):
                    time.sleep(1.0)  # slow down guessing
                session.close()
        elif kind == "auth":
            if self.paused:
                session.send_json("authResult", {"ok": False, "reason": "paused"})
                session.close()
            elif self.pairing.valid_token(str(body.get("token", ""))):
                old = self.session
                self.session = session
                session.authed = True
                if old:
                    old.close()
                info = getattr(self, "updates", None)
                session.send_json("authResult", {"ok": True, "name": socket.gethostname(), **(info.hello_info() if info else {})})
                self.connected_since = time.time()
                self.activity(f"{session.name} connected")
                for f in self.features:
                    f.on_connect(session)
            else:
                log.info("bad token")
                session.send_json("authResult", {"ok": False, "reason": "unknown"})
                time.sleep(1.0)
                session.close()
        else:
            session.close()


# ---------- Tray ----------

def run_tray(app: App):
    import ctypes
    import pystray
    from PIL import Image, ImageDraw

    def icon_image(active):
        img = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
        d = ImageDraw.Draw(img)
        d.rounded_rectangle((6, 14, 58, 50), radius=8, fill=(30, 30, 34, 255), outline=(255, 255, 255, 255), width=3)
        d.ellipse((26, 22, 38, 34), fill=(80, 220, 120, 255) if active else (150, 150, 150, 255))
        return img

    def message(title, text):
        threading.Thread(target=lambda: ctypes.windll.user32.MessageBoxW(0, text, title, 0x40 | 0x10000), daemon=True).start()

    def pair(icon, item):
        code = app.pairing.open()
        app.activity("Pairing opened")
        message("Pair a Mac", f"Type this code on your Mac, in Boring Notch settings → My PC:\n\n{code}\n\nIt works for 2 minutes.")

    def toggle_pause(icon, item):
        app.set_paused(not app.paused)

    def forget(icon, item):
        app.pairing.forget_all()
        if app.session:
            app.session.close()
        message("Boring Notch", "All paired Macs were removed.")

    def quit_app(icon, item):
        app.stop_event.set()
        icon.stop()
        os._exit(0)

    def open_ui(icon=None, item=None):
        try:
            import bn_ui
            bn_ui.open_window(app)
        except Exception:
            log.exception("couldn't open the companion window")

    extra = [pystray.MenuItem(label, (lambda cb: lambda icon, item: cb())(callback)) for label, callback in app.menu_items]
    menu = pystray.Menu(
        pystray.MenuItem("Open companion", open_ui, default=True),
        pystray.MenuItem(lambda item: "Connected to " + app.session.name if app.session else "Waiting for the Mac", None, enabled=False),
        *extra,
        pystray.MenuItem("Pair a new Mac…", pair),
        pystray.MenuItem("Pause sharing", toggle_pause, checked=lambda item: app.paused),
        pystray.MenuItem("Remove all paired Macs", forget),
        pystray.MenuItem("Quit", quit_app),
    )
    icon = pystray.Icon("BNCompanion", icon_image(True), "Boring Notch companion", menu)
    app.notify = lambda title, text: icon.notify(text, title)
    app.stop_tray = icon.stop

    def watcher():
        # A file named pair.now asks for the pairing code too: handy for setting up without the mouse.
        flag = DATA / "pair.now"
        while not app.stop_event.is_set():
            if flag.exists():
                flag.unlink()
                pair(None, None)
            icon.icon = icon_image(app.session is not None and not app.paused)
            time.sleep(1)

    threading.Thread(target=watcher, daemon=True).start()
    icon.run()


def main():
    try:
        import ctypes
        ctypes.windll.shcore.SetProcessDpiAwareness(2)  # per-monitor DPI, before anything captures or clicks
    except Exception:
        pass
    app = App()
    for module in ("bn_features", "bn_files", "bn_update", "bn_ui"):
        try:
            mod = __import__(module)
            mod.install(app)
        except ImportError:
            pass
        except Exception:
            log.exception("couldn't start %s", module)
    threading.Thread(target=app.serve, daemon=True).start()
    if "--no-tray" in sys.argv:
        while True:
            time.sleep(60)
    run_tray(app)


if __name__ == "__main__":
    main()
