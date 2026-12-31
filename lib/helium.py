"""Encrypted, selective Helium backups. Nothing from the archive runs during restore."""
import json
import os
import re
import sqlite3
import subprocess
import sys
import tarfile
from contextlib import closing
from pathlib import Path

from backup import Backup, Invalid, prepare_transfer, require

CONFIG = Path(os.environ.get("XDG_CONFIG_HOME") or Path.home() / ".config")
ROOT = CONFIG / "net.imput.helium"
PROFILE = re.compile(r"Default|Profile [0-9]+")
FILES = {
    "Preferences", "Secure Preferences", "Bookmarks", "BookmarkMergedSurfaceOrdering",
    "Favicons", "History", "Shortcuts", "Top Sites", "Web Data", "Google Profile Picture.png",
}
TREES = {
    "Extensions", "Local Extension Settings", "Sync Extension Settings",
    "Managed Extension Settings", "Extension State", "Extension Rules",
    "Extension Scripts", "DNR Extension Rules",
}
DATABASES = {"History", "Favicons", "Shortcuts", "Top Sites", "Web Data"}
BACKUP = Backup("helium", ROOT, 64 * 1024**3, 500_000)


def closed():
    # A browser can start during a long export or a passphrase prompt.
    if os.path.lexists(ROOT / "SingletonLock") or subprocess.run(
        ["pgrep", "-x", "-u", str(os.getuid()), "helium|helium-browser"],
        stdout=subprocess.DEVNULL,
    ).returncode != 1:
        print("[WARN] Close Helium completely before transferring profiles")
        raise SystemExit(42)


def version():
    value = subprocess.check_output(["pacman", "-Q", "helium-browser-bin"], text=True)
    return value.split()[1]


def pick(obj, keys):
    return {key: obj[key] for key in keys.split() if key in obj}


def settings(name, data, profiles):
    """Keep portable preferences, excluding OS encryption state and account identifiers."""
    obj = json.loads(data)
    require(isinstance(obj, dict))
    if name == "Local State":
        result = pick(obj, "browser helium extensions accessibility enabled_labs_experiments")
        profile = obj.get("profile", {})
        result["profile"] = pick(profile, "last_used last_active_profiles profiles_order show_picker_on_startup")
        cache = profile.get("info_cache", {})
        result["profile"]["info_cache"] = {
            p: pick(cache.get(p, {}), "name avatar_icon is_using_default_name is_using_default_avatar "
                    "profile_color_seed profile_highlight_color default_avatar_fill_color default_avatar_stroke_color")
            for p in profiles
        }
    elif name == "Secure Preferences":
        result = pick(obj, "extensions")
    else:
        result = pick(obj, """
            NewTabPage accessibility alternate_error_pages apps bookmark bookmark_bar browser
            custom_handlers default_search_provider default_search_provider_data devtools
            download extensions helium high_efficiency https_upgrade_navigations intl
            migrated_user_scripts_toggle ntp omnibox pinned_tabs privacy_sandbox
            saved_tab_groups search session site_search_settings spellcheck tab_search
            toolbar translate_allowlists translate_blocked_languages translate_site_blocklist_with_time
            vertical_tabs webkit
        """)
        profile = obj.get("profile", {})
        result["profile"] = pick(profile, "name avatar_index using_default_name exit_type default_content_setting_values")
        exceptions = profile.get("content_settings", {}).get("exceptions", {})
        result["profile"]["content_settings"] = {"exceptions": pick(exceptions, """
            automatic_downloads automatic_fullscreen autoplay background_sync bluetooth_guard
            clipboard cookies geolocation geolocation_with_options helium_drm helium_noise
            hid_guard http_allowed images javascript javascript_jit local_fonts local_network
            media_stream_camera media_stream_mic midi_sysex mixed_script notifications
            popups protocol_handler sensors serial_guard sound usb_guard window_placement
        """)}
    return json.dumps(result, ensure_ascii=False).encode()


