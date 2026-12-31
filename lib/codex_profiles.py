"""Reconcile local Codex profiles without linking private state into Stow."""
import argparse
import json
import os
import re
import sys
import tarfile
import tempfile
import tomllib
from datetime import datetime
from pathlib import Path
from urllib.parse import urlsplit

from backup import Backup, Invalid, prepare_transfer, require

try:
    import tomlkit
    from tomlkit.exceptions import TOMLKitError
except ModuleNotFoundError:
    # Export and preview are available before the first package installation.
    tomlkit = None
    TOMLKitError = tomllib.TOMLDecodeError

HOME = Path.home()
ROOT = HOME / ".codex"
SKILLS = ROOT / "skills"
DEFAULTS = tomllib.loads(Path(__file__).with_name("codex-defaults.toml").read_text())
INTEGRATIONS = ("plugins", "mcp_servers", "apps", "skills")
BACKUP = Backup("codex-work", ROOT, 32 * 1024 * 1024, 4096)


def merge(target, source, overwrite=True):
    for key, value in source.items():
        if isinstance(value, dict) and isinstance(target.get(key), dict):
            merge(target[key], value, overwrite)
        elif overwrite or key not in target:
            target[key] = value


def local_file(path):
    if path.resolve() != path or (path.exists() and not path.is_file()):
        raise ValueError(f"Expected a local regular file at {path}")
    return path.read_bytes() if path.exists() else None


def read_config(name, originals):
    data = originals[ROOT / name] = local_file(ROOT / name)
    parse = tomlkit.parse if tomlkit else tomllib.loads
    return parse((data or b"").decode())


def skill_files():
    if SKILLS.is_symlink():
        raise ValueError("Cannot migrate a linked skills directory")
    for folder in sorted(SKILLS.iterdir()) if SKILLS.is_dir() else ():
        if not folder.name.startswith(".") and (folder / "SKILL.md").is_file():
            yield folder / "SKILL.md"


def portable(config):
    # Rebuild a narrow interchange format. Never serialize the whole config,
    # environment, HTTP headers, project tables, or plugin/hook trust records.
    data = {}
    for key in ("model", "model_reasoning_effort", "service_tier", "approvals_reviewer"):
        if isinstance(config.get(key), str):
            data[key] = config[key]
    for kind in ("plugins", "apps"):
        data[kind] = {key: {"enabled": entry["enabled"]}
                      for key, entry in config.get(kind, {}).items()
                      if isinstance(entry.get("enabled"), bool)}
    servers = data["mcp_servers"] = {}
    for name, server in config.get("mcp_servers", {}).items():
        if "url" in server:
            url = urlsplit(server["url"])
            if (url.scheme != "https" or not url.hostname or url.username is not None
                    or url.query or url.fragment):
                raise ValueError("MCP URL contains private parameters or is not HTTPS")
            item = {"url": server["url"]}
        elif server.get("command") == "npx" and server.get("args") == ["-y", "chrome-devtools-mcp@latest"]:
            item = {"command": "npx", "args": server["args"]}
        else:
            raise ValueError("Unsupported local MCP command in private export")
        if isinstance(server.get("enabled"), bool):
            item["enabled"] = server["enabled"]
        env = server.get("bearer_token_env_var")
        if env is not None:
            if not re.fullmatch(r"[A-Za-z_][A-Za-z_0-9]*", env):
                raise ValueError("Invalid MCP environment variable name")
            item["bearer_token_env_var"] = env
        servers[name] = item
    rules = []
    for rule in config.get("skills", {}).get("config", []):
        if "name" in rule:
            name = rule["name"]
        elif Path(rule["path"]).parent.parent == SKILLS:
            name = Path(rule["path"]).parent.name
        else:
            continue
        if not isinstance(name, str) or not isinstance(rule["enabled"], bool):
            raise ValueError("Invalid skill rule")
        rules.append({"name": name, "enabled": rule["enabled"]})
    if rules:
        data["skills"] = {"config": rules}
    return data


