from __future__ import annotations

import json
import tempfile
import unittest
from pathlib import Path

from fastapi.testclient import TestClient

from runtime.saig_host.audit_runtime import (
    AuditRuntime,
    canonical_json,
    sha256_object,
    sha256_text,
)
from runtime.saig_host.contracts import CityOrderType, TaskState, utc_now
from runtime.saig_host.ledger import Ledger
from runtime.saig_host.narrator import DeterministicNarrator
from runtime.saig_host.server import create_app


class AuditRuntimeUnitTests(unittest.TestCase):
    def test_canonical_hash_vectors(self) -> None:
        first = {"b": "武汉", "a": 1}
        second = {
            "nested": {"b": False, "a": "é"},
            "arr": ["x", "武汉", 2],
        }
        self.assertEqual(canonical_json(first), '{"a":1,"b":"武汉"}')
        self.assertEqual(
            canonical_json(second),
            '{"arr":["x","武汉",2],"nested":{"a":"é","b":false}}',
        )
        self.assertEqual(
            sha256_object(first),
            "4306a4b1963c77e8e4a15bbd73940a5b543f666e6f0e98adb05bacc2d3c33223",
        )
        self.assertEqual(
            sha256_object(second),
            "d58065ccff1ee36100012f4cce1d09eef4bfcae5f1fdd9d0248e71f5528343c9",
        )
        self.assertEqual(
            sha256_text("abc"),
            "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad",
        )

    def test_ledger_chain_and_tamper(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "ledger.jsonl"
            ledger = Ledger(path)
            ledger.append("one", "session", "IDLE", {"value": 1})
            ledger.append("two", "session", "IDLE", {"value": 2})
            self.assertTrue(ledger.verify_chain())
            self.assertEqual(ledger.health()["events"], 2)

            records = [
                json.loads(line)
                for line in path.read_text(encoding="utf-8").splitlines()
                if line.strip()
            ]
            records[0]["payload"]["value"] = 99
            path.write_text(
                "\n".join(
                    json.dumps(record, ensure_ascii=False)
                    for record in records
                )
                + "\n",
                encoding="utf-8",
            )
            tampered = Ledger(path)
            self.assertFalse(tampered.verify_chain())
            self.assertEqual(tampered.health()["status"], "BLOCKED")

    def test_ledger_metadata_is_bound_into_hash(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "ledger-metadata.jsonl"
            ledger = Ledger(path)
            ledger.append("one", "session", "IDLE", {"value": 1})
            original = json.loads(path.read_text(encoding="utf-8"))
            self.assertEqual(original["schema_version"], 2)
            self.assertTrue(ledger.verify_chain())

            for field, value in (
                ("event_id", "tampered-event-id"),
                ("occurred_at", "2000-01-01T00:00:00+00:00"),
            ):
                with self.subTest(field=field):
                    record = dict(original)
                    record[field] = value
                    path.write_text(
                        json.dumps(record, ensure_ascii=False) + "\n",
                        encoding="utf-8",
                    )
                    tampered = Ledger(path)
                    self.assertFalse(tampered.verify_chain())

    def test_explanatory_evidence_missing_does_not_block_model(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            ledger = Ledger(Path(directory) / "ledger.jsonl")
            audit = AuditRuntime(ledger, "session-audit")
            task = TaskState(
                task_id="task-audit",
                revision=1,
                order_type=CityOrderType.WUHAN_GUIDE,
                goal="测试无来源讲解",
            )
            context = audit.start_run(
                task=task,
                intent="wuhan",
                input_text="讲一个没有来源的武汉事实",
                cards=[],
                plan=None,
                service_result=None,
                proposal=None,
                provider="deterministic",
                model="deterministic",
                skip_model=False,
            )
            self.assertEqual(context.evidence["decision"], "CONTINUE")
            self.assertEqual(context.decision["decision"], "CONTINUE")

    def test_route_evidence_missing_still_fails_closed(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            ledger = Ledger(Path(directory) / "ledger-route.jsonl")
            audit = AuditRuntime(ledger, "session-route-audit")
            task = TaskState(
                task_id="task-route-audit",
                revision=1,
                order_type=CityOrderType.SHORT_ROUTE,
                goal="测试无来源路线",
            )
            context = audit.start_run(
                task=task,
                intent="route",
                input_text="给我一条90分钟路线",
                cards=[],
                plan=None,
                service_result=None,
                proposal=None,
                provider="deterministic",
                model="deterministic",
                skip_model=False,
            )
            self.assertEqual(context.evidence["decision"], "NEEDS_EVIDENCE")
            self.assertEqual(context.decision["decision"], "NEEDS_EVIDENCE")


class AuditSessionIntegrationTests(unittest.TestCase):
    def setUp(self) -> None:
        self.temp = tempfile.TemporaryDirectory()
        self.client_seq = 0
        self.ledger_dir = Path(self.temp.name) / "ledgers"
        self.state_dir = Path(self.temp.name) / "sessions"
        self.app = create_app(
            ledger_dir=self.ledger_dir,
            state_dir=self.state_dir,
            narrator=DeterministicNarrator(),
        )
        self.client = TestClient(self.app)
        self.session_id = self.client.post(
            "/api/sessions"
        ).json()["session"]["session_id"]

    def tearDown(self) -> None:
        self.client.close()
        self.temp.cleanup()

    def post(self, event_type: str, payload: dict) -> list[dict]:
        self.client_seq += 1
        response = self.client.post(
            f"/api/sessions/{self.session_id}/events",
            json={
                "type": event_type,
                "session_id": self.session_id,
                "seq": self.client_seq,
                "occurred_at": utc_now().isoformat(),
                "payload": payload,
            },
        )
        self.assertEqual(response.status_code, 200, response.text)
        return response.json()["events"]

    def set_location(self) -> None:
        self.post(
            "context_update",
            {
                "location": {
                    "latitude": 30.5928,
                    "longitude": 114.3055,
                    "accuracy_m": 18,
                    "captured_at": utc_now().isoformat(),
                    "source": "gps",
                    "is_mock": False,
                    "display_address": "湖北省武汉市江岸区测试地点",
                    "address_source": "test",
                    "address_level": "place",
                }
            },
        )

    def test_route_assistant_contains_auditable_summary(self) -> None:
        self.set_location()
        events = self.post(
            "user_message",
            {"text": "规划90分钟老汉口路线，最后回智民里。"},
        )
        message = next(
            event for event in events if event["type"] == "assistant_message"
        )["payload"]
        action = next(
            event for event in events if event["type"] == "action_proposal"
        )["payload"]["action"]
        self.assertEqual(message["audit"]["chain_status"], "OK")
        self.assertEqual(message["audit"]["status"], "AUDITED")
        self.assertGreater(message["audit"]["event_count"], 0)
        self.assertEqual(message["audit"]["permission_status"], "PROPOSED")
        self.assertIn(
            "MAP_ACTION_OPEN_AFTER_CONFIRM",
            message["audit"]["allowed_capabilities"],
        )
        self.assertIn("audit_permission", action)
        self.assertEqual(action["audit_permission"]["status"], "PROPOSED")

        ledger_raw = (
            self.ledger_dir / f"{self.session_id}.jsonl"
        ).read_text(encoding="utf-8")
        self.assertNotIn("规划90分钟老汉口路线", ledger_raw)
        self.assertNotIn("30.5928", ledger_raw)
        self.assertNotIn("114.3055", ledger_raw)
        self.assertIn("audit_run_started", ledger_raw)
        self.assertIn("audit_action_proposed", ledger_raw)

    def test_permission_is_argument_bound_and_single_use(self) -> None:
        self.set_location()
        events = self.post(
            "user_message",
            {"text": "规划90分钟老汉口路线，最后回智民里。"},
        )
        action = next(
            event for event in events if event["type"] == "action_proposal"
        )["payload"]["action"]
        session = self.app.state.manager.get(self.session_id)
        self.assertIsNotNone(session)
        self.assertIsNotNone(session.pending_action)
        original_destination = str(session.pending_action["destination"])
        session.pending_action["destination"] = "江汉路"
        rejected = self.post(
            "action_confirm",
            {"action_id": action["action_id"]},
        )
        self.assertEqual(rejected[0]["type"], "error")
        self.assertEqual(
            rejected[0]["payload"]["code"],
            "AUDIT_PERMISSION_ARGUMENTS_CHANGED",
        )

        session.pending_action["destination"] = original_destination
        confirmed = self.post(
            "action_confirm",
            {"action_id": action["action_id"]},
        )
        receipt = next(
            event for event in confirmed if event["type"] == "receipt"
        )["payload"]["receipt"]
        self.assertEqual(receipt["status"], "PREPARED")
        self.assertEqual(receipt["audit_status"], "AUDITED")
        self.assertTrue(receipt["permission_id"])
        second = self.post(
            "action_confirm",
            {"action_id": action["action_id"]},
        )
        self.assertEqual(second[0]["type"], "error")
        self.assertEqual(second[0]["payload"]["code"], "NO_PENDING_ACTION")

    def test_interrupt_records_permission_cancel_and_no_raw_history(self) -> None:
        self.set_location()
        events = self.post(
            "user_message",
            {"text": "规划90分钟老汉口路线，最后回智民里。"},
        )
        action = next(
            event for event in events if event["type"] == "action_proposal"
        )["payload"]["action"]
        self.post("interrupt", {"reason": "user_stop"})
        after = self.post(
            "action_confirm",
            {"action_id": action["action_id"]},
        )
        self.assertEqual(after[0]["payload"]["code"], "NO_PENDING_ACTION")
        ledger_raw = (
            self.ledger_dir / f"{self.session_id}.jsonl"
        ).read_text(encoding="utf-8")
        self.assertIn("audit_permission_cancelled", ledger_raw)
        self.assertIn("audit_run_interrupted", ledger_raw)
        snapshot_raw = (
            self.state_dir / f"{self.session_id}.json"
        ).read_text(encoding="utf-8")
        self.assertNotIn("conversation_history", snapshot_raw)
        self.assertNotIn("规划90分钟老汉口路线", snapshot_raw)


if __name__ == "__main__":
    unittest.main()
