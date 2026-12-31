"""Append missing Thunar shortcuts without reordering or relabeling GTK bookmarks."""
import os
import sys
from pathlib import Path


def sync(preview, folders):
    home = Path.home()
    config = Path(os.environ.get("XDG_CONFIG_HOME") or home / ".config")
    path = config / "gtk-3.0" / "bookmarks"
    content = path.read_bytes() if path.exists() else b""
    # GTK stores one URI per line, optionally followed by a custom label.
    existing = {line.partition(b" ")[0].rstrip(b"/") for line in content.splitlines()}
    missing = {}
    for folder in folders:
        uri = (home / folder).as_uri().encode("ascii")
        if uri not in existing:
            missing[folder] = uri

    print(f"[INFO] Thunar · {len(folders) - len(missing)} of {len(folders)} folders pinned")
    if not missing:
        return
    print(f"[PIN] {', '.join(missing)} in the Thunar sidebar")
    if preview:
        return

    if path.is_symlink() or path.parent.is_symlink():
        raise ValueError(f"Refusing to append through a symlink at {path}")
    path.parent.mkdir(parents=True, exist_ok=True)
    separator = b"\n" if content and not content.endswith(b"\n") else b""
    with path.open("ab") as bookmarks:
        bookmarks.write(separator + b"\n".join(missing.values()) + b"\n")


if __name__ == "__main__":
    sync(sys.argv[1] == "true", sys.argv[2:])
