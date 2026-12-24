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
        self.audio_sender = None

    # -- control
    def on_status(self, session, payload):
        try:
            cmd = json.loads(payload.decode())
        except ValueError:
            return
        if cmd.get("cmd") == "watchPC":
            if cmd.get("on"):
                self.start(session, quality=cmd.get("quality", "balanced"))
                self.app.activity(f"{session.name} is watching this PC ({cmd.get('quality', 'balanced')})")
                if cmd.get("audio") and self.audio_sender and self.app.settings.get("sound", True):
                    self.audio_sender.start(session)
            else:
                self.stop()
                if self.audio_sender:
                    self.audio_sender.stop()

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

    QUALITIES = {"sharp": (60, "24M"), "balanced": (60, "12M"), "fast": (30, "5M")}

    def start(self, session, quality="balanced"):
        fps, bitrate = self.QUALITIES.get(quality, self.QUALITIES["balanced"])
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


FFPLAY = FFMPEG.with_name("ffplay.exe")


class MacViewer:
    """Shows the Mac's screen in a window (ffplay reads the H.264 we are handed) and tells the Mac to start or stop sending."""

    def __init__(self, app):
        self.app = app
        self.proc = None
        self.lock = threading.Lock()
        self.pictures = 0
        self.audio_player = None
        self.last_report = time.time()
        self.reported = 0

    def is_open(self):
        return self.proc is not None and self.proc.poll() is None

    def restart_quality(self):
        """Quality changed while the window is open: ask the Mac for a fresh stream at the new setting."""
        session = self.app.session
        if session and self.is_open():
            session.send_json("status", {"cmd": "watchMac", "on": True, "audio": self.app.settings.get("sound", True), "quality": self.app.quality})

    def open(self):
        session = self.app.session
        if not session:
            return False
        with self.lock:
            if self.is_open():
                return True
            # A raw H.264 stream has no timestamps, so ffplay would assume 25 pictures a second and fall further behind
            # at 60. Telling it the real rate and to follow the clock of the arriving data keeps it live.
            cmd = [str(FFPLAY), "-hide_banner", "-loglevel", "error", "-fflags", "nobuffer+discardcorrupt", "-flags", "low_delay",
                   "-framedrop", "-sync", "ext", "-probesize", "32", "-analyzeduration", "0", "-framerate", "60",
                   "-window_title", "My Mac", "-x", "1600", "-y", "1000", "-f", "h264", "-i", "pipe:0"]
            self.proc = subprocess.Popen(cmd, stdin=subprocess.PIPE, stderr=subprocess.PIPE, creationflags=0x08000000)
            self.pictures = 0
        threading.Thread(target=self.watch, args=(self.proc,), daemon=True).start()
        session.send_json("status", {"cmd": "watchMac", "on": True, "audio": self.app.settings.get("sound", True), "quality": self.app.quality})
        self.app.activity("Opened the Mac's screen")
        if self.audio_player:
            self.audio_player.open()
        log.info("Mac viewer opened")
        return True

    def watch(self, proc):
        proc.wait()  # the window was closed
        if self.audio_player:
            self.audio_player.close()
        session = self.app.session
        if session:
            session.send_json("status", {"cmd": "watchMac", "on": False})
        log.info("Mac viewer closed after %d pictures", self.pictures)

    def on_video(self, session, payload):
        proc = self.proc
        if not self.is_open() or len(payload) <= 8:
            return
        try:
            proc.stdin.write(payload[8:])
            proc.stdin.flush()
            self.pictures += 1
            now = time.time()
            if now - self.last_report >= 5:
                lag = (now - struct.unpack(">d", payload[:8])[0]) * 1000
                log.info("Mac pictures: %.1f/s, apparent transit %.0f ms (clocks not aligned)", (self.pictures - self.reported) / (now - self.last_report), lag)
                self.last_report, self.reported = now, self.pictures
        except (OSError, ValueError):
            pass

    def on_status(self, session, payload):
        try:
            cmd = json.loads(payload.decode())
        except ValueError:
            return
        if cmd.get("cmd") == "macCapture":
            from ctypes import windll
            reason = {"denied": "Allow Screen Recording for Boring Notch on the Mac (System Settings → Privacy & Security)."}.get(cmd.get("state"), "The Mac couldn't start capturing its screen.")
            threading.Thread(target=lambda: windll.user32.MessageBoxW(0, reason, "My Mac", 0x30 | 0x10000), daemon=True).start()
            self.close()

    def close(self):
        proc, self.proc = self.proc, None
        if proc:
            try:
                proc.kill()
            except OSError:
                pass

    def on_connect(self, session):
        pass

    def on_disconnect(self):
        self.close()

    def menu_items(self):
        return [("Open my Mac's screen", lambda: self.open())]


def install(app):
    screen = ScreenSender(app)
    viewer = MacViewer(app)
    app.features += [screen, viewer]
    app.screen_busy = lambda: screen.proc is not None
    app.viewer = viewer
    app.screen = screen
    from bn_audio import AudioPlayer, AudioSender
    screen.audio_sender = AudioSender(app, viewer)
    viewer.audio_player = AudioPlayer(app)
    app.features += [screen.audio_sender, viewer.audio_player]
    app.handlers["audioFromMac"] = viewer.audio_player.on_audio

    def status(session, payload):
        screen.on_status(session, payload)
        viewer.on_status(session, payload)

    from bn_control import MacController
    controller = MacController(app, viewer)

    def status_all(session, payload):
        status(session, payload)
        try:
            controller.on_status(json.loads(payload.decode()))
        except ValueError:
            pass

    from bn_clip import ClipboardSync, Power
    clip = ClipboardSync(app)
    power = Power(app)
    app.features += [clip, power]
    app.handlers["clipboard"] = clip.on_clipboard
    app.handlers["power"] = power.on_power
    app.menu_items += power.menu_items()

    from bn_input import InputInjector
    injector = InputInjector(app)
    app.features.append(injector)
    app.handlers["input"] = injector.on_input
    app.handlers["status"] = status_all
    app.handlers["videoFromMac"] = viewer.on_video
    app.menu_items += viewer.menu_items()
