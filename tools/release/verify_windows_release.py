from __future__ import annotations

import argparse
import json
import urllib.request
from pathlib import Path


def request_text(url: str) -> str:
    with urllib.request.urlopen(url, timeout=10) as response:
        return response.read().decode("utf-8")


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--base-url", default="http://127.0.0.1:8766")
    parser.add_argument("--output", type=Path)
    args = parser.parse_args()

    base_url = args.base_url.rstrip("/")
    page = request_text(base_url + "/")
    health = json.loads(request_text(base_url + "/health"))
    provider = json.loads(request_text(base_url + "/api/provider"))

    checks = {
        "health_ok": health.get("status") == "ok",
        "deterministic_without_key": (
            health.get("narrator") == "deterministic"
            and provider.get("source") == "none"
            and provider.get("configured") is False
        ),
        "no_key_notice_present": "暂未搭载 DeepSeek API Key" in page,
        "model_notice_dom_present": 'id="modelNotice"' in page,
        "judge_button_absent": 'id="judgeButton"' not in page,
        "asset_version_provider_recovery": (
            "app.js?v=20261126-provider-recovery" in page
        ),
    }
    result = {
        "schema_version": "saig-windows-release-verify/v1",
        "status": "PASS" if all(checks.values()) else "FAIL",
        "base_url": base_url,
        "checks": checks,
        "health": health,
        "provider": provider,
    }
    output = json.dumps(result, ensure_ascii=False, indent=2) + "\n"
    if args.output is not None:
        args.output.parent.mkdir(parents=True, exist_ok=True)
        args.output.write_text(output, encoding="utf-8")
    print(output, end="")
    return 0 if result["status"] == "PASS" else 1


if __name__ == "__main__":
    raise SystemExit(main())
