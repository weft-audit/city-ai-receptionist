from __future__ import annotations

import hashlib
import hmac
import secrets
import time
from dataclasses import dataclass, field


@dataclass(frozen=True)
class LanSecurityConfig:
    enabled: bool = False
    pairing_code: str | None = None
    allowed_origins: tuple[str, ...] = ()
    cookie_secure: bool = False
    cookie_name: str = "saig_lan_access"
    session_ttl_seconds: int = 8 * 60 * 60
    one_time_pairing: bool = True

    def __post_init__(self) -> None:
        if not self.enabled:
            return
        if not self.pairing_code or len(self.pairing_code) < 12:
            raise ValueError("temporary LAN pairing code must have at least 12 characters")
        if not self.allowed_origins:
            raise ValueError("temporary LAN mode requires at least one allowed origin")
        if any(origin == "*" or not origin.startswith(("http://", "https://")) for origin in self.allowed_origins):
            raise ValueError("allowed origins must be explicit http(s) origins")


class PairingRateLimitedError(RuntimeError):
    pass


@dataclass
class LanAccessManager:
    config: LanSecurityConfig
    _pairing_digest: bytes | None = field(init=False, default=None)
    _pairing_available: bool = field(init=False, default=False)
    _tokens: dict[str, float] = field(init=False, default_factory=dict)
    _attempts: dict[str, list[float]] = field(init=False, default_factory=dict)
    max_attempts: int = 5
    attempt_window_seconds: int = 60

    def __post_init__(self) -> None:
        if self.config.pairing_code:
            self._pairing_digest = hashlib.sha256(
                self.config.pairing_code.encode("utf-8")
            ).digest()
            self._pairing_available = self.config.enabled

    @property
    def enabled(self) -> bool:
        return self.config.enabled

    @property
    def cookie_name(self) -> str:
        return self.config.cookie_name

    def origin_allowed(self, origin: str | None) -> bool:
        if not self.enabled:
            return True
        if not origin:
            return False
        normalized = origin.rstrip("/")
        return normalized in {
            allowed.rstrip("/") for allowed in self.config.allowed_origins
        }

    def pair(self, code: str, client_key: str) -> str | None:
        if not self.enabled or not self._pairing_available:
            return None
        now = time.monotonic()
        attempts = [
            value
            for value in self._attempts.get(client_key, [])
            if now - value < self.attempt_window_seconds
        ]
        if len(attempts) >= self.max_attempts:
            self._attempts[client_key] = attempts
            raise PairingRateLimitedError("too many pairing attempts")
        supplied = hashlib.sha256(code.encode("utf-8")).digest()
        attempts.append(now)
        self._attempts[client_key] = attempts
        if self._pairing_digest is None or not hmac.compare_digest(
            supplied,
            self._pairing_digest,
        ):
            return None
        self._attempts.pop(client_key, None)
        if self.config.one_time_pairing:
            self._pairing_available = False
        token = secrets.token_urlsafe(32)
        self._tokens[hashlib.sha256(token.encode("utf-8")).hexdigest()] = (
            now + self.config.session_ttl_seconds
        )
        return token

    def authorized(self, token: str | None) -> bool:
        if not self.enabled:
            return True
        if not token:
            return False
        now = time.monotonic()
        expired = [
            digest
            for digest, expires_at in self._tokens.items()
            if expires_at <= now
        ]
        for digest in expired:
            self._tokens.pop(digest, None)
        digest = hashlib.sha256(token.encode("utf-8")).hexdigest()
        return digest in self._tokens
