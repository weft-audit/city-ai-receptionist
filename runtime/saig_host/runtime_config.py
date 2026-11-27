from __future__ import annotations

import ipaddress
import os
from dataclasses import dataclass
from typing import Mapping
from urllib.parse import urlsplit

from .security import LanSecurityConfig


LOOPBACK_HOSTS = {"127.0.0.1", "localhost", "::1"}


@dataclass(frozen=True)
class RuntimeConfig:
    host: str
    port: int
    security: LanSecurityConfig


def is_loopback_host(host: str) -> bool:
    value = host.strip().lower()
    if value in LOOPBACK_HOSTS:
        return True
    try:
        return ipaddress.ip_address(value).is_loopback
    except ValueError:
        return False


def _boolean(value: str | None, *, default: bool = False) -> bool:
    if value is None:
        return default
    return value.strip().lower() in {"1", "true", "yes", "on"}


def _parse_allowed_origins(raw: str) -> tuple[str, ...]:
    origins = []
    for item in raw.split(","):
        value = item.strip()
        if not value:
            continue
        parsed = urlsplit(value)
        if (
            parsed.scheme not in {"http", "https"}
            or not parsed.netloc
            or parsed.path not in {"", "/"}
            or parsed.query
            or parsed.fragment
        ):
            raise ValueError("SAIG_ALLOWED_ORIGINS entries must be explicit origins")
        origins.append(f"{parsed.scheme}://{parsed.netloc}".lower())
    if not origins:
        raise ValueError("SAIG_ALLOWED_ORIGINS must not be empty")
    return tuple(dict.fromkeys(origins))


def resolve_runtime_config(
    environ: Mapping[str, str] | None = None,
) -> RuntimeConfig:
    source = environ or os.environ
    host = source.get("SAIG_HOST", "127.0.0.1").strip()
    raw_port = source.get("SAIG_PORT", "8766").strip()
    try:
        port = int(raw_port)
    except ValueError as exc:
        raise ValueError("SAIG_PORT must be an integer") from exc
    if not 1 <= port <= 65535:
        raise ValueError("SAIG_PORT must be between 1 and 65535")
    temporary_lan = _boolean(source.get("SAIG_ALLOW_TEMPORARY_LAN"))
    if is_loopback_host(host) and not temporary_lan:
        return RuntimeConfig(
            host=host,
            port=port,
            security=LanSecurityConfig(),
        )
    if not temporary_lan:
        raise ValueError(
            "non-loopback Host binding requires SAIG_ALLOW_TEMPORARY_LAN=1"
        )
    pairing_code = source.get("SAIG_LAN_PAIRING_CODE", "").strip()
    allowed_origins = _parse_allowed_origins(
        source.get("SAIG_ALLOWED_ORIGINS", "")
    )
    cookie_secure = _boolean(source.get("SAIG_COOKIE_SECURE"))
    if not cookie_secure and not _boolean(source.get("SAIG_ALLOW_INSECURE_LAN")):
        raise ValueError(
            "insecure LAN cookies require explicit SAIG_ALLOW_INSECURE_LAN=1"
        )
    return RuntimeConfig(
        host=host,
        port=port,
        security=LanSecurityConfig(
            enabled=True,
            pairing_code=pairing_code,
            allowed_origins=allowed_origins,
            cookie_secure=cookie_secure,
        ),
    )
