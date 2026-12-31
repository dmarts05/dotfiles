"""Streaming, encrypted backups shared by the installer transfer commands."""
import hashlib
import io
import json
import os
import re
import shutil
import signal
import subprocess
import tarfile
import tempfile
from contextlib import contextmanager
from dataclasses import dataclass
from pathlib import Path

REPO = Path(__file__).resolve().parents[1]
MAX_MANIFEST = 32 * 1024 * 1024


class Invalid(Exception):
    pass


def require(condition, message="Invalid backup"):
    if not condition:
        raise Invalid(message)


def reader(source):
    return io.BytesIO(source) if isinstance(source, bytes) else source.open("rb")


def describe(source):
    with reader(source) as stream:
        size = stream.seek(0, 2)
        stream.seek(0)
        return [size, hashlib.file_digest(stream, "sha256").hexdigest()]


class CheckedReader:
    """Verify the exact bytes fed to tar against the inventory."""
    def __init__(self, stream):
        self.stream = stream
        self.digest = hashlib.sha256()

    def read(self, size):
        block = self.stream.read(size)
        self.digest.update(block)
        return block


@contextmanager
def pipeline(file, exporting):
    # age reads the passphrase from the controlling terminal, never from argv.
    with subprocess.Popen(["age", "-p"] if exporting else ["age", "-d"],
                          stdin=subprocess.PIPE if exporting else file,
                          stdout=file if exporting else subprocess.PIPE) as age:
        try:
            with subprocess.Popen(["zstd", "-q", "-c" if exporting else "-dc"],
                                  stdin=subprocess.PIPE if exporting else age.stdout,
                                  stdout=age.stdin if exporting else subprocess.PIPE) as zstd:
                (age.stdin if exporting else age.stdout).close()
                try:
                    with (zstd.stdin if exporting else zstd.stdout) as stream:
                        yield stream
                    require(zstd.wait() == 0, "Compression or decompression failed")
                finally:
                    if zstd.poll() is None:
                        zstd.terminate()
            require(age.wait() == 0, "Archive encryption or authentication failed")
        finally:
            if age.poll() is None:
                age.terminate()


def add(archive, name, size, stream):
    entry = tarfile.TarInfo(name)
    entry.size = size
    entry.mode = 0o600
    archive.addfile(entry, stream)


def validate_entries(entries, limit, count):
    require(isinstance(entries, dict) and 0 < len(entries) <= count, "Invalid archive file count")
    total = 0
    for name, (size, checksum) in entries.items():
        parts = name.split("/")
        require(name != "manifest.json" and not any(p in {"", ".", ".."} for p in parts)
                and "\\" not in name and "\0" not in name, "Unsafe archive path")
        require(type(size) is int and size >= 0 and re.fullmatch("[0-9a-f]{64}", checksum),
                "Invalid file in manifest")
        total += size
    require(total <= limit, "Archive data exceeds the size limit")
    return total


@dataclass(frozen=True)
class Backup:
    app: str
    root: Path
    max_bytes: int
    max_files: int

    def check_path(self, path):
        resolved = path.resolve()
        require(not self.root.resolve().is_relative_to(REPO) and
                not resolved.is_relative_to(REPO) and not resolved.is_relative_to(self.root.resolve()),
                "Keep backups outside the repository and application directory")

    def export(self, path, sources, metadata, dry, before_publish=None):
        self.check_path(path)
        require(not os.path.lexists(path), "Destination already exists")
        require(path.parent.is_dir(), "Destination directory does not exist")
        entries = {name: describe(source) for name, source in sources.items()}
        total = validate_entries(entries, self.max_bytes, self.max_files)
        manifest = json.dumps(dict(metadata, format=1, app=self.app, files=entries)).encode()
        require(len(manifest) <= MAX_MANIFEST, "Archive manifest too large")
        print(f"[EXPORT] {len(entries)} files · {total/1024**2:.1f} MiB · Zstandard + age")
        if dry:
            return
        with tempfile.NamedTemporaryFile(dir=path.parent) as tmp:
            with pipeline(tmp, True) as stream, tarfile.open(fileobj=stream, mode="w|") as archive:
                add(archive, "manifest.json", len(manifest), io.BytesIO(manifest))
                for name, source in sources.items():
                    with reader(source) as content:
                        checked = CheckedReader(content)
                        size, checksum = entries[name]
                        add(archive, name, size, checked)
                        require(not content.read(1) and checked.digest.hexdigest() == checksum,
                                "Source changed during export. Retry the backup.")
            if before_publish:
                before_publish()
            os.fsync(tmp.fileno())
            os.link(tmp.name, path)
            print(f"[INFO] Encrypted archive · {tmp.tell()/1024**2:.1f} MiB")

    def unpack(self, stream, stage, validate):
        with tarfile.open(fileobj=stream, mode="r|", stream=True) as archive:
            first = archive.next()
            require(first and first.isfile() and not first.issparse() and first.name == "manifest.json"
                    and 0 < first.size <= MAX_MANIFEST)
            metadata = json.load(archive.extractfile(first))
            require(metadata.pop("format") == 1, "Unsupported backup format")
            # Early Helium archives identified themselves by the version field.
            app = metadata.pop("app", "helium" if "helium" in metadata else None)
            require(app == self.app, "Backup belongs to a different application")
            entries = metadata.pop("files")
            total = validate_entries(entries, self.max_bytes, self.max_files)
            validate(metadata, entries.keys())
            require(shutil.disk_usage(stage).free > total + 4096 * len(entries), "Insufficient staging space")
            while member := archive.next():
                require(member.isfile() and not member.issparse() and member.name in entries,
                        "Unexpected, duplicate or unsafe archive entry")
                size, checksum = entries.pop(member.name)
                require(member.size == size)
                dest = stage / member.name
                dest.parent.mkdir(parents=True, exist_ok=True)
                with dest.open("xb") as target:
                    shutil.copyfileobj(archive.extractfile(member), target)
                require(describe(dest) == [size, checksum], "File checksum mismatch")
            require(not entries, "Incomplete archive")
        # Drain the stream before publication so age authenticates the final bytes.
        while block := stream.read(65536):
            require(not block.strip(b"\0"), "Trailing archive content")
        return metadata

    @contextmanager
    def restore(self, path, validate, *, parent=None):
        self.check_path(path)
        require(path.is_file(), "Cannot find the encrypted archive")
        print("[INFO] Decrypting and checking the archive")
        with tempfile.TemporaryDirectory(dir=parent) as temp:
            stage = Path(temp) / "data"
            stage.mkdir(mode=0o700)
            with path.open("rb") as file, pipeline(file, False) as stream:
                metadata = self.unpack(stream, stage, validate)
            yield stage, metadata


def interrupted(signum, frame):
    raise KeyboardInterrupt


def prepare_transfer():
    os.umask(0o077)
    signal.signal(signal.SIGTERM, interrupted)
