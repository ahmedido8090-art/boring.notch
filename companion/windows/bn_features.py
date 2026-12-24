"""The things that ride on the link. Each feature registers handlers on the app and cleans up on disconnect."""
import json
import logging
import os
import struct
import subprocess
import threading
import time
from pathlib import Path

log = logging.getLogger("bn")
FFMPEG = Path(os.environ.get("LOCALAPPDATA", ".")) / "BNCompanion" / "ffmpeg-master-latest-win64-gpl" / "bin" / "ffmpeg.exe"
AUD = b"\x00\x00\x00\x01\x09"


class ScreenSender:
    """PC screen -> H.264 (GPU capture and encode in one ffmpeg) -> one message per picture."""

    def __init__(self, app):
        self.app = app
        self.proc = None
        self.thread = None
        self.generation = 0

    # -- control
    def on_status(self, session, payload):
        try:
            cmd = json.loads(payload.decode())
        except ValueError:
            return
        if cmd.get("cmd") == "watchPC":
            if cmd.get("on"):
                self.start(session)
            else:
                self.stop()

    def on_connect(self, session):
        pass

    def on_disconnect(self):
        self.stop()

    def stop(self):
        self.generation += 1
        proc, self.proc = self.proc, None
        if proc:
            try:
                proc.kill()
            except OSError:
                pass
            log.info("screen stream stopped")

    def start(self, session, fps=60, bitrate="12M"):
        self.stop()
        self.generation += 1
        mine = self.generation
        cmd = [str(FFMPEG), "-hide_banner", "-loglevel", "error", "-f", "lavfi", "-i", f"ddagrab=framerate={fps}",
               "-c:v", "h264_nvenc", "-preset", "p1", "-tune", "ull", "-zerolatency", "1", "-bf", "0", "-g", str(fps * 2),
               "-b:v", bitrate, "-aud", "1", "-f", "h264", "pipe:1"]
        self.proc = subprocess.Popen(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE, creationflags=0x08000000)
        log.info("screen stream started")
        self.thread = threading.Thread(target=self.pump, args=(session, self.proc, mine), daemon=True)
        self.thread.start()
        threading.Thread(target=lambda p=self.proc: self.log_errors(p), daemon=True).start()

    def log_errors(self, proc):
        for line in proc.stderr:
            log.info("ffmpeg: %s", line.decode(errors="replace").strip())

    def pump(self, session, proc, mine):
        buffer = bytearray()
        sent = 0
        while self.generation == mine and session.alive:
            chunk = proc.stdout.read1(65536)
            if not chunk:
                break
            buffer += chunk
            # Each picture starts with an access unit delimiter: cut there.
            while True:
                nxt = buffer.find(AUD, 5)
                if nxt < 0:
                    break
                frame = bytes(buffer[:nxt])
                del buffer[:nxt]
                if not session.send("videoFromPC", struct.pack(">d", time.time()) + frame):
                    return
                sent += 1
        log.info("screen pump ended after %d pictures", sent)


def install(app):
    screen = ScreenSender(app)
    app.features.append(screen)
    app.handlers["status"] = screen.on_status
