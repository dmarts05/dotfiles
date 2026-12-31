"""End-to-end tests with disposable profiles and real age passphrase prompts."""
import io
import json
import os
import pty
import select
import sqlite3
import subprocess
import tarfile
import tempfile
import time
import unittest
from pathlib import Path

REPO = Path(__file__).resolve().parents[1]
PASSWORD = b"throwaway test data"


class BackupTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.home = Path(tmp.name)
        self.config = self.home / ".config"
        self.root = self.config / "net.imput.helium"
        self.profile = self.root / "Default"
        self.profile.mkdir(parents=True)
        self.archive = self.home / "backup with spaces.age"
        self.stub("pgrep", "exit 1")
        self.stub("pacman", "echo helium-browser-bin 0.23.4.1-1")
        self.env = dict(os.environ, HOME=str(self.home), XDG_CONFIG_HOME=str(self.config),
                        PATH=str(self.home) + ":" + os.environ["PATH"])
        (self.root / "Local State").write_text(json.dumps({
            "profile": {"info_cache": {"Default": {"name": "Main", "user_name": "sensitive"}}},
            "os_crypt": {"key": "sensitive"},
        }))
        (self.profile / "Preferences").write_text(json.dumps({
            "profile": {"name": "Main", "password_hash_data_list": ["sensitive"]},
            "browser": {"theme": "test"}, "autofill": {"data": "sensitive"},
        }))
        for name in ("Bookmarks", "History", "Sessions/Session_12", "Extensions/id/manifest.json",
                     "Local Extension Settings/id/000001.ldb"):
            file = self.profile / name
            file.parent.mkdir(parents=True, exist_ok=True)
            file.write_text("test data")
        for name in ("Login Data", "Cookies", "Account Web Data", "Network/Cookies",
                     "Session Storage/data", "Local Storage/data", "Cache/data", "IndexedDB/data"):
            file = self.profile / name
            file.parent.mkdir(parents=True, exist_ok=True)
            file.write_text("sensitive")
        db = sqlite3.connect(self.profile / "Web Data")
        db.executescript("""
            CREATE TABLE keywords (id INTEGER PRIMARY KEY, keyword TEXT);
            INSERT INTO keywords VALUES (1,'engine');
            CREATE TABLE autofill (value TEXT);
            INSERT INTO autofill VALUES ('sensitive');
        """)
        db.close()

    def stub(self, name, body):
        file = self.home / name
        file.write_text("#!/bin/sh\n" + body + "\n")
        file.chmod(0o700)

    def invoke(self, *args, success=True, password=PASSWORD, interrupt=False):
        pid, terminal = pty.fork()
        if pid == 0:
            os.chdir(self.home)
            os.execvpe(args[0], args, self.env)
        output = pending = b""
        end = time.monotonic() + 25
        try:
            while True:
                if not select.select([terminal], [], [], max(0, end-time.monotonic()))[0]:
                    os.killpg(pid, 9)
                    self.fail("Timed out: " + repr(output))
                try:
                    block = os.read(terminal, 4096)
                except OSError:
                    break
                if not block:
                    break
                pending += block
                output += block
                if b"passphrase" in pending.lower() and b":" in pending.split(b"passphrase")[-1]:
                    os.write(terminal, b"\x03" if interrupt else password + b"\n")
                    pending = b""
        finally:
            os.close(terminal)
            _, status = os.waitpid(pid, 0)
        self.assertEqual(status == 0, success, output)
        self.assertNotIn(b"sensitive", output)
        return output

    def transfer(self, action, *options, **kwargs):
        return self.invoke(str(REPO/"install.sh"), "--"+action+"-helium", self.archive.name, *options, **kwargs)

    def test_codex(self):
        codex = self.home / ".codex"
        skill = codex / "skills/demo"
        skill.mkdir(parents=True)
        (skill / "SKILL.md").write_text("Example")
        (skill / ".env").write_text("sensitive")
        (skill / "run.sh").write_text("echo sample")
        (skill / "run.sh").chmod(0o700)
        (codex / "auth.json").write_text("sensitive")
        (codex / "config.toml").write_text(
            '[mcp_servers.foo]\nurl = "https://example.org/mcp"\n'
            '[mcp_servers.foo.http_headers]\nAuthorization = "sensitive"\n')
        install = str(REPO/"install.sh")
        self.invoke(install, "--export-codex-work", self.archive.name)
        self.assertEqual(self.archive.stat().st_mode & 0o777, 0o600)
        self.assertTrue(self.archive.read_bytes().startswith(b"age-encryption.org/v1"))
        self.invoke(install, "--export-codex-work", self.archive.name, success=False)
        output = self.transfer("import", success=False)
        self.assertIn(b"different application", output)
        self.assertTrue((self.profile / "Cookies").exists())
        codex.rename(self.home / "original")
        restore = [install, "--work", "--only", "codex", "--import-codex-work", self.archive.name]
        self.invoke(*restore, "--dry-run")
        self.invoke(*restore, success=False, password=b"wrong")
        self.assertFalse(codex.exists())
        self.invoke(*restore)
        work = (codex / "work.config.toml").read_text()
        self.assertIn("example.org", work)
        self.assertNotIn("sensitive", work)
        self.assertFalse((codex / "auth.json").exists())
        self.assertFalse((skill / ".env").exists())
        self.assertEqual((skill / "SKILL.md").read_text(), "Example")
        self.assertEqual((skill / "run.sh").stat().st_mode & 0o777, 0o700)
        self.assertIn(b"Up to date 1", self.invoke(*restore))
        # A second machine has local work-only additions and unrelated private state.
        preserved = {
            "config.toml": 'model = "local"\n[apps._default]\nenabled = false\n[projects."/project"]\ntrust_level = "trusted"\n',
            "personal.config.toml": '# personal settings\nmodel = "personal"\n',
            "history.jsonl": "local history",
            "auth.json": "local account",
            "sessions/example.jsonl": "conversation",
            "skills/.system/builtin/SKILL.md": "built-in",
            "skills/demo/.env": "private",
            "skills/unmanaged/notes.md": "not a skill",
        }
        for name, value in preserved.items():
            dest = codex / name
            dest.parent.mkdir(parents=True, exist_ok=True)
            dest.write_text(value)
        old = codex / "skills/obsolete"
        old.mkdir()
        (old / "SKILL.md").write_text("obsolete")
        (skill / "stale.py").write_text("old script")
        (skill / "run.sh").chmod(0o600)
        previous = '[mcp_servers.extra]\nurl = "https://old.invalid"\n[plugins.unused]\nenabled = true\n'
        (codex / "work.config.toml").write_text(previous)
        self.invoke(*restore, "--dry-run")
        self.assertTrue(old.exists())
        self.assertEqual((codex / "work.config.toml").read_text(), previous)
        self.invoke(*restore)
        self.assertEqual((codex / "work.config.toml").read_text(), work)
        self.assertFalse(old.exists())
        self.assertFalse((skill / "stale.py").exists())
        self.assertEqual((skill / "run.sh").stat().st_mode & 0o777, 0o700)
        for name, value in preserved.items():
            self.assertEqual((codex / name).read_text(), value)
        backups = self.home / ".local/state/dotfiles/backups"
        saved = next(backups.glob("*/skills/obsolete/SKILL.md"))
        self.assertEqual(saved.read_text(), "obsolete")
        self.assertEqual((saved.parents[2] / "work.config.toml").read_text(), previous)
        self.assertIn(b"Up to date 1", self.invoke(*restore))
        skill.rename(self.home / "elsewhere")
        skill.symlink_to(self.home / "elsewhere")
        self.invoke(*restore, success=False)

    def test_roundtrip(self):
        other = self.root / "Profile 2"
        other.mkdir()
        (other / "Preferences").write_text('{"browser":{"theme":"second"}}')
        self.transfer("export", "--dry-run")
        self.assertFalse(self.archive.exists())
        self.transfer("export")
        self.assertEqual(self.archive.stat().st_mode & 0o777, 0o600)
        self.transfer("export", success=False)
        old = self.root / "old"
        old.write_text("keep until verified")
        wrong = self.invoke(str(REPO/"install.sh"), "--work", "--only", "codex",
                            "--import-codex-work", self.archive.name, success=False)
        self.assertIn(b"different application", wrong)
        self.transfer("import", "--dry-run")
        self.transfer("import", password=b"wrong", success=False)
        self.stub("pacman", "echo helium-browser-bin 0.22.0-1")
        self.transfer("import", success=False)
        self.assertTrue(old.exists())
        self.stub("pacman", "echo helium-browser-bin 0.23.4.1-1")
        self.transfer("import")
        self.assertFalse(old.exists())
        self.assertIn("second", (other / "Preferences").read_text())
        self.assertIn("Main", (self.root / "Local State").read_text())
        for file in self.root.rglob("*"):
            if file.is_file():
                self.assertNotIn(b"sensitive", file.read_bytes())
        for name in ("Bookmarks", "History", "Sessions/Session_12", "Extensions/id/manifest.json",
                     "Local Extension Settings/id/000001.ldb"):
            self.assertEqual((self.profile / name).read_text(), "test data")
        db = sqlite3.connect(self.profile / "Web Data")
        self.assertEqual(db.execute("SELECT keyword FROM keywords").fetchone(), ("engine",))
        self.assertEqual(db.execute("SELECT name FROM sqlite_master").fetchall(), [("keywords",)])
        db.close()
        self.assertFalse((self.config / "dotfiles/profile").exists())
        self.assertEqual(list(self.config.iterdir()), [self.root])

    def test_failure(self):
        self.stub("pgrep", "exit 0")
        self.transfer("export", success=False)
        self.stub("pgrep", "exit 1")
        self.transfer("export", success=False, interrupt=True)
        self.assertFalse(self.archive.exists())
        self.transfer("export")
        self.archive.write_bytes(self.archive.read_bytes()[:-10])
        self.transfer("import", success=False)
        self.assertTrue((self.profile / "Cookies").exists())
        self.assertEqual(list(self.config.iterdir()), [self.root])

    def test_unsafe(self):
        for case in ("symlink", "traversal", "checksum"):
            with self.subTest(case=case):
                self.bad_archive(case)

    def bad_archive(self, case):
        raw = self.home / "test.tar"
        with tarfile.open(raw, "w") as archive:
            data = json.dumps({"format":1, "helium":"0.23.4.1-1", "profiles":["Default"],
                "files":{"Local State":[0,"0"*64],"Default/Preferences":[0,"0"*64]}}).encode()
            entry = tarfile.TarInfo("manifest.json")
            entry.size = len(data)
            archive.addfile(entry, io.BytesIO(data))
            entry = tarfile.TarInfo("../../outside" if case == "traversal" else "Local State")
            if case == "symlink":
                entry.type = tarfile.SYMTYPE
                entry.linkname = "../../outside"
            archive.addfile(entry)
        subprocess.run(["zstd", "-qf", raw], check=True)
        self.invoke("age", "-p", "-o", str(self.archive), "test.tar.zst")
        output = self.transfer("import", success=False)
        self.assertIn(b"checksum mismatch" if case == "checksum" else b"unsafe archive entry", output)
        self.assertTrue((self.profile / "Cookies").exists())
        self.assertFalse((self.home / "outside").exists())


if __name__ == "__main__":
    unittest.main()
