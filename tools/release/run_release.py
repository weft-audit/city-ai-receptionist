from __future__ import annotations

import socket
import os
import sys
import threading
import time
import webbrowser
from pathlib import Path

import uvicorn


PROJECT_ROOT = Path(__file__).resolve().parents[2]
if str(PROJECT_ROOT) not in sys.path:
    sys.path.insert(0, str(PROJECT_ROOT))

from runtime.saig_host.runtime_config import resolve_runtime_config
from runtime.saig_host.server import create_app


def open_when_ready(host: str, port: int) -> None:
    deadline = time.monotonic() + 20
    while time.monotonic() < deadline:
        try:
            with socket.create_connection((host, port), timeout=0.5):
                webbrowser.open(f"http://{host}:{port}")
                return
        except OSError:
            time.sleep(0.25)


if __name__ == "__main__":
    config = resolve_runtime_config()
    app = create_app(security_config=config.security)
    if app.state.reception_staff_code_generated:
        print(
            "SAIG 接待台登录码（仅本次 Host 进程有效）："
            f"{app.state.reception_staff_bootstrap_code}",
            file=sys.stderr,
            flush=True,
        )
    if os.environ.get("SAIG_NO_BROWSER", "0").strip().lower() not in {
        "1",
        "true",
        "yes",
        "on",
    }:
        threading.Thread(
            target=open_when_ready,
            args=(config.host, config.port),
            daemon=True,
        ).start()
    uvicorn.run(
        app,
        host=config.host,
        port=config.port,
    )