def search_data(path):
    # Rebuild a fresh database. Deleting other tables could leave sensitive pages behind.
    with closing(sqlite3.connect(path.as_uri() + "?mode=ro&immutable=1", uri=True)) as src, \
            closing(sqlite3.connect(":memory:")) as dst:
        src.execute("PRAGMA trusted_schema=OFF")
        schema = src.execute("SELECT sql FROM sqlite_master WHERE type='table' AND name='keywords'").fetchone()
        require(schema and schema[0].upper().startswith("CREATE TABLE "), "Unsupported search database")
        dst.execute(schema[0])
        columns = len(dst.execute("SELECT * FROM keywords LIMIT 0").description)
        dst.executemany("INSERT INTO keywords VALUES (" + ",".join("?" * columns) + ")",
                        src.execute("SELECT * FROM keywords"))
        if src.execute("SELECT 1 FROM sqlite_master WHERE name='meta' AND type='table'").fetchone():
            dst.execute("CREATE TABLE meta(key LONGVARCHAR NOT NULL UNIQUE PRIMARY KEY, value LONGVARCHAR)")
            dst.executemany("INSERT INTO meta VALUES (?,?)", src.execute(
                "SELECT key,value FROM meta WHERE key IN ('version','last_compatible_version')"))
        dst.commit()
        return dst.serialize()


def allowed(name, profiles):
    if name in {"Local State", "Last Version", "First Run"}:
        return True
    parts = name.split("/")
    if parts[0] not in profiles or any(p in {"", ".", ".."} or "\\" in p for p in parts):
        return False
    if len(parts) == 2:
        return parts[1] in FILES
    if len(parts) == 3 and parts[1] in {"Sessions", "Sessions_Encrypted"}:
        return bool(re.fullmatch(r"(Session|Tabs|Apps)_[0-9]+", parts[2]))
    return len(parts) > 2 and parts[1] in TREES and parts[-1] not in {"LOCK", "LOG", "LOG.old"}


def inventory():
    profiles = sorted(p.name for p in ROOT.iterdir() if PROFILE.fullmatch(p.name))
    require(profiles, "No Helium profiles found")
    sources = {}
    for profile in profiles:
        folder = ROOT / profile
        require(folder.is_dir() and not folder.is_symlink(), "Invalid profile directory")
        for db in DATABASES:
            for suffix in ("-wal", "-journal"):
                journal = folder / (db + suffix)
                require(not journal.is_symlink(), "Linked database journals are unsupported")
                if journal.exists() and journal.stat().st_size:
                    # SQLite can leave a zeroed rollback journal in persistent mode.
                    with journal.open("rb") as stream:
                        require(suffix == "-journal" and stream.read(8) == bytes(8),
                                "Unfinished database transaction. Open and cleanly close Helium first.")
        for directory in TREES | {"Sessions", "Sessions_Encrypted"}:
            tree = folder / directory
            require(not tree.is_symlink(), "Linked profile data is unsupported")
            if not tree.is_dir():
                continue
            for parent, _, files in tree.walk(on_error=raise_error):
                for filename in files:
                    file = parent / filename
                    require(not file.is_symlink() and file.is_file(), "Unsupported linked or special file")
                    name = str(file.relative_to(ROOT))
                    if allowed(name, profiles):
                        sources[name] = file
        for filename in FILES:
            file = folder / filename
            require(not file.is_symlink(), "Linked profile file is unsupported")
            if not file.is_file():
                continue
            name = str(file.relative_to(ROOT))
            if filename in {"Preferences", "Secure Preferences"}:
                sources[name] = settings(filename, file.read_bytes(), profiles)
            elif filename == "Web Data":
                sources[name] = search_data(file)
            else:
                sources[name] = file
        require(f"{profile}/Preferences" in sources, "Missing profile preferences")
    for filename in ("Local State", "Last Version", "First Run"):
        file = ROOT / filename
        require(not file.is_symlink(), "Linked browser files are unsupported")
        if file.is_file():
            sources[filename] = file
    require("Local State" in sources, "Missing Helium local state")
    sources["Local State"] = settings("Local State", sources["Local State"].read_bytes(), profiles)
    return profiles, sources


