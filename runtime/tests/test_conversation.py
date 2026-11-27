from __future__ import annotations

import tempfile
import unittest
from pathlib import Path

from fastapi.testclient import TestClient

from runtime.saig_host.conversation import ConversationMemory
from runtime.saig_host.contracts import utc_now
from runtime.saig_host.narrator import NarrativeResult
from runtime.saig_host.server import create_app


class RecordingNarrator:
    name = "test-recording"

    def __init__(self) -> None:
        self.calls: list[dict] = []

    def compose(
        self,
        *,
        intent,
        user_text,
        cards,
        fallback_text,
        plan,
        location,
        history=None,
        session_context=None,
    ) -> NarrativeResult:
        self.calls.append(
            {
                "intent": intent,
                "user_text": user_text,
                "location": location,
                "history": history or [],
                "session_context": session_context or {},
            }
        )
        return NarrativeResult(
            text=f"模型回答-{len(self.calls)}-UNIQUE",
            provider=self.name,
        )

    async def compose_stream(
        self,
        *,
        intent,
        user_text,
        cards,
        fallback_text,
        plan,
        location,
        on_delta,
        history=None,
        session_context=None,
    ) -> NarrativeResult:
        self.calls.append(
            {
                "intent": intent,
                "user_text": user_text,
                "location": location,
                "history": history or [],
                "session_context": session_context or {},
            }
        )
        text = f"模型回答-{len(self.calls)}-UNIQUE"
        await on_delta(text)
        return NarrativeResult(text=text, provider=self.name)


class ConversationMemoryTests(unittest.TestCase):
    def test_message_and_character_budgets_trim_oldest(self) -> None:
        memory = ConversationMemory(max_messages=4, max_chars=18)
        for index in range(3):
            memory.append_exchange(f"用户{index}一二三四", f"助手{index}一二三四")
        snapshot = memory.snapshot()
        self.assertLessEqual(len(snapshot), 4)
        self.assertLessEqual(
            sum(len(message["text"]) for message in snapshot),
            18,
        )
        self.assertEqual(snapshot[-1]["role"], "assistant")
        self.assertIn("助手2", snapshot[-1]["text"])


