"""Publish a Stow layout without writing through legacy directory links."""
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

layout = Path(sys.argv[1])
profile = sys.argv[2]
preview = sys.argv[3] == "true"
home = Path.home()
root = Path.cwd()
generated = {
    Path(".config/hypr/monitors.lua"): f"monitors/{profile}.lua",
    Path(".config/uwsm/env"): profile,
}


def report(action, path):
    print(f"[{action}] {path}", flush=True)


def exchange(first, second):
    subprocess.run(["mv", "-T", "--exchange", first, second], check=True)


def correct(path, target):
    if not path.is_symlink():
        return False
    try:
        return path.resolve(strict=True) == (path.parent / target).resolve(strict=True)
    except (OSError, RuntimeError):
        return False


def publish(path, target):
    if correct(path, target):
        return
    if path.is_dir() and not path.is_symlink():
        raise RuntimeError(f"Directory at managed file: {path}")
    report("OVERWRITE" if os.path.lexists(path) else "LINK", path)
    if preview:
        return
    path.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=path.parent) as temp:
        link = Path(temp) / "link"
        link.symlink_to(target)
        link.replace(path)
    if not correct(path, target):
        raise RuntimeError(f"Failed to verify {path}")


def migrate(relative, links):
    destination = home / relative
    source = destination.resolve(strict=True)
    report("MIGRATE", destination)
    if preview:
        return

    # Stage beside the link so renameat2 can swap the whole tree atomically.
    # A crash leaves either the original or the complete new layout visible.
    with tempfile.TemporaryDirectory(dir=destination.parent) as temp:
        stage = Path(temp) / "tree"

        def ignored(directory, names):
            parent = relative / Path(directory).relative_to(source)
            return [name for name in names if parent / name in links]

        shutil.copytree(source, stage, symlinks=True, ignore=ignored)
        for name, target in links.items():
            local = stage / name.relative_to(relative)
            if local.parent.resolve() != local.parent:
                raise RuntimeError(f"Unexpected symlink in source tree: {local.parent}")
            local.parent.mkdir(parents=True, exist_ok=True)
            local.symlink_to(target)
        exchange(stage, destination)
        try:
            for name, target in links.items():
                if not correct(home / name, target):
                    raise RuntimeError(f"Migration verification failed for {name}")
        except BaseException:
            exchange(stage, destination)
            raise


def reconcile():
    tracked = subprocess.check_output(["git", "ls-files", "-z", "--", "stow"]).split(b"\0")
    links = {}
    folders = {}
    for entry in tracked:
        if not entry:
            continue
        source = Path(os.fsdecode(entry))
        package = Path(*source.parts[:2])
        name = source.relative_to(package)
        if name in generated or package.name == "spotify-launcher.conf":
            continue
        template = layout / name
        # Never replace a private settings file if Stow's ignore rule is missing.
        if package.name in {"spotifast", "zapfast"} and name.name == "settings.json":
            continue
        if not template.is_symlink():
            # Stow's default ignore list excludes vendored metadata.
            if not source.exists():
                raise RuntimeError(f"Missing tracked source: {source}")
            continue
        target = (template.parent / template.readlink()).resolve(strict=True)
        if target != source.resolve(strict=True) or not target.is_relative_to(root / package):
            raise RuntimeError(f"Unexpected Stow target for {name}")
        links[name] = target
        for parent in name.parents:
            if parent != Path("."):
                folders.setdefault(parent, set()).add(root / package / parent)
    links.update(generated)
    report("INFO", f"{len(links)} managed links · monitors/{profile}.lua · UWSM {profile}")

    folded = {}
    for parent in sorted(folders, key=lambda p: len(p.parts)):
        if any(ancestor in folded for ancestor in parent.parents):
            continue
        path = home / parent
        if path.is_symlink():
            if folders[parent] != {path.resolve()}:
                raise RuntimeError(f"Unmanaged directory link: {path}")
            folded[parent] = {}
        elif path.exists() and not path.is_dir():
            raise RuntimeError(f"File blocking configuration directory: {path}")

    for name, target in links.items():
        ancestor = next((p for p in name.parents if p in folded), None)
        if ancestor:
            folded[ancestor][name] = target
        else:
            publish(home / name, target)
    for parent, contents in folded.items():
        migrate(parent, contents)


if __name__ == "__main__":
    reconcile()
