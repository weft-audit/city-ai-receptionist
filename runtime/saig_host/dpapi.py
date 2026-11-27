from __future__ import annotations

import base64
import ctypes
import os
from ctypes import wintypes


PROTECTION_PREFIX = "dpapi:saig-reception/v1:"
ENTROPY = b"SAIG/reception-at-rest/v1"


class SecretProtectionError(RuntimeError):
    pass


class _DataBlob(ctypes.Structure):
    _fields_ = [
        ("cbData", wintypes.DWORD),
        ("pbData", ctypes.POINTER(ctypes.c_ubyte)),
    ]


def _blob(data: bytes) -> tuple[_DataBlob, ctypes.Array[ctypes.c_char]]:
    buffer = ctypes.create_string_buffer(data)
    return (
        _DataBlob(
            len(data),
            ctypes.cast(buffer, ctypes.POINTER(ctypes.c_ubyte)),
        ),
        buffer,
    )


def _windows_round_trip(data: bytes, *, protect: bool) -> bytes:
    if os.name != "nt":
        raise SecretProtectionError("WINDOWS_DPAPI_UNAVAILABLE")
    crypt32 = ctypes.windll.crypt32
    kernel32 = ctypes.windll.kernel32
    input_blob, input_buffer = _blob(data)
    entropy_blob, entropy_buffer = _blob(ENTROPY)
    output_blob = _DataBlob()
    if protect:
        result = crypt32.CryptProtectData(
            ctypes.byref(input_blob),
            None,
            ctypes.byref(entropy_blob),
            None,
            None,
            0x1,
            ctypes.byref(output_blob),
        )
    else:
        result = crypt32.CryptUnprotectData(
            ctypes.byref(input_blob),
            None,
            ctypes.byref(entropy_blob),
            None,
            None,
            0x1,
            ctypes.byref(output_blob),
        )
    if not result:
        raise SecretProtectionError("WINDOWS_DPAPI_FAILED") from ctypes.WinError()
    try:
        return ctypes.string_at(output_blob.pbData, output_blob.cbData)
    finally:
        kernel32.LocalFree(output_blob.pbData)
        del input_buffer, entropy_buffer


def protect_text(value: str) -> str:
    if not value or os.name != "nt":
        return value
    encrypted = _windows_round_trip(value.encode("utf-8"), protect=True)
    encoded = base64.urlsafe_b64encode(encrypted).decode("ascii")
    return f"{PROTECTION_PREFIX}{encoded}"


def unprotect_text(value: str) -> str:
    if not value.startswith(PROTECTION_PREFIX):
        return value
    if os.name != "nt":
        raise SecretProtectionError("WINDOWS_DPAPI_UNAVAILABLE")
    try:
        encrypted = base64.urlsafe_b64decode(
            value[len(PROTECTION_PREFIX):].encode("ascii")
        )
    except ValueError as exc:
        raise SecretProtectionError("DPAPI_CIPHERTEXT_INVALID") from exc
    return _windows_round_trip(encrypted, protect=False).decode("utf-8")


def protection_status() -> str:
    return (
        "WINDOWS_CURRENT_USER_DPAPI"
        if os.name == "nt"
        else "AT_REST_PROTECTION_UNAVAILABLE"
    )