class MultiTurnHostTests(unittest.TestCase):
    def setUp(self) -> None:
        self.temp = tempfile.TemporaryDirectory()
        self.root = Path(self.temp.name)
        self.ledger_dir = self.root / "logs"
        self.state_dir = self.root / "sessions"
        self.clients: list[TestClient] = []

    def tearDown(self) -> None:
        for client in self.clients:
            client.close()
        self.temp.cleanup()

    def _client(self, narrator: RecordingNarrator) -> TestClient:
        app = create_app(
            ledger_dir=self.ledger_dir,
            state_dir=self.state_dir,
            narrator=narrator,
        )
        client = TestClient(app)
        self.clients.append(client)
        return client

    def _event(
        self,
        session_id: str,
        event_type: str,
        payload: dict,
        seq: int,
    ) -> dict:
        return {
            "type": event_type,
            "session_id": session_id,
            "seq": seq,
            "occurred_at": utc_now().isoformat(),
            "payload": payload,
        }

    def _fresh_location(self) -> dict:
        return {
            "location": {
                "latitude": 30.5928,
                "longitude": 114.3055,
                "accuracy_m": 20,
                "captured_at": utc_now().isoformat(),
                "source": "mock",
                "is_mock": True,
            }
        }

    def _post(self, client: TestClient, session_id: str, seq: int, event_type: str, payload: dict):
        response = client.post(
            f"/api/sessions/{session_id}/events",
            json=self._event(session_id, event_type, payload, seq),
        )
        self.assertEqual(response.status_code, 200, response.text)
        return response.json()["events"]

    def test_sync_followup_receives_history_and_previous_plan(self) -> None:
        narrator = RecordingNarrator()
        client = self._client(narrator)
        session_id = client.post("/api/sessions").json()["session"]["session_id"]
        self._post(client, session_id, 1, "context_update", self._fresh_location())
        first = self._post(
            client,
            session_id,
            2,
            "user_message",
            {"text": "我只有九十分钟，规划一条老汉口路线。"},
        )
        self.assertTrue(any(event["type"] == "plan_candidate" for event in first))
        second = self._post(
            client,
            session_id,
            3,
            "user_message",
            {"text": "那第二个停靠点是什么？"},
        )
        second_message = next(
            event for event in second if event["type"] == "assistant_message"
        )
        self.assertEqual(second_message["payload"]["intent"], "plan_followup")
        self.assertEqual(len(narrator.calls), 2)
        self.assertEqual(narrator.calls[1]["intent"], "plan_followup")
        self.assertEqual(len(narrator.calls[1]["history"]), 2)
        self.assertEqual(narrator.calls[1]["history"][0]["role"], "user")
        self.assertEqual(narrator.calls[1]["history"][1]["role"], "assistant")
        previous_plan = narrator.calls[1]["session_context"]["last_plan"]
        self.assertIsNotNone(previous_plan)
        self.assertGreaterEqual(len(previous_plan["stops"]), 2)
        self.assertEqual(
            narrator.calls[1]["session_context"]["pending_action"]["action"],
            "OPEN_MAP_DESTINATION",
        )
        session = client.get(f"/api/sessions/{session_id}").json()["session"]
        self.assertIsNotNone(session["last_plan"])

    def test_location_address_reaches_narrator_without_persistence(self) -> None:
        narrator = RecordingNarrator()
        client = self._client(narrator)
        session_id = client.post("/api/sessions").json()["session"]["session_id"]
        payload = self._fresh_location()
        payload["location"].update(
            {
                "display_address": "中国 · 湖北省 · 武汉市 · 江岸区 · 测试地点",
                "address_source": "HarmonyOS Geocoder",
                "address_level": "place",
            }
        )
        self._post(client, session_id, 1, "context_update", payload)
        self._post(
            client,
            session_id,
            2,
            "user_message",
            {"text": "介绍一下武汉。"},
        )
        self.assertEqual(
            narrator.calls[0]["location"]["display_address"],
            "中国 · 湖北省 · 武汉市 · 江岸区 · 测试地点",
        )
        self.assertEqual(
            narrator.calls[0]["location"]["address_source"],
            "HarmonyOS Geocoder",
        )
        self.assertEqual(
            narrator.calls[0]["location"]["address_level"],
            "place",
        )
        self.assertNotIn("latitude", narrator.calls[0]["location"])
        self.assertNotIn("longitude", narrator.calls[0]["location"])
        ledger_raw = (
            self.ledger_dir / f"{session_id}.jsonl"
        ).read_text(encoding="utf-8")
        snapshot_raw = (
            self.state_dir / f"{session_id}.json"
        ).read_text(encoding="utf-8")
        for raw in (ledger_raw, snapshot_raw):
            self.assertNotIn("中国 · 湖北省 · 武汉市 · 江岸区 · 测试地点", raw)
            self.assertNotIn("30.5928", raw)
            self.assertNotIn("114.3055", raw)

    def test_stream_followup_receives_history(self) -> None:
        narrator = RecordingNarrator()
        client = self._client(narrator)
        session_id = client.post("/api/sessions").json()["session"]["session_id"]
        with client.websocket_connect(f"/ws/{session_id}") as websocket:
            websocket.receive_json()
            websocket.send_json(
                self._event(session_id, "context_update", self._fresh_location(), 1)
            )
            self.assertEqual(websocket.receive_json()["type"], "session_state")
            websocket.send_json(
                self._event(
                    session_id,
                    "user_message",
                    {"text": "我只有九十分钟，规划一条老汉口路线。"},
                    2,
                )
            )
            while True:
                event = websocket.receive_json()
                if event["type"] == "session_state":
                    break
            websocket.send_json(
                self._event(
                    session_id,
                    "user_message",
                    {"text": "那第二个停靠点是什么？"},
                    3,
                )
            )
            while True:
                event = websocket.receive_json()
                if event["type"] == "session_state":
                    break
        self.assertEqual(len(narrator.calls), 2)
        self.assertEqual(len(narrator.calls[1]["history"]), 2)
        self.assertEqual(narrator.calls[1]["intent"], "plan_followup")

    def test_conversation_is_not_persisted_but_plan_recovers(self) -> None:
        narrator = RecordingNarrator()
        client = self._client(narrator)
        session_id = client.post("/api/sessions").json()["session"]["session_id"]
        self._post(client, session_id, 1, "context_update", self._fresh_location())
        self._post(
            client,
            session_id,
            2,
            "user_message",
            {"text": "我只有九十分钟，规划一条老汉口路线。"},
        )
        self._post(
            client,
            session_id,
            3,
            "user_message",
            {"text": "那第二个停靠点是什么？"},
        )
        snapshot = (self.state_dir / f"{session_id}.json").read_text(
            encoding="utf-8"
        )
        ledger = (self.ledger_dir / f"{session_id}.jsonl").read_text(
            encoding="utf-8"
        )
        self.assertNotIn("模型回答-1-UNIQUE", snapshot)
        self.assertNotIn("模型回答-2-UNIQUE", snapshot)
        self.assertNotIn("那第二个停靠点是什么", snapshot)
        self.assertNotIn("conversation_history", snapshot)
        self.assertNotIn("模型回答-1-UNIQUE", ledger)
        self.assertNotIn("模型回答-2-UNIQUE", ledger)
        self.assertNotIn("那第二个停靠点是什么", ledger)

        for previous in self.clients:
            previous.close()
        self.clients.clear()
        restored_client = self._client(RecordingNarrator())
        restored = restored_client.get(f"/api/sessions/{session_id}").json()["session"]
        self.assertIsNotNone(restored["last_plan"])
        restored_session = restored_client.app.state.manager.get(session_id)
        self.assertEqual(
            restored_session.conversation.stats()["message_count"],
            0,
        )


if __name__ == "__main__":
    unittest.main()