def skill_path(name):
    path = Path(name)
    if (path.is_absolute() or len(path.parts) < 3 or path.parts[0] != "skills"
            or any(part.startswith(".") or part in {"node_modules", "__pycache__", "cache"}
                   for part in path.parts)
            or path.stem.lower() in {"auth", "credentials", "secrets", "tokens", "history"}
            or path.suffix not in {".md", ".py", ".sh"} or str(path) != name):
        raise ValueError("Invalid skill archive path")
    return ROOT / path


def check_content(data):
    if re.search(rb"-----BEGIN [^-]*PRIVATE KEY-----|\b(?:sk-|ghp_|github_pat_)[\w-]{20,}"
                 rb"|(?:TOKEN|PASSWORD|SECRET|API_KEY)\s*=\s*['\x22]?[a-zA-Z0-9_-]{12,}", data):
        raise ValueError("Possible credential in the private bundle")


def managed_skills():
    """Only prune files that the same exporter owns. Leave secrets and built-ins alone."""
    for manifest in skill_files():
        for file in sorted(manifest.parent.rglob("*")):
            if not file.is_file():
                continue
            name = str(file.relative_to(ROOT))
            try:
                skill_path(name)
            except ValueError:
                continue
            yield name, file


def export_bundle(path, work, dry):
    sources = {"work.json": json.dumps(portable(work)).encode()}
    executable = []
    remaining = BACKUP.max_bytes - len(sources["work.json"])
    for name, file in managed_skills():
        remaining -= file.stat().st_size
        require(remaining >= 0 and len(sources) < BACKUP.max_files, "Work bundle too large")
        sources[name] = local_file(file)
        if os.access(file, os.X_OK):
            executable.append(name)
    for data in sources.values():
        check_content(data)
    print(f"[INFO] Private work settings and {len(sources)-1} skill files")
    BACKUP.export(path, sources, {"executable": executable}, dry)


def validate(metadata, names):
    require("work.json" in names, "Missing Codex work configuration")
    executable = metadata["executable"]
    require(isinstance(executable, list) and set(executable) <= names - {"work.json"})
    for name in names - {"work.json"}:
        folder = skill_path(name).relative_to(SKILLS).parts[0]
        require(f"skills/{folder}/SKILL.md" in names, "Incomplete skill in work archive")


def import_bundle(path):
    files = {}
    with BACKUP.restore(path, validate) as (stage, metadata):
        raw = (stage / "work.json").read_bytes()
        check_content(raw)
        config = json.loads(raw)
        require(portable(config) == config, "Unexpected configuration in work archive")
        executable = set(metadata["executable"])
        for file in (stage / "skills").rglob("*"):
            if file.is_file():
                name = str(file.relative_to(stage))
                data = file.read_bytes()
                check_content(data)
                files[skill_path(name)] = (data, 0o700 if name in executable else 0o600)
    print(f"[INFO] Validated private work settings and {len(files)} skill files")
    return config, files


def write_file(path, data, mode):
    path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=path.parent) as folder:
        staged = Path(folder) / "new"
        staged.write_bytes(data)
        staged.chmod(mode)
        staged.replace(path)


