"""Sound over the link: this PC's output to the Mac (loopback capture), and the Mac's sound played here.

Chunks are 16-bit PCM with a 5-byte header (sample rate, channels), see AudioPCM.swift."""
import array
import logging
import queue
import struct
import threading
import time

log = logging.getLogger("bn")
CHUNK_SECONDS = 0.01


def pack(rate, channels, data):
    return struct.pack(">IB", rate, channels) + data


def unpack(payload):
    if len(payload) <= 5:
        return None
    rate, channels = struct.unpack(">IB", payload[:5])
    return rate, channels, payload[5:]


def to_stereo(data, channels):
    """The Mac wants stereo: fold mono or surround down to two channels."""
    if channels == 2:
        return data
    samples = memoryview(data).cast("h")
    out = array.array("h")
    if channels == 1:
        for s in samples:
            out.extend((s, s))
    else:
        for i in range(0, len(samples) - channels + 1, channels):
            out.extend((samples[i], samples[i + 1]))
    return out.tobytes()


class AudioSender:
    """What this PC is playing (WASAPI loopback) -> the Mac. Sends nothing while the 'My Mac' window is open, so it can't echo."""

    def __init__(self, app, viewer):
        self.app = app
        self.viewer = viewer
        self.stream = None
        self.pa = None

    def start(self, session):
        self.stop()
        try:
            import pyaudiowpatch as pa
            self.pa = pa.PyAudio()
            api = self.pa.get_host_api_info_by_type(pa.paWASAPI)
            device = self.pa.get_device_info_by_index(api["defaultOutputDevice"])
            if not device.get("isLoopbackDevice"):
                for candidate in self.pa.get_loopback_device_info_generator():
                    if device["name"] in candidate["name"]:
                        device = candidate
                        break
            rate, channels = int(device["defaultSampleRate"]), int(device["maxInputChannels"])

            stats = {"last": None, "gaps": [], "send": [], "n": 0, "t": time.time(), "status": 0}

            def callback(data, frames, info, status):
                now = time.perf_counter()
                if stats["last"] is not None:
                    stats["gaps"].append((now - stats["last"]) * 1000)
                stats["last"] = now
                if status:
                    stats["status"] += 1
                if session.alive and not self.viewer.is_open():
                    t0 = time.perf_counter()
                    session.send("audioFromPC", pack(rate, 2, to_stereo(data, channels)))
                    stats["send"].append((time.perf_counter() - t0) * 1000)
                stats["n"] += 1
                if time.time() - stats["t"] >= 5 and stats["gaps"]:
                    g, s = sorted(stats["gaps"]), sorted(stats["send"] or [0])
                    log.info("PC sound out: %d chunks, gap ms median %.1f p99 %.1f max %.1f | send ms median %.2f max %.1f | stream flags %d",
                             len(g), g[len(g) // 2], g[int(len(g) * 0.99) - 1], g[-1], s[len(s) // 2], s[-1], stats["status"])
                    stats.update(gaps=[], send=[], t=time.time(), status=0)
                return None, pa.paContinue

            self.stream = self.pa.open(format=pa.paInt16, channels=channels, rate=rate, input=True, input_device_index=device["index"],
                                       frames_per_buffer=int(rate * CHUNK_SECONDS), stream_callback=callback)
            log.info("PC sound started: %s, %d Hz, %d channels", device["name"], rate, channels)
        except Exception:
            log.exception("couldn't start PC sound")
            self.stop()

    def stop(self):
        stream, self.stream = self.stream, None
        if stream:
            try:
                stream.stop_stream()
                stream.close()
            except Exception:
                pass
        pa, self.pa = self.pa, None
        if pa:
            try:
                pa.terminate()
            except Exception:
                pass

    def on_connect(self, session):
        pass

    def on_disconnect(self):
        self.stop()


class AudioPlayer:
    """The Mac's sound, played on this PC's default output while the 'My Mac' window is open."""

    def __init__(self, app):
        self.app = app
        self.chunks = queue.Queue()
        self.running = False
        self.thread = None

    def open(self):
        if self.running:
            return
        # A fresh queue each time: a leftover stop signal from before would end the new player at once.
        self.chunks = queue.Queue()
        self.running = True
        self.thread = threading.Thread(target=self.play, args=(self.chunks,), daemon=True)
        self.thread.start()

    def close(self):
        was_running, self.running = self.running, False
        if was_running:
            self.chunks.put(None)

    def on_audio(self, session, payload):
        self.received = getattr(self, "received", 0) + 1
        if self.received % 250 == 1:
            log.info("Mac sound: %d chunks received, playing=%s", self.received, self.running)
        if not self.running:
            return
        chunk = unpack(payload)
        if chunk:
            # If sound arrives faster than it plays, drop the oldest rather than letting the delay grow.
            while self.chunks.qsize() > 8:
                try:
                    self.chunks.get_nowait()
                except queue.Empty:
                    break
            self.chunks.put(chunk)

    def play(self, chunks):
        stream = pa = None
        current = None
        try:
            import pyaudiowpatch as pyaudio
            pa = pyaudio.PyAudio()
            while self.running:
                item = chunks.get()
                if item is None:
                    break
                rate, channels, data = item
                if current != (rate, channels):
                    if stream:
                        stream.stop_stream()
                        stream.close()
                    stream = pa.open(format=pyaudio.paInt16, channels=channels, rate=rate, output=True)
                    current = (rate, channels)
                stream.write(data)
        except Exception:
            log.exception("Mac sound playback failed")
        finally:
            for closer in (lambda: stream.stop_stream(), lambda: stream.close(), lambda: pa.terminate()):
                try:
                    closer()
                except Exception:
                    pass
            if self.chunks is chunks:
                self.running = False

    def on_connect(self, session):
        pass

    def on_disconnect(self):
        self.close()
