# Boring Notch companion for Windows

The PC side of Settings → My PC. A tray icon and an encrypted server; nothing else.

## Set up on the PC
1. Python 3.12 or newer, then in a folder of your choice: `python -m venv venv` and `venv\Scripts\pip install cryptography pystray pillow pyaudiowpatch`.
2. ffmpeg with NVENC and ffplay (for example the BtbN "win64-gpl" build), unpacked to `ffmpeg-master-latest-win64-gpl` next to `venv` (see `FFMPEG` in `bn_features.py`).
3. Copy these files to an `app` folder next to `venv`, and run `run.cmd`. It must run in your own desktop session (a scheduled task with "run only when user is logged on" works); a process started over SSH can't see the screen.
4. Allow TCP port 48800 on the Private network profile in Windows Firewall.

## Pair
Tray icon → **Pair a new Mac…** shows a six-digit code for two minutes. Type it into Boring Notch → Settings → My PC. Five wrong codes lock pairing for five minutes. **Remove all paired Macs** forgets every pairing.

## Updates
The Mac app carries these files and sends them over the link when the PC's copy differs (`bn_update.py` checks and stages them, `bn_watchdog.py` installs them and rolls back if the new companion doesn't report ready). `bn_watchdog.py` is never replaced by an update: copy it by hand when it changes. Turn updates off in the companion window → Settings.

`deploy.sh` copies the files over SSH and restarts the companion during development.
