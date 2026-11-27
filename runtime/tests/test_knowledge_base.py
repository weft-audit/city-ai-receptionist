from __future__ import annotations

import json
import tempfile
import unittest
from datetime import datetime, timezone
from pathlib import Path

from fastapi.testclient import TestClient

from runtime.saig_host.content_index import ContentIndex
from runtime.saig_host.planner import RoutePlanner
from runtime.saig_host.server import create_app


PROJECT_ROOT = Path(__file__).resolve().parents[2]
CONTENT_PATH = PROJECT_ROOT / "runtime" / "data" / "content_cards.json"
EXPANSION_PATH = (
    PROJECT_ROOT
    / "runtime"
    / "data"
    / "content_cards_expansion_v1.json"
)
ROUTES_PATH = PROJECT_ROOT / "content" / "wuhan_routes_v0.json"
MEDIA_DIR = (
    PROJECT_ROOT
    / "mobile"
    / "entry"
    / "src"
    / "main"
    / "resources"
    / "base"
    / "media"
)


class LocalKnowledgeBaseTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.payload = json.loads(CONTENT_PATH.read_text(encoding="utf-8"))
        cls.expansion_payload = json.loads(
            EXPANSION_PATH.read_text(encoding="utf-8")
        )
        cls.index = ContentIndex.load(
            CONTENT_PATH,
            route_seeds_path=ROUTES_PATH,
            extra_card_paths=(EXPANSION_PATH,),
        )

    def test_knowledge_base_is_local_and_has_required_domains(self) -> None:
        self.assertFalse(self.payload["runtime_network_required"])
        cards = [
            *self.payload["cards"],
            *self.expansion_payload["cards"],
        ]
        self.assertGreaterEqual(len(cards), 44)
        self.assertEqual(len(cards), len({card["id"] for card in cards}))
        tags = {tag for card in cards for tag in card.get("tags", [])}
        for required in (
            "wuhan",
            "history",
            "route",
            "community",
            "spu",
            "saig",
        ):
            self.assertIn(required, tags)

    def test_every_card_has_source_and_searchable_content(self) -> None:
        for card in [
            *self.payload["cards"],
            *self.expansion_payload["cards"],
        ]:
            self.assertTrue(card.get("id"))
            self.assertTrue(card.get("title"))
            self.assertTrue(card.get("text"))
            self.assertTrue(card.get("keywords"))
            source = card.get("source")
            self.assertIsInstance(source, dict)
            self.assertTrue(source.get("file"))

    def test_route_seeds_are_merged_without_duplicate_ids(self) -> None:
        route_cards = [
            card for card in self.index.cards
            if str(card.get("id", "")).startswith("route-")
        ]
        route_payload = json.loads(ROUTES_PATH.read_text(encoding="utf-8"))
        self.assertEqual(len(route_cards), len(route_payload["route_seeds"]))
        self.assertEqual(
            len(self.index.cards),
            len(self.payload["cards"])
            + len(self.expansion_payload["cards"])
            + len(route_cards),
        )

    def test_expansion_covers_high_value_judge_questions(self) -> None:
        cases = {
            "SAIG比赛是什么": "saig-overview",
            "城市AI接待员需要哪些功能": "saig-city-receptionist",
            "SAIG奖金和岗位是什么": "saig-incentives",
            "社区面向谁": "community-audience-resources",
            "社区有项目路演和供需对接吗": "community-supply-demand",
            "智民里怎么去": "community-visit-anchors",
            "湖北省博物馆有什么看点": "wuhan-museum-highlights",
            "武汉的市树市花和城市精神是什么": "wuhan-city-symbols",
            "举一个SPU完成真实订单的例子": "spu-concrete-case",
            "为什么判断错了AI会放大错误": "spu-value-boundary",
        }
        for query, expected_id in cases.items():
            ids = [
                hit.card["id"]
                for hit in self.index.search(query, top_k=6)
            ]
            self.assertIn(expected_id, ids, query)

    def test_required_competition_queries_hit_local_cards(self) -> None:
        cases = {
            "武汉为什么叫江城": "wuhan-river-city",
            "智民里 AI 工坊和 FDE 是什么": "community-ai-workshop",
            "东湖半日路线怎么安排": "route-east_lake",
            "SAIG 线下赛怎么选拔": "saig-selection",
            "U=P^S 代表什么": "spu-definition",
        }
        for query, expected_id in cases.items():
            ids = [hit.card["id"] for hit in self.index.search(query, top_k=6)]
            self.assertIn(expected_id, ids, query)

    def test_community_media_references_exist(self) -> None:
        media_files = [
            media["file"]
            for card in self.payload["cards"]
            for media in card.get("media_refs", [])
            if media.get("file")
        ]
        self.assertGreaterEqual(len(media_files), 2)
        for relative_path in media_files:
            self.assertFalse(
                relative_path.startswith("materials/"),
                relative_path,
            )
            self.assertTrue(
                relative_path.startswith("runtime/web/media/"),
                relative_path,
            )
            self.assertTrue((PROJECT_ROOT / relative_path).is_file(), relative_path)
        asset_ids = {
            media["asset_id"]
            for card in self.payload["cards"]
            for media in card.get("media_refs", [])
            if media.get("asset_id")
        }
        self.assertGreaterEqual(len(asset_ids), 7)
        for asset_id in asset_ids:
            self.assertTrue(
                any(MEDIA_DIR.glob(f"{asset_id}.*")),
                asset_id,
            )


