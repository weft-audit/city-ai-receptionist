from __future__ import annotations

import os
import sys

import uvicorn

from runtime.saig_host.runtime_config import resolve_runtime_config
from runtime.saig_host.server import create_app


if __name__ == "__main__":
    os.environ.setdefault("SAIG_SEMANTIC_RETRIEVAL", "auto")
    config = resolve_runtime_config()
    app = create_app(security_config=config.security)
    print_staff_code = os.environ.get(
        "SAIG_PRINT_STAFF_CODE",
        "0",
    ).strip().lower() in {"1", "true", "yes", "on"}
    if app.state.reception_staff_code_generated and print_staff_code:
        print(
            "SAIG 接待台登录码（仅本次 Host 进程有效）："
            f"{app.state.reception_staff_bootstrap_code}",
            file=sys.stderr,
            flush=True,
        )
    uvicorn.run(
        app,
        host=config.host,
        port=config.port,
    )

