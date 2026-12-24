"""Carries out a companion update. Standard library only, and not itself replaced by updates.

bn_update.py hands over a plan (plan.json) and exits. This waits for it to be gone, puts the new files in place, starts
the new companion and waits for it to say it is up (ready.json with its build, written after this started it). If it never does, the old files
are put back and the old companion is started again, so a bad update can't leave the PC without a companion.
"""
import json
import os
import shutil
import subprocess
import sys
import time
from pathlib import Path


def say(plan, text):
    try:
        with open(plan["log"], "a", encoding="utf-8") as f:
            f.write(time.strftime("%Y-%m-%d %H:%M:%S ") + "watchdog: " + text + "\n")
    except OSError:
        pass


def alive(pid):
    if os.name == "nt":
        import ctypes
        handle = ctypes.windll.kernel32.OpenProcess(0x00100000, False, pid)  # SYNCHRONIZE
        if not handle:
            return False
        done = ctypes.windll.kernel32.WaitForSingleObject(handle, 0) == 0
        ctypes.windll.kernel32.CloseHandle(handle)
        return not done
    try:
        os.kill(pid, 0)
    except OSError:
        return False
    return True


def start(plan):
    flags = 0x00000008 | 0x00000200 | 0x08000000 if os.name == "nt" else 0
    return subprocess.Popen([plan["python"], plan["script"]], cwd=plan["app"], creationflags=flags, stdin=subprocess.DEVNULL,
                            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, close_fds=True)


def stop(proc):
    try:
        if os.name == "nt":
            subprocess.run(["taskkill", "/f", "/t", "/pid", str(proc.pid)], capture_output=True, creationflags=0x08000000)
        else:
            proc.kill()
    except Exception:
        pass


def copy_in(source, target, names):
    for name in names:
        tmp = target / (name + ".new")
        shutil.copyfile(source / name, tmp)
        os.replace(tmp, target / name)


def wait_ready(plan, proc, build, seconds, since):
    """The new companion writes ready.json (its build and the time) once it is listening. Not matched by process id: on
    Windows a venv's pythonw.exe is a launcher that starts the real Python as a child, so the ids differ."""
    deadline = time.time() + seconds
    while time.time() < deadline:
        if proc.poll() is not None:
            return False
        try:
            ready = json.loads(Path(plan["ready"]).read_text(encoding="utf-8"))
            if ready.get("build") == build and ready.get("t", 0) >= since:
                return True
        except (OSError, ValueError):
            pass
        time.sleep(0.5)
    return False


def result(plan, outcome, reason=""):
    try:
        Path(plan["result"]).write_text(json.dumps({"result": outcome, "build": plan["build"], "from": plan["from"], "reason": reason,
                                                    "t": time.time()}), encoding="utf-8")
    except OSError:
        pass


def main(plan_path):
    plan = json.loads(Path(plan_path).read_text(encoding="utf-8"))
    app, staged, backup = Path(plan["app"]), Path(plan["staged"]), Path(plan["backup"])
    say(plan, f"updating {plan['from']} -> {plan['build']}")
    deadline = time.time() + 25
    while alive(plan["pid"]) and time.time() < deadline:
        time.sleep(0.25)
    if alive(plan["pid"]):
        say(plan, "the old companion didn't exit; leaving things as they are")
        return result(plan, "failed", "still running")
    new_names = sorted(p.name for p in staged.iterdir() if p.is_file())
    old_names = sorted(p.name for p in app.iterdir() if p.is_file() and p.name in new_names)
    proc = None
    try:
        shutil.rmtree(backup, ignore_errors=True)
        backup.mkdir(parents=True)
        for name in old_names:
            shutil.copyfile(app / name, backup / name)
        Path(plan["ready"]).unlink(missing_ok=True)
        copy_in(staged, app, new_names)
        started = time.time()
        proc = start(plan)
        if wait_ready(plan, proc, plan["build"], plan.get("wait", 45), started):
            say(plan, "new companion is up")
            return result(plan, "ok")
        reason = "exited" if proc.poll() is not None else "no answer"
        say(plan, f"new companion didn't come up ({reason}); going back")
    except Exception as e:
        reason = f"error {e}"
        say(plan, reason)
    # Back to what was running before.
    try:
        if proc is not None:
            stop(proc)
            time.sleep(1.5)
        copy_in(backup, app, old_names)
        for name in new_names:
            if name not in old_names:
                (app / name).unlink(missing_ok=True)
        Path(plan["ready"]).unlink(missing_ok=True)
    except Exception as e:
        say(plan, f"restore problem: {e}")
    start(plan)
    result(plan, "rolledBack", reason)


if __name__ == "__main__":
    main(sys.argv[1])
