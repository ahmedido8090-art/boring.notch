"""Updates from the Mac.

The Mac app carries the companion's files and sends them over the paired, encrypted link when this copy differs.
Everything is checked before anything is touched: the Mac must be paired and updates allowed here, every name must be
one of the companion's own modules (no folders, nothing else), sizes are capped, the hash must match what the Mac
claims, and every module must at least compile. The install itself is done by bn_watchdog.py in a separate process:
it swaps the files, starts the new companion, and puts the old files back if the new one doesn't come up.
"""
import base64
import hashlib
import json
import logging
import os
import re
import shutil
import subprocess
import sys
import threading
import time
from pathlib import Path

log = logging.getLogger("bn")
DATA = Path(os.environ.get("LOCALAPPDATA", ".")) / "BNCompanion" / "data"
APP_DIR = Path(__file__).resolve().parent
ROOT = APP_DIR.parent
WORK = DATA / "update"
PROTECTED = {"bn_watchdog.py"}  # the launcher is installed by hand and never replaced by an update
MAX_FILES, MAX_FILE, MAX_TOTAL = 40, 1_500_000, 6_000_000
REQUIRED = {"bn_companion.py", "bn_link.py"}
NAME = re.compile(r"^[A-Za-z0-9_]{1,40}\.py$")


def read_json(path, default):
    try:
        return json.loads(Path(path).read_text(encoding="utf-8"))
    except Exception:
        return default


def write_json(path, obj):
    tmp = Path(path).with_suffix(".tmp")
    tmp.write_text(json.dumps(obj), encoding="utf-8")
    os.replace(tmp, path)


def allowed_name(name: str) -> bool:
    if name in PROTECTED or not isinstance(name, str):
        return False
    return name == "run.cmd" or bool(NAME.match(name))


def build_of(files: dict) -> str:
    """Same recipe as the Mac's PCUpdate.build(of:): sha256 over 'name\\nsha256(content)\\n' in name order, first 8 bytes."""
    h = hashlib.sha256()
    for name in sorted(files):
        h.update(f"{name}\n{hashlib.sha256(files[name]).hexdigest()}\n".encode())
    return h.hexdigest()[:16]


def installed_files(app_dir: Path = APP_DIR) -> dict:
    out = {}
    for path in app_dir.iterdir():
        if path.is_file() and allowed_name(path.name):
            out[path.name] = path.read_bytes()
    return out


def parse(payload: bytes):
    """-> (build, files) or raises ValueError with a short reason."""
    try:
        body = json.loads(payload.decode())
        raw = body["files"]
        claimed = str(body["build"])
    except Exception:
        raise ValueError("unreadable")
    if not isinstance(raw, dict) or not 0 < len(raw) <= MAX_FILES:
        raise ValueError("file count")
    files, total = {}, 0
    for name, text in raw.items():
        if not allowed_name(name):
            raise ValueError(f"name {name!r}")
        try:
            data = base64.b64decode(text, validate=True)
        except Exception:
            raise ValueError("encoding")
        total += len(data)
        if len(data) > MAX_FILE or total > MAX_TOTAL:
            raise ValueError("size")
        files[name] = data
    if not REQUIRED <= set(files):
        raise ValueError("incomplete")
    if build_of(files) != claimed:
        raise ValueError("hash")
    for name, data in files.items():
        if name.endswith(".py"):
            try:
                compile(data, name, "exec")
            except SyntaxError:
                raise ValueError(f"syntax in {name}")
    return claimed, files


class Updater:
    def __init__(self, app):
        self.app = app
        self.busy = False
        self.build = build_of(installed_files())
        self.last = read_json(DATA / "update-result.json", None)  # what the last update did, told to the Mac once

    def hello_info(self) -> dict:
        info = {"build": self.build, "updates": self.app.allow_updates}
        if self.last:
            info["lastUpdate"] = self.last
        return info

    def reply(self, session, state, reason=""):
        session.send_json("updateStatus", {"state": state, "reason": reason, "build": self.build})

    def on_update(self, session, payload):
        if self.busy:
            return self.reply(session, "refused", "busy")
        if not self.app.allow_updates:
            self.app.activity("The Mac offered an update, but updates are off here")
            return self.reply(session, "refused", "off")
        try:
            build, files = parse(payload)
        except ValueError as e:
            log.info("update refused: %s", e)
            self.app.activity("An update from the Mac was refused")
            return self.reply(session, "refused", str(e))
        if build == self.build:
            return self.reply(session, "current")
        self.busy = True
        try:
            self.stage_and_hand_over(session, build, files)
        except Exception:
            log.exception("update failed before install")
            self.busy = False
            self.reply(session, "failed", "staging")

    def stage_and_hand_over(self, session, build, files):
        staged, backup = WORK / "staged", WORK / "backup"
        shutil.rmtree(WORK, ignore_errors=True)
        staged.mkdir(parents=True)
        for name, data in files.items():
            (staged / name).write_bytes(data)
        plan = {"app": str(APP_DIR), "staged": str(staged), "backup": str(backup), "pid": os.getpid(), "python": sys.executable,
                "script": "bn_companion.py", "ready": str(DATA / "ready.json"), "result": str(DATA / "update-result.json"),
                "log": str(DATA / "update.log"), "build": build, "from": self.build, "wait": 45}
        (WORK / "plan.json").write_text(json.dumps(plan), encoding="utf-8")
        self.app.activity(f"Updating the companion ({self.build} → {build})")
        self.reply(session, "installing")
        # Let go of the screen, the sound and the link so the new copy starts clean.
        for feature in list(self.app.features):
            try:
                feature.on_disconnect()
            except Exception:
                pass
        flags = 0x00000008 | 0x00000200 | 0x08000000 if os.name == "nt" else 0  # DETACHED_PROCESS | NEW_PROCESS_GROUP | NO_WINDOW
        subprocess.Popen([sys.executable, str(APP_DIR / "bn_watchdog.py"), str(WORK / "plan.json")], cwd=str(APP_DIR), creationflags=flags,
                         stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, close_fds=True)
        time.sleep(0.6)  # the 'installing' message goes out first
        self.app.stop_event.set()
        try:
            self.app.stop_tray()
        except Exception:
            pass
        os._exit(0)

    def write_ready(self):
        """Tells the launcher this copy is up: written once the server is listening and the process has stayed alive a moment."""
        self.app.listening.wait(30)
        time.sleep(3)
        if self.app.listening.is_set():
            write_json(DATA / "ready.json", {"pid": os.getpid(), "build": self.build, "t": time.time()})


def install(app):
    updater = Updater(app)
    app.updates = updater
    app.handlers["update"] = updater.on_update
    threading.Thread(target=updater.write_ready, daemon=True).start()
