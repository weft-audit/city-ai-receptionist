from __future__ import annotations

import hashlib
import json
import os
from datetime import datetime, timezone
from pathlib import Path
from threading import Lock, RLock
from typing import Any
from uuid import uuid4


_LOCAL_LOCKS: dict[str, RLock] = {}
_LOCAL_LOCKS_GUARD = Lock()


def _lock_for(path: Path) -> RLock:
    key = str(path.resolve(strict=False))
    if os.name == "nt":
        key = key.casefold()
    with _LOCAL_LOCKS_GUARD:
        return _LOCAL_LOCKS.setdefault(key, RLock())


class Ledger:
    schema_version = 2

    def __init__(self, path: Path) -> None:
        self.path = path
        self.path.parent.mkdir(parents=True, exist_ok=True)
        self._lock = _lock_for(self.path)
        self._last_hash = self._read_last_hash()

    def _read_last_hash(self) -> str:
        if not self.path.exists():
            return "GENESIS"
        last_hash = "GENESIS"
        with self.path.open("r", encoding="utf-8") as stream:
            for line in stream:
                if not line.strip():
                    continue
                record = json.loads(line)
                last_hash = record["hash"]
        return last_hash

    def append(
        self,
        event_type: str,
        session_id: str,
        state: str,
        payload: dict[str, Any],
        *,
        event_id: str | None = None,
    ) -> dict[str, Any]:
        with self._lock:
            self._last_hash = self._read_last_hash()
            sequence = self._next_sequence()
            event_id = event_id or str(uuid4())
            occurred_at = datetime.now(timezone.utc).isoformat()
            digest = self._digest(
                event_type=event_type,
                session_id=session_id,
                state=state,
                payload=payload,
                previous_hash=self._last_hash,
                sequence=sequence,
                schema_version=self.schema_version,
                event_id=event_id,
                occurred_at=occurred_at,
            )
            record = {
                "schema_version": self.schema_version,
                "event_id": event_id,
                "sequence": sequence,
                "occurred_at": occurred_at,
                "event_type": event_type,
                "session_id": session_id,
                "state": state,
                "payload": payload,
                "previous_hash": self._last_hash,
                "hash": digest,
            }
            with self.path.open("a", encoding="utf-8", newline="\n") as stream:
                stream.write(json.dumps(record, ensure_ascii=False) + "\n")
            self._last_hash = digest
            return record

    def _next_sequence(self) -> int:
        if not self.path.exists():
            return 1
        count = 0
        with self.path.open("r", encoding="utf-8") as stream:
            for line in stream:
                if line.strip():
                    count += 1
        return count + 1

    def read_all(self) -> list[dict[str, Any]]:
        with self._lock:
            if not self.path.exists():
                return []
            with self.path.open("r", encoding="utf-8") as stream:
                return [json.loads(line) for line in stream if line.strip()]

    def delete(self) -> bool:
        with self._lock:
            if not self.path.exists():
                return False
            self.path.unlink()
            self._last_hash = "GENESIS"
            return True

    def last_sequence(self) -> int:
        with self._lock:
            if not self.path.exists():
                return 0
            sequence = 0
            with self.path.open("r", encoding="utf-8") as stream:
                for line in stream:
                    if line.strip():
                        sequence = int(json.loads(line)["sequence"])
            return sequence

    def last_hash(self) -> str:
        with self._lock:
            return self._last_hash

    def verify_chain(self) -> bool:
        with self._lock:
            if not self.path.exists():
                return True
            expected_sequence = 1
            previous_hash = "GENESIS"
            with self.path.open("r", encoding="utf-8") as stream:
                for line in stream:
                    if not line.strip():
                        continue
                    record = json.loads(line)
                    if int(record.get("sequence", -1)) != expected_sequence:
                        return False
                    if record.get("previous_hash") != previous_hash:
                        return False
                    try:
                        schema_version = int(record.get("schema_version", 1))
                    except (TypeError, ValueError):
                        return False
                    if schema_version not in {1, self.schema_version}:
                        return False
                    expected_hash = self._digest(
                        event_type=str(record.get("event_type", "")),
                        session_id=str(record.get("session_id", "")),
                        state=str(record.get("state", "")),
                        payload=record.get("payload", {}),
                        previous_hash=previous_hash,
                        sequence=expected_sequence,
                        schema_version=schema_version,
                        event_id=str(record.get("event_id", "")),
                        occurred_at=str(record.get("occurred_at", "")),
                    )
                    if record.get("hash") != expected_hash:
                        return False
                    previous_hash = expected_hash
                    expected_sequence += 1
            return previous_hash == self._last_hash

    def health(self) -> dict[str, Any]:
        chain_ok = self.verify_chain()
        return {
            "status": "OK" if chain_ok else "BLOCKED",
            "chain_ok": chain_ok,
            "events": self.last_sequence(),
            "last_event_hash": self.last_hash() if chain_ok else "",
            "reason_code": "LEDGER_READY" if chain_ok else "LEDGER_CHAIN_INVALID",
        }

    @staticmethod
    def _digest(
        *,
        event_type: str,
        session_id: str,
        state: str,
        payload: dict[str, Any],
        previous_hash: str,
        sequence: int,
        schema_version: int = 1,
        event_id: str = "",
        occurred_at: str = "",
    ) -> str:
        body: dict[str, Any] = {
            "event_type": event_type,
            "session_id": session_id,
            "state": state,
            "payload": payload,
            "previous_hash": previous_hash,
            "sequence": sequence,
        }
        if schema_version >= 2:
            body.update(
                {
                    "schema_version": schema_version,
                    "event_id": event_id,
                    "occurred_at": occurred_at,
                }
            )
        canonical = json.dumps(
            body,
            ensure_ascii=False,
            sort_keys=True,
            separators=(",", ":"),
        )
        return hashlib.sha256(canonical.encode("utf-8")).hexdigest()

