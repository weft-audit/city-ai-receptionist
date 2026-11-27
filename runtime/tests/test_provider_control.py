from __future__ import annotations

import tempfile
import unittest
from pathlib import Path

import httpx
from fastapi.testclient import TestClient

from runtime.saig_host.narrator import (
    DeepSeekNarrator,
    DeterministicNarrator,
)
from runtime.saig_host.server import create_app


VALID_KEY = "sk-test-provider-control-0001"


class FakeProvider(DeterministicNarrator):
    name = "deepseek-flash"

    def __init__(self, api_key: str) -> None:
        self.api_key = api_key
        self.available = bool(api_key)

    def test_connection(self) -> dict:
        if self.api_key.startswith("sk-fail"):
            return {
                "ok": False,
                "provider": self.name,
                "code": "HTTP_401",
                "latency_ms": 3,
            }
        return {
            "ok": True,
            "provider": self.name,
            "code": None,
            "latency_ms": 12,
        }


class ProviderControlTests(unittest.TestCase):
    def setUp(self) -> None:
        self.temp = tempfile.TemporaryDirectory()
        self.app = create_app(
            ledger_dir=Path(self.temp.name) / "ledgers",
            state_dir=Path(self.temp.name) / "sessions",
            narrator=DeterministicNarrator(),
            narrator_factory=FakeProvider,
        )
        self.client = TestClient(self.app)

    def tearDown(self) -> None:
        self.client.close()
        self.temp.cleanup()

    def test_status_test_configure_and_clear_do_not_echo_key(self) -> None:
        initial = self.client.get("/api/provider")
        self.assertEqual(initial.status_code, 200)
        self.assertEqual(initial.json()["source"], "none")
        self.assertFalse(initial.json()["configured"])
        self.assertFalse(initial.json()["persisted"])

        tested = self.client.post(
            "/api/provider/test",
            json={"api_key": VALID_KEY},
        )
        self.assertEqual(tested.status_code, 200)
        self.assertTrue(tested.json()["ok"])
        self.assertNotIn(VALID_KEY, tested.text)
        self.assertEqual(
            self.app.state.manager.narrator.name,
            "deterministic",
        )

        configured = self.client.post(
            "/api/provider/configure",
            json={"api_key": VALID_KEY},
        )
        self.assertEqual(configured.status_code, 200)
        self.assertEqual(configured.json()["provider"], "deepseek-flash")
        self.assertEqual(configured.json()["source"], "runtime")
        self.assertFalse(configured.json()["persisted"])
        self.assertNotIn(VALID_KEY, configured.text)
        self.assertEqual(
            self.app.state.manager.narrator.name,
            "deepseek-flash",
        )

        cleared = self.client.post("/api/provider/deterministic")
        self.assertEqual(cleared.status_code, 200)
        self.assertEqual(cleared.json()["source"], "none")
        self.assertFalse(cleared.json()["configured"])
        self.assertEqual(
            self.app.state.manager.narrator.name,
            "deterministic",
        )

    def test_failed_test_does_not_replace_active_provider(self) -> None:
        response = self.client.post(
            "/api/provider/configure",
            json={"api_key": "sk-fail-provider-control-0001"},
        )
        self.assertEqual(response.status_code, 400)
        self.assertEqual(response.json()["detail"]["code"], "HTTP_401")
        self.assertNotIn(
            "sk-fail-provider-control-0001",
            response.text,
        )
        self.assertEqual(
            self.app.state.manager.narrator.name,
            "deterministic",
        )

    def test_short_key_is_rejected_without_echo(self) -> None:
        response = self.client.post(
            "/api/provider/configure",
            json={"api_key": "short-secret"},
        )
        self.assertEqual(response.status_code, 422)
        self.assertNotIn("short-secret", response.text)

    def test_deepseek_connection_probe_uses_minimal_request(self) -> None:
        seen: dict[str, str] = {}

        def handler(request: httpx.Request) -> httpx.Response:
            seen["authorization"] = request.headers.get("authorization", "")
            body = __import__("json").loads(request.content)
            seen["model"] = body["model"]
            seen["max_tokens"] = str(body["max_tokens"])
            return httpx.Response(
                200,
                json={"choices": [{"message": {"content": "OK"}}]},
            )

        narrator = DeepSeekNarrator(
            api_key=VALID_KEY,
            transport=httpx.MockTransport(handler),
        )
        result = narrator.test_connection()
        self.assertTrue(result["ok"])
        self.assertEqual(seen["authorization"], f"Bearer {VALID_KEY}")
        self.assertEqual(seen["model"], "deepseek-flash")
        self.assertEqual(seen["max_tokens"], "8")
        self.assertNotIn(VALID_KEY, str(result))


if __name__ == "__main__":
    unittest.main()