def raise_error(error):
    raise error


def export(path, dry):
    require(ROOT.is_dir(), "No Helium data directory found")
    profiles, sources = inventory()
    release = version()
    print(f"[INFO] Helium {release} · {len(profiles)} profiles")
    print("[INFO] Preferences, extensions, bookmarks, history, search engines and available tabs")
    print("[INFO] Excludes browser credentials, cookies, site storage, autofill and caches")
    BACKUP.export(path, sources, {"profiles": profiles, "helium": release}, dry, closed)


def validate(metadata, names):
    profiles, release = metadata["profiles"], metadata["helium"]
    require(isinstance(profiles, list) and profiles and len(set(profiles)) == len(profiles)
            and all(PROFILE.fullmatch(p) for p in profiles))
    require("Local State" in names and all(f"{p}/Preferences" in names for p in profiles))
    require(all(allowed(name, profiles) for name in names), "Unexpected file in Helium archive")
    require(re.fullmatch(r"[0-9][0-9a-zA-Z.+:_-]{0,80}", release))
    newer = subprocess.check_output(["vercmp", release, version()], text=True)
    require(int(newer) <= 0, "Update Helium before restoring a newer backup")
    print(f"[INFO] Helium {release} · {len(profiles)} profiles · {len(names)} files")


def verify_profiles(stage, profiles):
    for folder in [stage, *(stage / p for p in profiles)]:
        for name in ("Preferences", "Secure Preferences", "Local State"):
            if (folder / name).is_file():
                raw = (folder / name).read_bytes()
                require(json.loads(settings(name, raw, profiles)) == json.loads(raw),
                        "Unexpected private preferences in archive")
        dest = folder / "Web Data"
        if dest.is_file():
            with closing(sqlite3.connect(dest.as_uri() + "?mode=ro&immutable=1", uri=True)) as db:
                tables = {r[0] for r in db.execute("SELECT name FROM sqlite_master WHERE type='table'")}
                require("keywords" in tables and tables <= {"keywords", "meta"}, "Unexpected web data")


def restore(path, dry):
    require(not ROOT.exists() or (ROOT.is_dir() and
            (not any(ROOT.iterdir()) or (ROOT / "Local State").is_file())),
            "Destination is not a Helium profile directory")
    original = ROOT.stat() if ROOT.exists() else None
    print("[WARN] Replace all existing Helium profiles without a backup")
    if not dry:
        CONFIG.mkdir(parents=True, exist_ok=True)
    with BACKUP.restore(path, validate, parent=CONFIG if CONFIG.exists() else None) as (stage, metadata):
        verify_profiles(stage, metadata["profiles"])
        closed()
        print("[RESTORE] Verified profiles ready for replacement")
        if dry:
            return
        require(not ROOT.is_symlink() and
                (os.path.samestat(original, ROOT.stat()) if original else not ROOT.exists()),
                "Helium data directory changed during import")
        if original:
            subprocess.run(["mv", "-T", "--exchange", "--no-copy", stage, ROOT], check=True)
        else:
            stage.rename(ROOT)
        print("[INFO] Installed verified profiles")


def main():
    prepare_transfer()
    action, filename, preview = sys.argv[1:]
    path = Path(filename)
    require(CONFIG.is_absolute() and ROOT.resolve() == ROOT and not ROOT.is_symlink(),
            "Use a local Helium configuration directory")
    closed()
    if action == "--export":
        export(path, preview == "true")
    elif action == "--import":
        restore(path, preview == "true")
    else:
        raise Invalid("Unknown transfer operation")


if __name__ == "__main__":
    try:
        main()
    except KeyboardInterrupt:
        print("[ERROR] Helium transfer interrupted")
        sys.exit(130)
    except Invalid as error:
        print(f"[ERROR] {error}")
        sys.exit(1)
    except (OSError, EOFError, ValueError, KeyError, TypeError, AttributeError,
            tarfile.TarError, sqlite3.Error, subprocess.SubprocessError) as error:
        print(f"[ERROR] Helium transfer failed · {type(error).__name__}")
        sys.exit(1)
