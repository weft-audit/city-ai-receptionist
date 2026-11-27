from __future__ import annotations

import tempfile
import unittest
from pathlib import Path

from fastapi.testclient import TestClient
from starlette.websockets import WebSocketDisconnect

from runtime.saig_host.narrator import DeterministicNarrator
from runtime.saig_host.runtime_config import resolve_runtime_config
from runtime.saig_host.security import (
    LanAccessManager,
    LanSecurityConfig,
    PairingRateLimitedError,
)
from runtime.saig_host.server import create_app


PAIRING_CODE = "one-time-test-code"
ALLOWED_ORIGIN = "http://192.168.1.20:8766"


class LanConfigTests(unittest.TestCase):
    def test_temporary_lan_requires_explicit_flags(self) -> None:
        base = {
            "SAIG_HOST": "0.0.0.0",
            "SAIG_LAN_PAIRING_CODE": PAIRING_CODE,
            "SAIG_ALLOWED_ORIGINS": ALLOWED_ORIGIN,
            "SAIG_ALLOW_INSECURE_LAN": "1",
        }
        with self.assertRaises(ValueError):
            resolve_runtime_config(base)
        config = resolve_runtime_config(
            {**base, "SAIG_ALLOW_TEMPORARY_LAN": "1"}
        )
        self.assertTrue(config.security.enabled)
        self.assertEqual(config.security.allowed_origins, (ALLOWED_ORIGIN,))

    def test_insecure_lan_requires_explicit_opt_in(self) -> None:
        with self.assertRaises(ValueError):
            resolve_runtime_config(
                {
                    "SAIG_HOST": "0.0.0.0",
                    "SAIG_ALLOW_TEMPORARY_LAN": "1",
                    "SAIG_LAN_PAIRING_CODE": PAIRING_CODE,
                    "SAIG_ALLOWED_ORIGINS": ALLOWED_ORIGIN,
                }
            )

    def test_loopback_can_enable_pairing_for_frontend_test(self) -> None:
        config = resolve_runtime_config(
            {
                "SAIG_HOST": "127.0.0.1",
                "SAIG_ALLOW_TEMPORARY_LAN": "1",
                "SAIG_LAN_PAIRING_CODE": PAIRING_CODE,
                "SAIG_ALLOWED_ORIGINS": "http://127.0.0.1:8766",
                "SAIG_ALLOW_INSECURE_LAN": "1",
            }
        )
        self.assertTrue(config.security.enabled)

    def test_one_time_pairing_and_rate_limit(self) -> None:
        manager = LanAccessManager(
            LanSecurityConfig(
                enabled=True,
                pairing_code=PAIRING_CODE,
                allowed_origins=(ALLOWED_ORIGIN,),
            ),
            max_attempts=2,
        )
        self.assertIsNone(manager.pair("wrong-code-value", "client"))
        token = manager.pair(PAIRING_CODE, "client")
        self.assertIsNotNone(token)
        self.assertTrue(manager.authorized(token))
        self.assertIsNone(manager.pair(PAIRING_CODE, "second-client"))

        limited = LanAccessManager(
            LanSecurityConfig(
                enabled=True,
                pairing_code=PAIRING_CODE,
                allowed_origins=(ALLOWED_ORIGIN,),
            ),
            max_attempts=2,
        )
        limited.pair("wrong-code-value", "client")
        limited.pair("wrong-code-value", "client")
        with self.assertRaises(PairingRateLimitedError):
            limited.pair("wrong-code-value", "client")


class LanHttpAndWebSocketTests(unittest.TestCase):
    def setUp(self) -> None:
        self.temp = tempfile.TemporaryDirectory()
        self.root = Path(self.temp.name)
        self.clients: list[TestClient] = []

    def tearDown(self) -> None:
        for client in self.clients:
            client.close()
        self.temp.cleanup()

    def _client(self, pairing_code: str = PAIRING_CODE) -> TestClient:
        app = create_app(
            ledger_dir=self.root / "logs",
            state_dir=self.root / "sessions",
            narrator=DeterministicNarrator(),
            security_config=LanSecurityConfig(
                enabled=True,
                pairing_code=pairing_code,
                allowed_origins=(ALLOWED_ORIGIN,),
            ),
        )
        client = TestClient(app)
        self.clients.append(client)
        return client

    def _pair(self, client: TestClient, code: str = PAIRING_CODE):
        return client.post(
            "/api/pair",
            headers={"Origin": ALLOWED_ORIGIN},
            json={"code": code},
        )

    def test_http_requires_pairing_then_accepts_cookie(self) -> None:
        client = self._client()
        page = client.get("/")
        self.assertEqual(page.status_code, 200)
        self.assertIn('id="pairPanel"', page.text)
        self.assertIn('id="pairInput"', page.text)
        unauthorized = client.post("/api/sessions")
        self.assertEqual(unauthorized.status_code, 401)
        self.assertEqual(unauthorized.json()["code"], "PAIRING_REQUIRED")

        wrong = self._pair(client, "incorrect-code")
        self.assertEqual(wrong.status_code, 401)
        paired = self._pair(client)
        self.assertEqual(paired.status_code, 200, paired.text)
        cookie = paired.headers.get("set-cookie", "").lower()
        self.assertIn("httponly", cookie)
        self.assertIn("samesite=strict", cookie)
        self.assertIn("access_token", paired.json())
        self.assertEqual(client.post("/api/sessions").status_code, 200)

        second = TestClient(client.app)
        self.clients.append(second)
        self.assertEqual(self._pair(second).status_code, 401)

    def test_origin_mismatch_is_rejected(self) -> None:
        client = self._client()
        response = client.post(
            "/api/pair",
            headers={"Origin": "http://evil.example"},
            json={"code": PAIRING_CODE},
        )
        self.assertEqual(response.status_code, 403)

    def test_websocket_requires_pairing_and_allowed_origin(self) -> None:
        unpaired = self._client()
        with unpaired.websocket_connect(
            "/ws/saig-not-created",
            headers={"Origin": ALLOWED_ORIGIN},
        ) as websocket:
            with self.assertRaises(WebSocketDisconnect) as unpaired_error:
                websocket.receive_json()
        self.assertEqual(unpaired_error.exception.code, 4401)

        client = self._client()
        self.assertEqual(self._pair(client).status_code, 200)
        session_id = client.post("/api/sessions").json()["session"]["session_id"]
        with client.websocket_connect(
            f"/ws/{session_id}",
            headers={"Origin": ALLOWED_ORIGIN},
        ) as websocket:
            self.assertEqual(websocket.receive_json()["type"], "session_state")

        second = self._client()
        self.assertEqual(self._pair(second).status_code, 200)
        second_session = second.post("/api/sessions").json()["session"]["session_id"]
        with second.websocket_connect(
            f"/ws/{second_session}",
            headers={"Origin": "http://evil.example"},
        ) as websocket:
            with self.assertRaises(WebSocketDisconnect) as origin_error:
                websocket.receive_json()
        self.assertEqual(origin_error.exception.code, 4403)


if __name__ == "__main__":
    unittest.main()