def publish(files, originals, dry, stale):
    changes = {}
    for path, (data, mode) in files.items():
        old = local_file(path)
        if path in originals and originals[path] != old:
            raise ValueError(f"{path} changed during sync")
        if old != data or (old is not None and path.stat().st_mode & 0o700 != mode):
            changes[path] = old
    if changes:
        print(f"[CONFIGURE] {len(changes)} Codex files")
    if stale:
        print(f"[REMOVE] {len(stale)} obsolete work skill files")
        for path in stale:
            changes[path] = local_file(path)
    if not changes:
        return
    if dry:
        return
    if any(old is not None for old in changes.values()):
        parent = HOME / ".local/state/dotfiles/backups"
        parent.mkdir(mode=0o700, parents=True, exist_ok=True)
        backup = Path(tempfile.mkdtemp(prefix=datetime.now().strftime("%Y%m%d-%H%M%S-codex-"), dir=parent))
        print(f"[BACKUP] {backup}")
        for path, old in changes.items():
            if old is not None:
                write_file(backup / path.relative_to(ROOT), old, path.stat().st_mode & 0o700)
    for path, old in changes.items():
        if local_file(path) != old:
            raise ValueError(f"{path} changed during sync")
        if path in stale:
            path.unlink()
        else:
            write_file(path, *files[path])
    # Stop at the skills root and preserve directories containing private files.
    parents = {parent for path in stale for parent in path.parents if SKILLS in parent.parents}
    for folder in sorted(parents, key=lambda p: len(p.parts), reverse=True):
        if not any(folder.iterdir()):
            folder.rmdir()


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--dry-run", action="store_true")
    action = parser.add_mutually_exclusive_group()
    action.add_argument("--export", type=Path)
    action.add_argument("--import", dest="restore", type=Path)
    args = parser.parse_args()
    if args.export or args.restore:
        prepare_transfer()
    originals = {}
    files = {}
    stale = set()
    if args.restore:
        work, files = import_bundle(args.restore)
        originals[ROOT / "work.config.toml"] = local_file(ROOT / "work.config.toml")
        stale = {file for _, file in managed_skills() if file not in files}
        print("[INFO] Replace work configuration and managed skills from the archive")
    else:
        work = read_config("work.config.toml", originals)
    configs = {"work.config.toml": work}
    # Normal provisioning migrates legacy integrations. Explicit imports own
    # only the work layer and initialize other layers solely on fresh machines.
    if not args.restore or not os.path.lexists(ROOT / "config.toml"):
        base = read_config("config.toml", originals)
        for key in INTEGRATIONS:
            if key in base:
                merge(work, {key: base.pop(key)}, overwrite=False)
        merge(base, DEFAULTS, overwrite=False)
        configs["config.toml"] = base
    if args.export:
        export_bundle(args.export, work.unwrap() if tomlkit else work, args.dry_run)
        return
    manifests = {p for p in files if p.name == "SKILL.md"} if args.restore else set(skill_files())
    manifests.update((HOME / ".agents/skills").glob("*/SKILL.md"))
    if not args.restore or not os.path.lexists(ROOT / "personal.config.toml"):
        personal = read_config("personal.config.toml", originals)
        configs["personal.config.toml"] = personal
        merge(personal, {"features": {"apps": False, "hooks": False}})
        for kind in ("apps", "plugins"):
            names = set(work.get(kind, {})) | set(personal.get(kind, {})) | {"_default"}
            for name in sorted(names):
                merge(personal, {kind: {name: {"enabled": False}}})
        # Work servers only exist in the work layer. Disable any pre-existing
        # personal servers in place without copying private endpoints across.
        for server in personal.get("mcp_servers", {}).values():
            server["enabled"] = False
        skills = personal.setdefault("skills", {})
        rules = skills.setdefault("config", [])
        for rule in rules:
            rule["enabled"] = False
        existing = {rule.get("path") for rule in rules}
        for path in sorted(manifests):
            if str(path) not in existing:
                rules.append({"path": str(path), "enabled": False})
    print(f"[INFO] Work · {len(work.get('mcp_servers', {}))} MCP servers · {len(manifests)} user skills")
    if "personal.config.toml" in configs:
        print("[INFO] Personal · shared preferences, user integrations disabled")
    else:
        print("[INFO] Personal · existing settings preserved")
    if not tomlkit:
        if args.dry_run:
            print("[CHECK] File comparison requires python-tomlkit from the base packages")
            return
        raise ValueError("Install python-tomlkit from the base packages to write Codex profiles")
    for name, doc in configs.items():
        text = tomlkit.dumps(doc)
        tomllib.loads(text)
        files[ROOT / name] = (text.encode(), 0o600)
    publish(files, originals, args.dry_run, stale)


if __name__ == "__main__":
    try:
        main()
    except KeyboardInterrupt:
        print("[ERROR] Codex transfer interrupted")
        sys.exit(130)
    except Invalid as error:
        print(f"[ERROR] {error}")
        sys.exit(1)
    except (OSError, EOFError, ValueError, tarfile.TarError, TOMLKitError,
            TypeError, KeyError, AttributeError) as error:
        # Parser errors can contain private config fragments.
        print(f"[ERROR] Codex profiles · {error if type(error) is ValueError else type(error).__name__}")
        sys.exit(1)
