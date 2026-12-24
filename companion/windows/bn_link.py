"""Wire format shared with the Mac app (Shared/PCLinkProtocol.swift). Keep the two in step.

This file also tells the Mac which companion build the PC runs: the Mac updates the PC when it differs."""
import hashlib
import hmac
import struct

PORT = 48800
MAX_PAYLOAD = 8 * 1024 * 1024
HEADER_SIZE = 5

KINDS = {
    "hello": 0x01, "pairProof": 0x02, "pairResult": 0x03, "auth": 0x04, "authResult": 0x05,
    "videoFromPC": 0x10, "videoFromMac": 0x11, "input": 0x20, "clipboard": 0x30, "clipboardImage": 0x31, "power": 0x40,
    "audioFromPC": 0x50, "audioFromMac": 0x51, "ping": 0x60, "pong": 0x61, "pause": 0x70, "status": 0x71,
    "fileOffer": 0x80, "fileChunk": 0x81, "fileDone": 0x82, "fileCancel": 0x83,
    "update": 0x90, "updateStatus": 0x91,
}
NAMES = {v: k for k, v in KINDS.items()}


def encode(kind: str, payload: bytes = b"") -> bytes:
    return bytes([KINDS[kind]]) + struct.pack(">I", len(payload)) + payload


class Decoder:
    """Collects bytes and returns whole (kind, payload) messages. `failed` means the stream can't be trusted."""

    def __init__(self):
        self.buffer = bytearray()
        self.failed = False

    def feed(self, data: bytes):
        if self.failed:
            return []
        self.buffer += data
        out = []
        while len(self.buffer) >= HEADER_SIZE:
            raw = self.buffer[0]
            (length,) = struct.unpack(">I", self.buffer[1:5])
            if raw not in NAMES or length > MAX_PAYLOAD:
                self.failed = True
                self.buffer.clear()
                return out
            if len(self.buffer) < HEADER_SIZE + length:
                break
            out.append((NAMES[raw], bytes(self.buffer[5:5 + length])))
            del self.buffer[:5 + length]
        return out


def pairing_proof(code: str, role: str, fingerprint: str) -> str:
    message = f"{role}|{fingerprint.lower()}".encode()
    return hmac.new(code.encode(), message, hashlib.sha256).hexdigest()


def matches(a: str, b: str) -> bool:
    return hmac.compare_digest(a.encode(), b.encode())
