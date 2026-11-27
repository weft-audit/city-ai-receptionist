from __future__ import annotations

import json
import os
import tempfile
from pathlib import Path
from threading import RLock
from typing import Any

from .state_lock import StateDirectoryLock


class SessionStore:
    schema_version = "saig-session/v1"

    def __init__(self, directory: Path) -> None:
        self.directory = directory
        self.directory.mkdir(parents=True, exist_ok=True)
        self._lock = RLock()
        self._state_lock = StateDirectoryLock(self.directory)
        self._state_lock.acquire()
        self.last_skip_count = 0
        self.last_skip_reasons: list[str] = []

    def close(self) -> None:
        self._state_lock.release()

    def _path(self, session_id: str) -> Path:
        if not session_id.startswith("saig-") or any(
            char not in "abcdefghijklmnopqrstuvwxyz0123456789-"
            for char in session_id
        ):
            raise ValueError("invalid session id")
        return self.directory / f"{session_id}.json"

    def save(self, snapshot: dict[str, Any]) -> None:
        session_id = str(snapshot["session_id"])
        payload = dict(snapshot)
        payload["schema_version"] = self.schema_version
        with self._lock:
            target = self._path(session_id)
            handle, temp_name = tempfile.mkstemp(
                prefix=f"{session_id}.",
                suffix=".tmp",
                dir=self.directory,
            )
            try:
                with os.fdopen(handle, "w", encoding="utf-8", newline="\n") as stream:
                    json.dump(payload, stream, ensure_ascii=False, indent=2)
                    stream.write("\n")
                    stream.flush()
                    os.fsync(stream.fileno())
                os.replace(temp_name, target)
            finally:
                temp_path = Path(temp_name)
                if temp_path.exists():
                    temp_path.unlink()

    def delete(self, session_id: str) -> bool:
        with self._lock:
            target = self._path(session_id)
            if not target.exists():
                return False
            target.unlink()
            return True

    def load_all(self) -> list[dict[str, Any]]:
        snapshots: list[dict[str, Any]] = []
        skipped: list[str] = []
        with self._lock:
            for path in sorted(self.directory.glob("saig-*.json")):
                try:
                    data = json.loads(path.read_text(encoding="utf-8"))
                    if data.get("schema_version") != self.schema_version:
                        skipped.append(f"{path.name}:SCHEMA_MISMATCH")
                        continue
                    self._path(str(data["session_id"]))
                except (OSError, ValueError, KeyError, json.JSONDecodeError) as exc:
                    skipped.append(f"{path.name}:{type(exc).__name__}")
                    continue
                snapshots.append(data)
            self.last_skip_count = len(skipped)
            self.last_skip_reasons = skipped
        return snapshots

    def __del__(self) -> None:
        try:
            self.close()
        except Exception:
            pass

