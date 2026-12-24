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


class AutoQuality:
    """Same rules as Shared/AutoQuality.swift: step down after 3 bad seconds, step up after a long calm stretch."""
    LADDER = ["fast", "balanced", "sharp"]
    BAD_MS, GOOD_MS, BAD_SECONDS, GOOD_SECONDS, MIN_BETWEEN, RETRY_AFTER = 130.0, 40.0, 3, 25, 30.0, 120.0

    def __init__(self):
        self.reset()

    def reset(self, level="balanced"):
        self.level = level
        self.recent = []
        self.bad = self.good = 0
        self.last_change = float("-inf")
        self.blocked = {}

    def feed(self, transit_ms, now, fps_short=False, bad_ms=None):
        if transit_ms is not None:
            self.recent.append(transit_ms)
            del self.recent[:-90]
        above = (transit_ms - min(self.recent)) if transit_ms is not None else 0
        is_bad = fps_short or above > (bad_ms or self.BAD_MS)
        is_good = not fps_short and transit_ms is not None and above < self.GOOD_MS
        self.bad = self.bad + 1 if is_bad else 0
        self.good = self.good + 1 if is_good else 0
        i = self.LADDER.index(self.level)
        if self.bad >= self.BAD_SECONDS and i > 0:
            self.blocked[self.level] = now + self.RETRY_AFTER
            return self._change(self.LADDER[i - 1], now)
        if self.good >= self.GOOD_SECONDS and i < len(self.LADDER) - 1 and now - self.last_change >= self.MIN_BETWEEN:
            nxt = self.LADDER[i + 1]
            if self.blocked.get(nxt, 0) <= now:
                return self._change(nxt, now)
        return None

    def _change(self, level, now):
        self.level, self.last_change, self.bad, self.good, self.recent = level, now, 0, 0, []
        return level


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

    @staticmethod
    def wake_display():
        """Asks Windows to turn the display on: a one-pixel nudge of the pointer and back, plus a reset of the display timer.
        Does nothing if the monitor itself is switched off or unplugged: then there is no picture to capture."""
        try:
            import ctypes
            ctypes.windll.kernel32.SetThreadExecutionState(0x00000002)  # ES_DISPLAY_REQUIRED, once
            ctypes.windll.user32.mouse_event(0x0001, 1, 0, 0, 0)
            ctypes.windll.user32.mouse_event(0x0001, -1, 0, 0, 0)
        except Exception:
            log.exception("couldn't wake the display")

    def watch_display(self, session, mine, progress):
        """No pictures for a few seconds means the PC has no display to capture (monitor off, or asleep). Try to wake it once,
        and tell the Mac if that doesn't help, so its window can say so instead of just staying black."""
        told, nudged = False, 0.0
        while self.generation == mine and session.alive:
            time.sleep(0.5)
            quiet = time.time() - progress["last"]
            if quiet > 2.5 and time.time() - nudged > 10:
                nudged = time.time()
                log.info("no pictures for %.1f s: waking the display", quiet)
                self.wake_display()
            if quiet > 6 and not told:
                told = True
                log.info("display still off")
                session.send_json("status", {"cmd": "pcDisplay", "off": True})
            elif quiet < 1 and told:
                told = False
                session.send_json("status", {"cmd": "pcDisplay", "off": False})

    def pump(self, session, proc, mine):
        buffer = bytearray()
        sent = 0
        progress = {"last": time.time()}
        threading.Thread(target=self.watch_display, args=(session, mine, progress), daemon=True).start()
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
                progress["last"] = time.time()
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
        self.auto = AutoQuality()
        self.lag_samples = []
        self.ignore_until = 0.0

    def effective_quality(self):
        return self.auto.level if self.app.quality == "auto" else self.app.quality

    def is_open(self):
        return self.proc is not None and self.proc.poll() is None

    def restart_quality(self):
        """Quality changed while the window is open: ask the Mac for a fresh stream at the new setting."""
        session = self.app.session
        if session and self.is_open():
            self.auto.reset()
            self.ignore_until = time.time() + 4
            session.send_json("status", {"cmd": "watchMac", "on": True, "audio": self.app.settings.get("sound", True), "quality": self.effective_quality()})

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
        self.auto.reset()
        self.ignore_until = time.time() + 4
        session.send_json("status", {"cmd": "watchMac", "on": True, "audio": self.app.settings.get("sound", True), "quality": self.effective_quality()})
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
            lag = (now - struct.unpack(">d", payload[:8])[0]) * 1000
            self.lag_samples.append(lag)
            if self.lag_samples and now - getattr(self, "last_feed", 0) >= 1:
                self.last_feed = now
                mean = sum(self.lag_samples) / len(self.lag_samples)
                self.lag_samples = []
                if self.app.quality == "auto" and now >= self.ignore_until:
                    new = self.auto.feed(mean, now, bad_ms=90 if self.app.settings.get('sound', True) else None)
                    if new:
                        log.info("auto quality -> %s", new)
                        self.ignore_until = now + 4
                        self.app.activity(f"Auto quality moved to {new}")
                        session = self.app.session
                        if session:
                            session.send_json("status", {"cmd": "watchMac", "on": True, "audio": self.app.settings.get("sound", True), "quality": new})
            if now - self.last_report >= 5:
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
    app.handlers["clipboardImage"] = clip.on_clipboard_image
    app.clip = clip
    app.handlers["power"] = power.on_power
    app.menu_items += power.menu_items()

    from bn_input import InputInjector
    injector = InputInjector(app)
    app.features.append(injector)
    app.handlers["input"] = injector.on_input
    app.handlers["status"] = status_all
    app.handlers["videoFromMac"] = viewer.on_video
    app.menu_items += viewer.menu_items()