class RoutePlannerKnowledgeTests(unittest.TestCase):
    def test_route_query_selects_matching_route_seed(self) -> None:
        planner = RoutePlanner(
            PROJECT_ROOT / "runtime" / "data" / "demo_route.json",
            route_seeds_path=ROUTES_PATH,
        )
        plan = planner.build(90, "东湖半日路线怎么安排")
        self.assertEqual(plan["route_id"], "east_lake")
        names = [stop["name"] for stop in plan["stops"]]
        self.assertIn("东湖绿道", names)
        self.assertNotIn("江汉关与沿江建筑", names)


class HostLocalKnowledgeFlowTests(unittest.TestCase):
    def setUp(self) -> None:
        self.temp = tempfile.TemporaryDirectory()
        root = Path(self.temp.name)
        self.client = TestClient(
            create_app(
                ledger_dir=root / "logs",
                state_dir=root / "sessions",
            )
        )

    def tearDown(self) -> None:
        self.client.close()
        self.temp.cleanup()

    def _post(self, session_id: str, seq: int, event_type: str, payload: dict):
        occurred_at = datetime.now(timezone.utc).isoformat()
        response = self.client.post(
            f"/api/sessions/{session_id}/events",
            json={
                "type": event_type,
                "session_id": session_id,
                "seq": seq,
                "occurred_at": occurred_at,
                "payload": payload,
            },
        )
        self.assertEqual(response.status_code, 200, response.text)
        return response.json()["events"]

    def _ask(self, text: str, seq: int) -> tuple[dict, list[dict], list[dict]]:
        session_id = self.client.post("/api/sessions").json()["session"]["session_id"]
        occurred_at = datetime.now(timezone.utc).isoformat()
        self._post(
            session_id,
            1,
            "context_update",
            {
                "location": {
                    "latitude": 30.5928,
                    "longitude": 114.3055,
                    "accuracy_m": 20,
                    "captured_at": occurred_at,
                    "source": "mock",
                    "is_mock": True,
                }
            },
        )
        events = self._post(session_id, seq, "user_message", {"text": text})
        message = next(
            event["payload"]
            for event in events
            if event["type"] == "assistant_message"
        )
        plans = [
            event["payload"]["plan"]
            for event in events
            if event["type"] == "plan_candidate"
        ]
        actions = [
            event["payload"]["action"]
            for event in events
            if event["type"] == "action_proposal"
        ]
        return message, plans, actions

    def test_wuhan_knowledge_flows_to_answer_and_citation(self) -> None:
        message, _, _ = self._ask("介绍黄鹤楼和武汉长江大桥", 2)
        self.assertIn("黄鹤楼", message["text"])
        self.assertTrue(
            any("2026武汉旅游产品手册.pdf" == item["file"] for item in message["citations"])
        )

    def test_community_knowledge_flows_to_answer(self) -> None:
        message, _, _ = self._ask("智民里 AI工坊和 FDE 是什么", 2)
        self.assertIn("AI 工坊", message["text"])
        self.assertIn("FDE", message["text"])
        self.assertIn("智民里", message["text"])

    def test_east_lake_route_uses_matching_candidate(self) -> None:
        message, plans, actions = self._ask("东湖半日路线怎么安排", 2)
        self.assertEqual(len(plans), 1)
        self.assertEqual(plans[0]["route_id"], "east_lake")
        self.assertIn("东湖", message["text"])
        self.assertEqual(len(actions), 1)
        self.assertIn("东湖听涛景区", actions[0]["preview"])
        self.assertEqual(message["media"][0]["asset_id"], "knowledge_east_lake")

    def test_place_answer_includes_relevant_local_image(self) -> None:
        message, _, _ = self._ask("介绍黄鹤楼", 2)
        self.assertEqual(len(message["media"]), 1)
        self.assertEqual(message["media"][0]["asset_id"], "knowledge_yellow_crane")
        self.assertIn("2026武汉旅游产品手册.pdf", message["media"][0]["source"])

    def test_place_answer_adds_one_domestic_internet_image(self) -> None:
        class FakeImageRetriever:
            def search(self, query: str, *, limit: int = 1):
                self.query = query
                return [
                    {
                        "kind": "internet",
                        "asset_id": "",
                        "thumbnail_url": "https://p3.ssl.qhimgs1.com/yellow-crane.jpg",
                        "preview_url": "https://p3.ssl.qhimgs1.com/yellow-crane.jpg",
                        "page_url": "https://news.cnwest.com/a/1.html",
                        "caption": "武汉黄鹤楼",
                        "source": "360图片 · news.cnwest.com",
                        "source_domain": "news.cnwest.com",
                        "origin": "internet",
                    }
                ][:limit]

        fake = FakeImageRetriever()
        app = create_app(
            ledger_dir=Path(self.temp.name) / "logs2",
            state_dir=Path(self.temp.name) / "sessions2",
            image_retriever=fake,
        )
        client = TestClient(app)
        try:
            session = client.post("/api/sessions").json()["session"]["session_id"]
            response = client.post(
                f"/api/sessions/{session}/events",
                json={
                    "type": "user_message",
                    "session_id": session,
                    "seq": 1,
                    "occurred_at": datetime.now(timezone.utc).isoformat(),
                    "payload": {"text": "介绍黄鹤楼"},
                },
            )
            events = response.json()["events"]
            message = next(
                event["payload"]
                for event in events
                if event["type"] == "assistant_message"
            )
            self.assertEqual(
                [item["kind"] for item in message["media"]],
                ["local", "internet"],
            )
            self.assertEqual(
                message["media"][1]["source_domain"],
                "news.cnwest.com",
            )
            self.assertIn("news.cnwest.com", message["media"][1]["source"])
        finally:
            client.close()

    def test_saig_and_spu_answers_use_local_cards(self) -> None:
        message, _, _ = self._ask("SAIG 线下赛怎么选拔", 2)
        self.assertIn("108", message["text"])
        self.assertIn("15", message["text"])
        message, _, _ = self._ask("U=P^S 代表什么", 3)
        self.assertIn("超级个体单元", message["text"])

    def test_judgment_boundary_phrase_routes_to_spu_saig(self) -> None:
        message, _, _ = self._ask("为什么判断错了AI会放大错误", 2)
        self.assertEqual(message["task"]["order_type"], "SPU_SAIG")
        self.assertTrue(message["delivery"]["sources"])
        self.assertTrue(
            any(
                item["file"] == "数命SPU说明.docx"
                for item in message["citations"]
            )
        )
        self.assertIn("放大错误", message["text"])


if __name__ == "__main__":
    unittest.main()
