"""Merge portable preferences into private, application-owned JSON files."""
import json
import os
import subprocess
import sys
import tempfile
from pathlib import Path


def read_settings(path):
    settings = json.loads(path.read_bytes())
    if not isinstance(settings, dict):
        raise ValueError(f"Expected a JSON object in {path}")
    return settings


def sync(app, preview):
    relative = Path(".config") / app / "settings.json"
    appearance = read_settings(Path("stow") / app / relative)
    path = Path.home() / relative
    if path.is_symlink() or path.parent.is_symlink():
        raise ValueError(f"Expected local settings at {path}, found a symlink")

    exists = path.exists()
    current = read_settings(path) if exists else {}
    merged = current | appearance
    if exists and merged == current:
        print(f"[INFO] {app.capitalize()} matches all {len(appearance)} appearance settings")
        return
    if app == "zapfast" and not exists:
        merged["version"] = 1

    keys = [key for key in merged if key not in current or current[key] != merged[key]]
    print(f"[INFO] {app.capitalize()} · {path}")
    if exists:
        print(f"[INFO] Pending settings: {', '.join(keys)}")
    else:
        print(f"[INFO] New file with {len(keys)} settings")

    running = subprocess.run(["pgrep", "-x", "-u", str(os.getuid()), app],
                             capture_output=True, text=True)
    if running.returncode == 0:
        pids = ", ".join(running.stdout.split())
        print(f"[DEFER] {app.capitalize()} is running (PID {pids}). File left untouched.")
        return
    if running.returncode != 1:
        running.check_returncode()
    print(f"[CONFIGURE] {app} appearance")
    if preview:
        return

    path.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=path.parent) as directory:
        staged = Path(directory) / path.name
        staged.write_text(json.dumps(merged, indent=2, ensure_ascii=False, allow_nan=False) + "\n")
        staged.chmod(0o600)
        if path.exists() != exists or (exists and read_settings(path) != current):
            raise ValueError(f"{path} changed during sync, rerun to retry")
        staged.replace(path)
    if read_settings(path) != merged:
        raise ValueError(f"Could not verify {path}")
    print(f"[INFO] Verified {len(keys)} settings in {path.name}")


def main():
    failed = False
    for app in ("spotifast", "zapfast"):
        try:
            sync(app, sys.argv[1] == "true")
        except (OSError, ValueError, subprocess.CalledProcessError) as error:
            print(f"[ERROR] {app}: {error}", file=sys.stderr)
            failed = True
    return int(failed)


if __name__ == "__main__":
    sys.exit(main())
