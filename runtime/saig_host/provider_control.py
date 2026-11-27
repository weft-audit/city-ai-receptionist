from __future__ import annotations

from collections.abc import Callable
from threading import RLock
from typing import Any

from .narrator import DeepSeekNarrator, DeterministicNarrator, Narrator


class ProviderConfigurationError(RuntimeError):
    def __init__(self, code: str) -> None:
        super().__init__(code)
        self.code = code


class ProviderController:
    """Keeps the active narrator and optional runtime key in process memory only."""

    def __init__(
        self,
        narrator: Narrator,
        *,
        narrator_factory: Callable[[str], Narrator] | None = None,
    ) -> None:
        self._lock = RLock()
        self._narrator = narrator
        self._narrator_factory = narrator_factory or (
            lambda api_key: DeepSeekNarrator(api_key=api_key)
        )
        self._source = self._initial_source(narrator)
        self._last_test: dict[str, Any] | None = None

    @property
    def narrator(self) -> Narrator:
        with self._lock:
            return self._narrator

    @property
    def source(self) -> str:
        with self._lock:
            return self._source

    def status(self) -> dict[str, Any]:
        with self._lock:
            narrator = self._narrator
            available = bool(getattr(narrator, "available", False))
            return {
                "provider": str(getattr(narrator, "name", "deterministic")),
                "model": str(getattr(narrator, "name", "deterministic")),
                "configured": available,
                "source": self._source,
                "persisted": False,
                "last_test": (
                    dict(self._last_test) if self._last_test is not None else None
                ),
            }

    def test_key(self, api_key: str) -> dict[str, Any]:
        with self._lock:
            candidate = self._narrator_factory(api_key)
            result = self._test_narrator(candidate)
            self._last_test = dict(result)
            return result

    def configure(self, api_key: str) -> dict[str, Any]:
        with self._lock:
            candidate = self._narrator_factory(api_key)
            result = self._test_narrator(candidate)
            self._last_test = dict(result)
            if not result.get("ok"):
                raise ProviderConfigurationError(
                    str(result.get("code") or "PROVIDER_TEST_FAILED")
                )
            self._narrator = candidate
            self._source = "runtime"
            return self.status()

    def use_deterministic(self) -> dict[str, Any]:
        with self._lock:
            self._narrator = DeterministicNarrator()
            self._source = "none"
            self._last_test = None
            return self.status()

    @staticmethod
    def _test_narrator(candidate: Narrator) -> dict[str, Any]:
        tester = getattr(candidate, "test_connection", None)
        if not callable(tester):
            return {
                "ok": False,
                "provider": str(getattr(candidate, "name", "unknown")),
                "code": "CONNECTION_TEST_UNAVAILABLE",
            }
        result = tester()
        if not isinstance(result, dict):
            return {
                "ok": False,
                "provider": str(getattr(candidate, "name", "unknown")),
                "code": "INVALID_CONNECTION_TEST_RESULT",
            }
        return {
            "ok": bool(result.get("ok")),
            "provider": str(
                result.get("provider")
                or getattr(candidate, "name", "unknown")
            ),
            "code": str(result.get("code") or "") or None,
            "latency_ms": result.get("latency_ms"),
        }

    @staticmethod
    def _initial_source(narrator: Narrator) -> str:
        if isinstance(narrator, DeterministicNarrator):
            return "none"
        if isinstance(narrator, DeepSeekNarrator) and narrator.available:
            return "environment"
        return "injected"
