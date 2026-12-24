# Boring Notch companion for Windows

The PC side of **Boring Notch → Settings → My PC**. It runs in the tray, listens for your Mac on your local network,
and has a small window of its own (tray icon → **Open companion**). Nothing is sent to the internet.

What it does once a Mac is paired: shows the PC screen on the Mac (and the Mac's screen on the PC), lets each side control
the other, shares the clipboard (text and pictures), sends files both ways, passes sound, and lets the Mac lock, sleep,
restart or shut the PC down.

## Requirements
- Windows 10 or 11 with an NVIDIA GPU (the screen is encoded with NVENC), Python 3.12 or newer.
- The Mac and the PC on the same network. Wired on the PC side is best; Wi-Fi on the Mac works.

## Set up
Everything lives in `%LOCALAPPDATA%\BNCompanion`:

```
BNCompanion\
  app\                              the files from this folder
  venv\                             the Python environment
  data\                             created by the companion: certificate, pairings, settings, logs
  ffmpeg-master-latest-win64-gpl\   ffmpeg and ffplay
```

1. **Python environment** (PowerShell):
   ```powershell
   cd $env:LOCALAPPDATA\BNCompanion
   python -m venv venv
   venv\Scripts\pip install -r app\requirements.txt
   ```
2. **ffmpeg**: download a "win64-gpl" build with NVENC (for example the BtbN FFmpeg-Builds release) and unpack it so that
   `ffmpeg-master-latest-win64-gpl\bin\ffmpeg.exe` and `ffplay.exe` exist (`FFMPEG` in `bn_features.py` is the path it looks for).
3. **The files**: copy everything in this folder (`*.py`, `run.cmd`, `requirements.txt`) to `app\`.
4. **Firewall** (administrator PowerShell): `netsh advfirewall firewall add rule name="Boring Notch companion" dir=in action=allow protocol=TCP localport=48800 profile=private`
5. **Start it**: run `app\run.cmd`. It must run in your own desktop session: a process started over SSH can't see the screen.
6. **Start with Windows** (optional; administrator Command Prompt, one line). "Highest" lets it control windows that run as administrator:
   `schtasks /create /tn BNCompanion /tr "%LOCALAPPDATA%\BNCompanion\app\run.cmd" /sc onlogon /ru %USERNAME% /it /rl highest /f`
   After that the companion window's Settings has a **Start with Windows** switch.

## Pair
Tray icon → **Pair a new Mac…** shows a six-digit code for two minutes. Type it into Boring Notch → Settings → My PC.
Five wrong codes lock pairing for five minutes. **Remove all paired Macs** forgets every pairing.

## The companion window
Overview (link, picture quality, switches, power buttons for the Mac), Pairing, Files (drop zone and what arrived), Clipboard
history, Activity, and Settings (start with Windows, updates, logs). It is a local web page shown in an Edge app window; it
listens on 127.0.0.1 only, every request needs a secret that changes each time the companion starts, and the Host and Origin
headers are checked.

## Updates
The Mac app carries these files and sends them over the paired link whenever the PC's copy differs, so after the first setup
you don't copy anything by hand.

- `bn_update.py` checks the update before touching anything: the Mac must be paired, updates must be on here, file names must be
  the companion's own modules (no folders, nothing else), sizes are capped, the hash must match, and every module must compile.
- `bn_watchdog.py` installs it in a separate process, starts the new companion, and waits for it to report ready. If it doesn't,
  the old files are put back and the old companion starts again.
- `bn_watchdog.py` is the one file an update never replaces. If it changes, copy it by hand.
- Turn updates off in the companion window → Settings → **Updates from the Mac**.

## Files from the PC
Files you send to the Mac don't go into a folder: they wait on the Mac's notch shelf until you decide where they go.
Files the Mac sends here go to Downloads (the **Accept files from the Mac** switch in the window's Overview turns that off).

## Security
- One TLS 1.3 connection on port 48800. The Mac pins this PC's certificate at pairing, and proves itself afterwards with a token.
- Anyone who can pair can control this PC: only pair Macs you trust, on a network you trust. **Pause sharing** closes the link at once.
- Files are checked with SHA-256, saved under safe names, and never overwrite anything.

## Files in this folder
| File | What it does |
| --- | --- |
| `bn_companion.py` | Starts everything: tray, TLS server, pairing, settings |
| `bn_link.py` | The message format shared with the Mac (`Shared/PCLinkProtocol.swift`) |
| `bn_features.py` | Screen capture and encoding, quality, showing the Mac's screen |
| `bn_audio.py`, `bn_input.py`, `bn_control.py` | Sound, mouse and keyboard in both directions |
| `bn_clip.py` | Clipboard text and pictures, history |
| `bn_files.py` | File transfer |
| `bn_update.py`, `bn_watchdog.py` | Updates from the Mac |
| `bn_ui.py`, `bn_ui_page.py` | The companion window |

## Troubleshooting
- Logs: `%LOCALAPPDATA%\BNCompanion\data\companion.log` (also the window's Settings → Log folder).
- The Mac says it can't reach the PC: check the address in Settings → My PC, that the companion is running, and the firewall rule.
- The screen stays black: the companion must run in your own signed-in session, not as a service or over SSH.
