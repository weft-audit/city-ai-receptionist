from __future__ import annotations

import atexit
import hashlib
import os
import tempfile
from dataclasses import dataclass
from pathlib import Path
from threading import Lock


if os.name == "nt":
    import msvcrt
else:
    import fcntl


_REGISTRY_GUARD = Lock()


@dataclass
class _RegistryEntry:
    stream: object
    refcount: int = 1


_REGISTRY: dict[str, _RegistryEntry] = {}


class StateDirectoryLock:
    """One-process-at-a-time guard for a state directory.

    Multiple stores in the same process share one OS lock handle. Independent
    processes fail closed with ``STATE_DIRECTORY_IN_USE``.
    """

    def __init__(self, directory: Path) -> None:
        self.directory = directory.resolve(strict=False)
        self.key = str(self.directory)
        if os.name == "nt":
            self.key = self.key.casefold()
        digest = hashlib.sha256(self.key.encode("utf-8")).hexdigest()
        self.lock_path = Path(tempfile.gettempdir()) / (
            f"saig-state-{digest[:24]}.lock"
        )
        self._entry: _RegistryEntry | None = None

    def acquire(self) -> None:
        with _REGISTRY_GUARD:
            existing = _REGISTRY.get(self.key)
            if existing is not None:
                existing.refcount += 1
                self._entry = existing
                return

            self.lock_path.parent.mkdir(parents=True, exist_ok=True)
            stream = self.lock_path.open("a+b")
            try:
                stream.seek(0, os.SEEK_END)
                if stream.tell() == 0:
                    stream.write(b"\0")
                    stream.flush()
                stream.seek(0)
                if os.name == "nt":
                    msvcrt.locking(stream.fileno(), msvcrt.LK_NBLCK, 1)
                else:
                    fcntl.flock(
                        stream.fileno(),
                        fcntl.LOCK_EX | fcntl.LOCK_NB,
                    )
            except (OSError, BlockingIOError) as exc:
                stream.close()
                raise RuntimeError("STATE_DIRECTORY_IN_USE") from exc
            entry = _RegistryEntry(stream=stream)
            _REGISTRY[self.key] = entry
            self._entry = entry

    def release(self) -> None:
        with _REGISTRY_GUARD:
            entry = self._entry
            self._entry = None
            if entry is None:
                return
            entry.refcount -= 1
            if entry.refcount > 0:
                return
            if _REGISTRY.get(self.key) is entry:
                _REGISTRY.pop(self.key, None)
            stream = entry.stream
            try:
                stream.seek(0)
                if os.name == "nt":
                    msvcrt.locking(stream.fileno(), msvcrt.LK_UNLCK, 1)
                else:
                    fcntl.flock(stream.fileno(), fcntl.LOCK_UN)
            except (OSError, ValueError):
                pass
            finally:
                stream.close()

    def __del__(self) -> None:
        self.release()


def _release_all() -> None:
    with _REGISTRY_GUARD:
        entries = list(_REGISTRY.values())
        _REGISTRY.clear()
    for entry in entries:
        stream = entry.stream
        try:
            stream.seek(0)
            if os.name == "nt":
                msvcrt.locking(stream.fileno(), msvcrt.LK_UNLCK, 1)
            else:
                fcntl.flock(stream.fileno(), fcntl.LOCK_UN)
        except (OSError, ValueError):
            pass
        finally:
            stream.close()


atexit.register(_release_all)
