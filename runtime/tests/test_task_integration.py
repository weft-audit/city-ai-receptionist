from __future__ import annotations

import tempfile
import unittest
from pathlib import Path

from fastapi.testclient import TestClient

from runtime.saig_host.contracts import utc_now
from runtime.saig_host.narrator import DeterministicNarrator
from runtime.saig_host.server import create_app


class TaskIntegrationTests(unittest.TestCase):
    def setUp(self) -> None:
        self.temp = tempfile.TemporaryDirectory()
        self.client_seq = 0
        self.app = create_app(
            ledger_dir=Path(self.temp.name) / "ledgers",
            state_dir=Path(self.temp.name) / "sessions",
            narrator=DeterministicNarrator(),
            rail_fares_enabled=False,
        )
        self.client = TestClient(self.app)
        response = self.client.post("/api/sessions")
        self.assertEqual(response.status_code, 200)
        self.session_id = response.json()["session"]["session_id"]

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

    def set_fresh_location(self) -> None:
        events = self.post(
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
                    "address_source": "HarmonyOS Geocoder",
                    "address_level": "place",
                }
            },
        )
        self.assertTrue(events)

    def test_five_order_families_return_task_and_delivery(self) -> None:
        self.set_fresh_location()
        cases = (
            ("请简要介绍武汉", "WUHAN_GUIDE"),
            ("规划90分钟老汉口路线", "SHORT_ROUTE"),
            ("我想找附近吃饭的地方", "FOOD_LEISURE"),
            ("介绍数命SPU社区", "COMMUNITY"),
            ("解释SPU、U=P^S和SAIG", "SPU_SAIG"),
        )
        for text, order_type in cases:
            with self.subTest(order_type=order_type):
                events = self.post("user_message", {"text": text})
                message = next(
                    event
                    for event in events
                    if event["type"] == "assistant_message"
                )
                task = message["payload"]["task"]
                delivery = message["payload"]["delivery"]
                self.assertEqual(task["order_type"], order_type)
                self.assertGreaterEqual(task["revision"], 1)
                self.assertTrue(task["allowed_actions"])
                self.assertEqual(delivery["task_id"], task["task_id"])
                self.assertEqual(delivery["order_type"], order_type)
                self.assertEqual(delivery["status"], "READY")
                self.assertTrue(delivery["truth_boundary"])

    def test_landmark_interpretation_stays_wuhan_guide(self) -> None:
        events = self.post(
            "user_message",
            {"text": "江汉关、江汉路和黎黄陂路怎么讲老汉口？"},
        )
        message = next(
            event
            for event in events
            if event["type"] == "assistant_message"
        )
        payload = message["payload"]
        self.assertEqual(payload["task"]["order_type"], "WUHAN_GUIDE")
        self.assertEqual(payload["delivery"]["order_type"], "WUHAN_GUIDE")
        self.assertIn("江汉关", payload["delivery"]["summary"])
        self.assertIn("江汉路", payload["delivery"]["summary"])
        self.assertIn("老汉口", payload["delivery"]["summary"])

    def test_implicit_dual_transport_routes_to_ticket_order(self) -> None:
        self.set_fresh_location()
        events = self.post(
            "user_message",
            {
                "text": (
                    "客户刚说明天下午三点到上海开会，别让我迟到。"
                    "我从现在的市区位置出发，今晚走还是明早走更稳？"
                    "顺手看看高铁和飞机，先别买。"
                )
            },
        )
        payload = next(
            event
            for event in events
            if event["type"] == "assistant_message"
        )["payload"]
        self.assertEqual(payload["intent"], "tickets")
        self.assertEqual(
            payload["task"]["order_type"],
            "TICKET_RECOMMENDATION",
        )
        self.assertEqual(
            payload["task"]["status"],
            "NEEDS_EVIDENCE",
        )
        self.assertIsNone(payload["delivery"])
        confirmation = self.post(
            "user_message",
            {"text": "这是测试"},
        )
        confirmation_payload = next(
            event
            for event in confirmation
            if event["type"] == "assistant_message"
        )["payload"]
        self.assertEqual(
            confirmation_payload["intent"],
            "ticket_followup",
        )
        self.assertEqual(
            confirmation_payload["task"]["task_id"],
            payload["task"]["task_id"],
        )
        self.assertIn(
            "按测试/情景演练继续处理",
            confirmation_payload["text"],
        )
        self.assertNotIn("请确认一下", confirmation_payload["text"])
        followup = self.post(
            "user_message",
            {
                "text": (
                    "先别买。你把哪些是查到的、哪些只是你估的、"
                    "哪些到明天会过期说清楚。"
                )
            },
        )
        followup_payload = next(
            event
            for event in followup
            if event["type"] == "assistant_message"
        )["payload"]
        self.assertEqual(followup_payload["intent"], "ticket_followup")
        self.assertEqual(
            followup_payload["task"]["order_type"],
            "TICKET_RECOMMENDATION",
        )
        self.assertEqual(
            followup_payload["task"]["task_id"],
            confirmation_payload["task"]["task_id"],
        )
        self.assertGreater(
            followup_payload["task"]["revision"],
            confirmation_payload["task"]["revision"],
        )
        self.assertIsNone(followup_payload["delivery"])
        followup_text = followup_payload["text"]
        self.assertIn("查到的是", followup_text)
        self.assertIn("估算的是", followup_text)
        self.assertIn("会过期的是", followup_text)
        self.assertIn("未执行的是", followup_text)
        self.assertIn("没有购票", followup_text)

    def test_free_form_city_ticket_request_clarifies_without_knowledge_noise(
        self,
    ) -> None:
        events = self.post(
            "user_message",
            {
                "text": (
                    "假设我在北京买票，北京买到上海的票呢，"
                    "我也不知道什么时间合适你帮我挑一个呗，"
                    "反正哪个票价最便宜挑那个？"
                )
            },
        )
        payload = next(
            event
            for event in events
            if event["type"] == "assistant_message"
        )["payload"]
        self.assertEqual(payload["intent"], "tickets")
        self.assertEqual(
            payload["task"]["order_type"],
            "TICKET_RECOMMENDATION",
        )
        self.assertEqual(payload["task"]["status"], "COLLECTING")
        self.assertIn("北京到上海", payload["text"])
        self.assertIn("哪天", payload["text"])
        self.assertNotIn("黄鹤楼", payload["text"])
        self.assertIsNone(payload["delivery"])
        self.assertEqual(payload["citations"], [])
        self.assertEqual(payload["media"], [])

    def test_sparse_route_time_value_routes_to_ticket(self) -> None:
        for text in (
            "北京明天上海，三点前，便宜",
            "北京上海 明天下午三点前 便宜点",
            "明早武汉到上海，哪个便宜",
            "武汉上海，明天，下午三点前到，便宜点",
        ):
            with self.subTest(text=text):
                session = self.app.state.manager.create()
                self.assertEqual(session._classify_intent(text), "tickets")

    def test_incomplete_fragment_gets_clarification(self) -> None:
        events = self.post(
            "user_message",
            {"text": "假设说我要在。"},
        )
        payload = next(
            event
            for event in events
            if event["type"] == "assistant_message"
        )["payload"]
        self.assertEqual(payload["intent"], "clarify")
        self.assertEqual(payload["task"]["status"], "COLLECTING")
        self.assertIn("没说完", payload["text"])
        self.assertIsNone(payload["delivery"])

    def test_location_mismatch_confirms_but_keeps_task(self) -> None:
        self.post(
            "context_update",
            {
                "location": {
                    "latitude": 39.8865,
                    "longitude": 116.9897,
                    "accuracy_m": 20,
                    "captured_at": utc_now().isoformat(),
                    "source": "gps",
                    "is_mock": False,
                    "display_address": (
                        "中国 · 河北省 · 廊坊市 · 大厂回族自治县 附近"
                    ),
                    "address_source": "HarmonyOS Geocoder",
                    "address_level": "district",
                }
            },
        )
        events = self.post(
            "user_message",
            {
                "text": (
                    "我现在在武汉，明天下午三点到上海开会，"
                    "今晚走还是明早走更稳？顺手看看高铁和飞机，先别买。"
                )
            },
        )
        payload = next(
            event
            for event in events
            if event["type"] == "assistant_message"
        )["payload"]
        self.assertEqual(
            payload["task"]["order_type"],
            "TICKET_RECOMMENDATION",
        )
        self.assertIn("当前设备定位显示河北廊坊", payload["text"])
        self.assertIn("这是测试或情景演练吗", payload["text"])
        self.assertIn("按“武汉出发”作为临时假设继续处理", payload["text"])

    def test_leisure_duration_does_not_become_a_route(self) -> None:
        events = self.post(
            "user_message",
            {"text": "想找一家安静咖啡店坐两小时，不想频繁走动。"},
        )
        message = next(
            event
            for event in events
            if event["type"] == "assistant_message"
        )
        payload = message["payload"]
        self.assertEqual(payload["task"]["order_type"], "FOOD_LEISURE")
        self.assertFalse(
            any(event["type"] == "plan_candidate" for event in events)
        )

    def test_noise_preference_is_stated_as_unverified(self) -> None:
        self.set_fresh_location()
        events = self.post(
            "user_message",
            {"text": "四个人想吃火锅，想找不太吵的。"},
        )
        message = next(
            event
            for event in events
            if event["type"] == "assistant_message"
        )
        text = message["payload"]["text"]
        self.assertIn("安静", text)
        self.assertIn("电话确认", text)

    def test_local_cuisine_noise_preference_is_stated_as_unverified(self) -> None:
        self.set_fresh_location()
        events = self.post(
            "user_message",
            {"text": "四个人吃湖北菜，别太吵。"},
        )
        message = next(
            event
            for event in events
            if event["type"] == "assistant_message"
        )
        text = message["payload"]["text"]
        self.assertIn("安静", text)
        self.assertIn("电话确认", text)

    def test_saig_topic_list_is_not_mistaken_for_route(self) -> None:
        events = self.post(
            "user_message",
            {"text": "SAIG线上四项能力如何覆盖武汉、社区、路线、赛题？"},
        )
        message = next(
            event
            for event in events
            if event["type"] == "assistant_message"
        )
        self.assertEqual(
            message["payload"]["task"]["order_type"],
            "SPU_SAIG",
        )
        self.assertFalse(
            any(event["type"] == "plan_candidate" for event in events)
        )

    def test_business_process_how_does_not_become_navigation(self) -> None:
        events = self.post(
            "user_message",
            {"text": "AI工坊的订单流程从需求到交付怎么走？"},
        )
        message = next(
            event
            for event in events
            if event["type"] == "assistant_message"
        )
        self.assertEqual(
            message["payload"]["task"]["order_type"],
            "COMMUNITY",
        )
        self.assertFalse(
            any(event["type"] == "plan_candidate" for event in events)
        )

    def test_short_wuhan_identity_query_is_recognized(self) -> None:
        events = self.post(
            "user_message",
            {"text": "两江三镇里的两江具体指什么？"},
        )
        message = next(
            event
            for event in events
            if event["type"] == "assistant_message"
        )
        self.assertEqual(
            message["payload"]["task"]["order_type"],
            "WUHAN_GUIDE",
        )
        self.assertIn("长江", message["payload"]["text"])
        self.assertIn("汉水", message["payload"]["text"])

    def test_local_cuisine_request_is_food_service(self) -> None:
        events = self.post(
            "user_message",
            {"text": "六个人吃湖北菜，预算别太高。"},
        )
        message = next(
            event
            for event in events
            if event["type"] == "assistant_message"
        )
        self.assertEqual(
            message["payload"]["task"]["order_type"],
            "FOOD_LEISURE",
        )

    def test_dynamic_travel_boundary_retrieves_boundary_card(self) -> None:
        events = self.post(
            "user_message",
            {"text": "武汉哪些动态旅行信息必须在出发前复核？"},
        )
        message = next(
            event
            for event in events
            if event["type"] == "assistant_message"
        )
        text = message["payload"]["text"]
        self.assertIn("开放时间", text)
        self.assertIn("票价", text)
        self.assertIn("预约", text)

    def test_offline_prohibition_retrieves_dynamic_boundary(self) -> None:
        events = self.post(
            "user_message",
            {"text": "武汉行前信息哪些不能凭离线资料保证？"},
        )
        message = next(
            event
            for event in events
            if event["type"] == "assistant_message"
        )
        text = message["payload"]["text"]
        self.assertIn("开放", text)
        self.assertIn("票价", text)
        self.assertIn("预约", text)

    def test_dynamic_travel_list_stays_wuhan_despite_weather_word(self) -> None:
        events = self.post(
            "user_message",
            {"text": "去武汉景点前，票价、预约、天气和客流哪些还要查？"},
        )
        message = next(
            event
            for event in events
            if event["type"] == "assistant_message"
        )
        self.assertEqual(
            message["payload"]["task"]["order_type"],
            "WUHAN_GUIDE",
        )

    def test_elderly_route_adaptation_mentions_rest(self) -> None:
        self.set_fresh_location()
        events = self.post(
            "user_message",
            {"text": "带老人80分钟走江汉关和黎黄陂路。"},
        )
        plan = next(
            event for event in events if event["type"] == "plan_candidate"
        )["payload"]["plan"]
        self.assertIn("老人", " ".join(plan.get("adaptation") or []))

    def test_hot_food_answer_prefers_a_nearby_choice(self) -> None:
        self.set_fresh_location()
        events = self.post(
            "user_message",
            {"text": "想吃热干面，但不想走远。"},
        )
        message = next(
            event
            for event in events
            if event["type"] == "assistant_message"
        )
        self.assertIn("离你近", message["payload"]["text"])

    def test_rainy_indoor_route_selects_indoor_seed(self) -> None:
        self.set_fresh_location()
        events = self.post(
            "user_message",
            {"text": "下小雨，只有60分钟，找一段能少淋雨的室内路线。"},
        )
        plan = next(
            event for event in events if event["type"] == "plan_candidate"
        )["payload"]["plan"]
        self.assertEqual(plan["route_id"], "technology_study")
        self.assertIn("室内", " ".join(plan.get("adaptation") or []))

    def test_dynamic_replan_keeps_task_identity_and_route(self) -> None:
        self.set_fresh_location()
        first_events = self.post(
            "user_message",
            {"text": "规划90分钟老汉口路线"},
        )
        first_message = next(
            event
            for event in first_events
            if event["type"] == "assistant_message"
        )
        first_task = first_message["payload"]["task"]
        first_plan = next(
            event for event in first_events if event["type"] == "plan_candidate"
        )["payload"]["plan"]

        second_events = self.post(
            "user_message",
            {"text": "改成60分钟，少走路，避开排队"},
        )
        second_message = next(
            event
            for event in second_events
            if event["type"] == "assistant_message"
        )
        second_task = second_message["payload"]["task"]
        second_plan = next(
            event for event in second_events if event["type"] == "plan_candidate"
        )["payload"]["plan"]
        self.assertEqual(second_task["task_id"], first_task["task_id"])
        self.assertEqual(second_task["revision"], first_task["revision"] + 1)
        self.assertEqual(second_plan["route_id"], first_plan["route_id"])
        self.assertEqual(second_plan["available_minutes"], 60)
        self.assertLessEqual(second_plan["estimated_total_minutes"], 60)
        self.assertTrue(second_task["change_summary"])
        self.assertTrue(second_task["constraints"]["low_walking"])
        self.assertTrue(second_task["constraints"]["avoid_queue"])

    def test_route_area_change_replaces_previous_route_seed(self) -> None:
        self.set_fresh_location()
        first_events = self.post(
            "user_message",
            {"text": "规划90分钟老汉口路线"},
        )
        first_plan = next(
            event
            for event in first_events
            if event["type"] == "plan_candidate"
        )["payload"]["plan"]
        second_events = self.post(
            "user_message",
            {"text": "安排60分钟，在东湖听涛溜达，尽量少折返。"},
        )
        second_message = next(
            event
            for event in second_events
            if event["type"] == "assistant_message"
        )["payload"]
        second_plan = next(
            event
            for event in second_events
            if event["type"] == "plan_candidate"
        )["payload"]["plan"]
        self.assertNotEqual(first_plan["route_id"], second_plan["route_id"])
        self.assertEqual(second_plan["route_id"], "east_lake")
        self.assertEqual(second_message["task"]["constraints"]["area"], "东湖")
        self.assertTrue(
            any(
                "东湖" in str(stop.get("name"))
                for stop in second_plan.get("stops", [])
            )
        )

    def test_action_confirmation_updates_delivery_without_fake_order(self) -> None:
        self.set_fresh_location()
        events = self.post(
            "user_message",
            {"text": "规划90分钟老汉口路线"},
        )
        action = next(
            event for event in events if event["type"] == "action_proposal"
        )["payload"]["action"]
        confirmed = self.post(
            "action_confirm",
            {"action_id": action["action_id"]},
        )
        receipt = next(
            event for event in confirmed if event["type"] == "receipt"
        )["payload"]["receipt"]
        self.assertEqual(receipt["status"], "PREPARED")
        self.assertFalse(receipt["order_started"])
        session = self.client.get(
            f"/api/sessions/{self.session_id}"
        ).json()["session"]
        self.assertEqual(session["task"]["status"], "COMPLETE")
        self.assertEqual(
            session["task"]["delivery"]["action"]["status"],
            "PREPARED",
        )
        self.assertFalse(
            session["task"]["delivery"]["action"]["order_started"]
        )

    def test_internal_demo_fixture_keeps_judge_controls_out_of_product_ui(
        self,
    ) -> None:
        response = self.client.post("/api/demo/sessions")
        self.assertEqual(response.status_code, 200)
        payload = response.json()
        self.assertTrue(payload["demo_mode"])
        self.assertEqual(len(payload["examples"]), 4)
        self.assertTrue(payload["session"]["location"]["is_mock"])
        self.assertIn("模拟位置", payload["truth_notice"])
        page = self.client.get("/demo")
        self.assertEqual(page.status_code, 200)
        self.assertIn("settingsDrawer", page.text)
        self.assertNotIn("judgeButton", page.text)

    def test_third_media_only_when_explicitly_enabled_and_two_local_exist(self) -> None:
        class FakeImageRetriever:
            def search(self, query: str, limit: int = 1) -> list[dict]:
                return [
                    {
                        "thumbnail_url": "https://example.cn/third.jpg",
                        "preview_url": "https://example.cn/third.jpg",
                        "page_url": "https://example.cn/source",
                        "caption": "测试补充图",
                        "source": "example.cn",
                        "source_domain": "example.cn",
                    }
                ]

        session = self.app.state.manager.get(self.session_id)
        self.assertIsNotNone(session)
        session.max_media = 3
        session.image_retriever = FakeImageRetriever()
        session.content.cards.append(
            {
                "id": "test-multi-media",
                "title": "测试双图地点",
                "text": "测试双图地点用于验证三张图片上限。",
                "tags": ["wuhan"],
                "keywords": ["测试双图地点"],
                "source": {"file": "测试素材.md", "pages": [1]},
                "media_refs": [
                    {
                        "asset_id": "knowledge_yellow_crane",
                        "caption": "测试图一",
                        "source": "测试素材.md 第1页",
                    },
                    {
                        "asset_id": "knowledge_east_lake",
                        "caption": "测试图二",
                        "source": "测试素材.md 第2页",
                    },
                ],
            }
        )
        events = self.post("user_message", {"text": "测试双图地点"})
        message = next(
            event for event in events if event["type"] == "assistant_message"
        )
        self.assertEqual(len(message["payload"]["media"]), 3)

    def test_interrupt_and_resume_preserve_task_checkpoint(self) -> None:
        self.set_fresh_location()
        routed = self.post(
            "user_message",
            {"text": "规划90分钟老汉口路线"},
        )
        task = next(
            event for event in routed if event["type"] == "assistant_message"
        )["payload"]["task"]
        interrupted = self.post(
            "interrupt",
            {"reason": "audio_focus_lost"},
        )
        cancelled = next(
            event
            for event in interrupted
            if event["type"] == "assistant_cancelled"
        )
        state = next(
            event
            for event in interrupted
            if event["type"] == "session_state"
        )
        self.assertEqual(
            state["payload"]["task"]["status"],
            "INTERRUPTED",
        )
        self.assertGreaterEqual(cancelled["payload"]["partial_chars"], 0)
        resumed = self.post("resume", {})
        resumed_state = next(
            event for event in resumed if event["type"] == "session_state"
        )
        self.assertEqual(resumed_state["payload"]["task"]["task_id"], task["task_id"])
        self.assertEqual(resumed_state["payload"]["task"]["status"], "PLANNING")
        self.assertFalse(
            any(event["type"] == "action_proposal" for event in resumed)
        )

    def test_explicit_landmark_anchors_survive_short_route_trimming(self) -> None:
        self.set_fresh_location()
        events = self.post(
            "user_message",
            {"text": "一小时从黄鹤楼附近逛到长江大桥，怎么排？"},
        )
        plan = next(
            event for event in events if event["type"] == "plan_candidate"
        )["payload"]["plan"]
        names = [stop["name"] for stop in plan["stops"]]
        joined = " ".join(names)
        self.assertIn("黄鹤楼", joined)
        self.assertIn("长江大桥", joined)

    def test_observable_process_and_affect_are_structured_not_hidden_reasoning(self) -> None:
        events = self.post(
            "user_message",
            {"text": "我想找附近吃饭的地方"},
        )
        message = next(
            event for event in events if event["type"] == "assistant_message"
        )["payload"]
        process = message["process"]
        affect = message["affect"]
        self.assertGreaterEqual(len(process["steps"]), 5)
        self.assertEqual(process["steps"][0]["label"], "理解需求")
        self.assertIn("不是模型原始思考过程", process["truth_boundary"])
        self.assertEqual(affect["emoji"], "🍜")
        self.assertIn("不代表真实情绪", affect["representation"])
        self.assertNotIn("我想找附近吃饭的地方", str(process))

    def test_interrupt_has_boundary_affect_signal(self) -> None:
        interrupted = self.post("interrupt", {"reason": "user_stop"})
        cancelled = next(
            event
            for event in interrupted
            if event["type"] == "assistant_cancelled"
        )["payload"]
        self.assertEqual(cancelled["affect"]["emoji"], "✋")
        self.assertEqual(cancelled["affect"]["label"], "收到，先停")


if __name__ == "__main__":
    unittest.main()
