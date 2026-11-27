from __future__ import annotations

import asyncio
import io
import queue
import tempfile
import threading
import time
import unittest
from unittest.mock import patch
import wave
from array import array
from datetime import datetime, timedelta, timezone
from pathlib import Path

import httpx
from fastapi.testclient import TestClient

from runtime.saig_host.contracts import (
    ClientEvent,
    Freshness,
    LocationSnapshot,
    utc_now,
)
from runtime.saig_host.content_index import ContentIndex
from runtime.saig_host.narrator import (
    DeepSeekNarrator,
    DeterministicNarrator,
    NarrativeResult,
)
from runtime.saig_host.output_guard import (
    find_unsafe_action_claims,
    sanitize_unverified_realtime_claims,
    sanitize_unverified_reception_claims,
    sanitize_unverified_transit_claims,
    sanitize_unsafe_action_claims,
)
from runtime.saig_host.road_geocoder import (
    RoadGeocodeResult,
    RoadGeocoder,
    RoadGeocoderError,
)
from runtime.saig_host.server import PROJECT_ROOT, create_app
from runtime.saig_host.speech import MAX_SPEECH_CHARS


class StubbornSlowNarrator:
    name = "test-stubborn-stream"

    def __init__(self) -> None:
        self.cancelled = threading.Event()
        self.first_chunk_emitted = threading.Event()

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
        return NarrativeResult(text=fallback_text, provider=self.name)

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
        await on_delta("第一段增量")
        self.first_chunk_emitted.set()
        try:
            await asyncio.sleep(30)
        except asyncio.CancelledError:
            self.cancelled.set()
            return NarrativeResult(
                text="这段旧生成绝不能写回最终消息",
                provider=self.name,
                usage={"total_tokens": 17},
            )
        return NarrativeResult(text="不应到达", provider=self.name)


class ExplodingStreamingNarrator:
    name = "test-exploding-stream"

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
        return NarrativeResult(text=fallback_text, provider=self.name)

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
        await on_delta("即将失败的半截内容")
        raise RuntimeError("provider stream crashed")


class PausedStreamingNarrator:
    name = "test-paused-stream"

    def __init__(self) -> None:
        self.first_delta_sent = threading.Event()
        self.release = threading.Event()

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
        return NarrativeResult(text=fallback_text, provider=self.name)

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
        await on_delta("第一段")
        self.first_delta_sent.set()
        while not self.release.is_set():
            await asyncio.sleep(0.01)
        await on_delta("第二段")
        return NarrativeResult(
            text="第一段第二段",
            provider=self.name,
            usage={"total_tokens": 29},
            finish_reason="stop",
        )


class UnsafeActionClaimNarrator:
    name = "test-unsafe-claim"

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
        return NarrativeResult(
            text="已经下单成功，也完成了付款。",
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
        await on_delta("已经")
        await on_delta("下单成功")
        return NarrativeResult(
            text="已经下单成功",
            provider=self.name,
            usage={"total_tokens": 11},
            finish_reason="stop",
        )


class SafeNegationNarrator:
    name = "test-safe-negation"
    text = (
        "采用第三方服务时必须返回真实状态，未下单不能显示已下单。"
        "因此我不能声称已经下单成功，也不会说已付款或已叫车。"
    )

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
        return NarrativeResult(text=self.text, provider=self.name)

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
        chunk_size = 7
        for index in range(0, len(self.text), chunk_size):
            await on_delta(self.text[index : index + chunk_size])
        return NarrativeResult(
            text=self.text,
            provider=self.name,
            usage={"total_tokens": 13},
            finish_reason="stop",
        )


class UnverifiedFactNarrator:
    name = "test-unverified-fact"
    text = (
        "这个点开门的店不多。"
        "住地铁2号线沿线最省事，东湖、省博、黄鹤楼都能顺着走。"
        "我把步行十分钟内的搜索入口按距离放到屏幕上了。"
    )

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
        return NarrativeResult(text=self.text, provider=self.name)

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
        await on_delta(self.text)
        return NarrativeResult(
            text=self.text,
            provider=self.name,
            usage={"total_tokens": 21},
            finish_reason="stop",
        )


class ShortStreamingNarrator:
    name = "test-short-stream"
    text = "先核对时间，再按武汉出发倒排路线和交通。"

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
        return NarrativeResult(text=self.text, provider=self.name)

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
        await on_delta(self.text)
        return NarrativeResult(
            text=self.text,
            provider=self.name,
            usage={"total_tokens": 9},
            finish_reason="stop",
        )


class DelayedShortStreamingNarrator:
    name = "test-delayed-short-stream"
    text = "你好"

    def __init__(self) -> None:
        self.release = threading.Event()
        self.delta_emitted = threading.Event()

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
        return NarrativeResult(text=self.text, provider=self.name)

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
        await on_delta(self.text)
        self.delta_emitted.set()
        while not self.release.is_set():
            await asyncio.sleep(0.01)
        return NarrativeResult(
            text=self.text,
            provider=self.name,
            usage={"total_tokens": 4},
            finish_reason="stop",
        )


class StubRoadGeocoder:
    def __init__(self) -> None:
        self.error: Exception | None = None
        self.result = RoadGeocodeResult(
            country="示例国",
            province="示例省",
            city="示例市",
            county="示例区",
            township="示例街道",
            neighborhood="示例小区东区",
            road_name="示例路",
            road_distance_m=120.0,
            display_address=(
                "示例国 · 示例省 · 示例市 · 示例区 · "
                "示例街道 · 示例小区东区 · 示例路附近"
            ),
            source="Photon/OpenStreetMap + OSRM",
            truth_boundary=(
                "道路名称来自最近命名道路，仅表示附近，不代表门牌号或精确入口"
            ),
        )

    def reverse_geocode(self, latitude: float, longitude: float) -> RoadGeocodeResult:
        if self.error is not None:
            raise self.error
        return self.result


class LocationFreshnessTests(unittest.TestCase):
    def test_fresh(self) -> None:
        location = LocationSnapshot(
            latitude=30.0,
            longitude=114.0,
            accuracy_m=20,
            captured_at=utc_now(),
            source="gps",
        )
        self.assertEqual(location.freshness(), Freshness.FRESH)

    def test_stale(self) -> None:
        location = LocationSnapshot(
            latitude=30.0,
            longitude=114.0,
            accuracy_m=150,
            captured_at=utc_now() - timedelta(seconds=120),
            source="network",
        )
        self.assertEqual(location.freshness(), Freshness.STALE)

    def test_expired(self) -> None:
        location = LocationSnapshot(
            latitude=30.0,
            longitude=114.0,
            accuracy_m=20,
            captured_at=utc_now() - timedelta(seconds=400),
            source="gps",
        )
        self.assertEqual(location.freshness(), Freshness.EXPIRED)

    def test_unknown_high_accuracy(self) -> None:
        location = LocationSnapshot(
            latitude=30.0,
            longitude=114.0,
            accuracy_m=900,
            captured_at=utc_now() - timedelta(seconds=400),
            source="network",
        )
        self.assertEqual(location.freshness(), Freshness.UNKNOWN)

    def test_future_timestamp_is_unknown(self) -> None:
        location = LocationSnapshot(
            latitude=30.0,
            longitude=114.0,
            accuracy_m=20,
            captured_at=utc_now() + timedelta(seconds=120),
            source="gps",
        )
        self.assertEqual(location.freshness(), Freshness.UNKNOWN)


class RoadGeocoderParsingTests(unittest.TestCase):
    def setUp(self) -> None:
        self.geocoder = RoadGeocoder(timeout_seconds=0.1)

    def test_photon_selects_nearest_named_road_and_neighborhood(self) -> None:
        payload = {
            "features": [
                {
                    "type": "Feature",
                    "properties": {
                        "type": "locality",
                        "name": "示例小区东区",
                        "district": "示例街道",
                        "city": "示例市",
                        "state": "示例省",
                        "country": "示例国",
                    },
                    "geometry": {
                        "type": "Point",
                        "coordinates": [114.3056, 30.5932],
                    },
                },
                {
                    "type": "Feature",
                    "properties": {
                        "type": "house",
                        "name": "示例地点",
                        "street": "示例路",
                        "district": "示例街道",
                        "city": "示例市",
                        "state": "示例省",
                        "country": "示例国",
                    },
                    "geometry": {
                        "type": "Point",
                        "coordinates": [114.3013, 30.5915],
                    },
                },
                {
                    "type": "Feature",
                    "properties": {
                        "type": "street",
                        "name": "示例大道",
                        "district": "示例街道",
                        "city": "示例市",
                        "state": "示例省",
                        "country": "示例国",
                    },
                    "geometry": {
                        "type": "Point",
                        "coordinates": [114.3032, 30.5898],
                    },
                },
            ]
        }

        parsed = self.geocoder._parse_photon(
            payload,
            30.5937,
            114.3055,
        )

        self.assertIsNotNone(parsed)
        assert parsed is not None
        self.assertEqual(parsed.neighborhood, "示例小区东区")
        self.assertEqual(parsed.township, "示例街道")
        self.assertEqual(parsed.road_name, "示例路")
        self.assertIsNotNone(parsed.road_distance_m)

    def test_osrm_skips_unnamed_waypoints(self) -> None:
        payload = {
            "code": "Ok",
            "waypoints": [
                {"name": "", "distance": 10},
                {"name": "示例路", "distance": 120.0},
                {"name": "示例大道", "distance": 180.0},
            ],
        }

        road_name, distance = self.geocoder._parse_osrm(payload)

        self.assertEqual(road_name, "示例路")
        self.assertEqual(distance, 120.0)


class ContentIndexTests(unittest.TestCase):
    def setUp(self) -> None:
        self.index = ContentIndex.load(
            PROJECT_ROOT / "runtime" / "data" / "content_cards.json"
        )

    def test_two_character_chinese_query(self) -> None:
        hits = self.index.search("武汉")
        self.assertTrue(hits)
        self.assertIn("wuhan", hits[0].card["tags"])

    def test_community_query(self) -> None:
        hits = self.index.search("社区")
        self.assertTrue(hits)
        self.assertEqual(hits[0].card["id"], "spu-community")

    def test_spu_query(self) -> None:
        hits = self.index.search("SPU")
        self.assertTrue(hits)
        self.assertEqual(hits[0].card["id"], "spu-definition")

    def test_low_information_query_has_no_knowledge_hits(self) -> None:
        self.assertEqual(self.index.search("1"), [])


class HostFlowTests(unittest.TestCase):
    def setUp(self) -> None:
        self.temp = tempfile.TemporaryDirectory()
        self.client_seq = 0
        self.road_geocoder = StubRoadGeocoder()
        self.client = TestClient(
            create_app(
                ledger_dir=Path(self.temp.name) / "ledgers",
                state_dir=Path(self.temp.name) / "sessions",
                narrator=DeterministicNarrator(),
                road_geocoder=self.road_geocoder,
            )
        )
        response = self.client.post("/api/sessions")
        self.assertEqual(response.status_code, 200)
        self.session_id = response.json()["session"]["session_id"]

    def tearDown(self) -> None:
        self.client.close()
        self.temp.cleanup()

    def _event(self, event_type: str, payload: dict) -> dict:
        self.client_seq += 1
        return {
            "type": event_type,
            "session_id": self.session_id,
            "seq": self.client_seq,
            "occurred_at": utc_now().isoformat(),
            "payload": payload,
        }

    def _post(self, event_type: str, payload: dict) -> list[dict]:
        response = self.client.post(
            f"/api/sessions/{self.session_id}/events",
            json=self._event(event_type, payload),
        )
        self.assertEqual(response.status_code, 200, response.text)
        return response.json()["events"]

    def test_tts_endpoint_requires_text(self) -> None:
        response = self.client.get("/tts")
        self.assertEqual(response.status_code, 400)

    def test_health_reports_launcher_product_version(self) -> None:
        with patch.dict("os.environ", {"SAIG_PRODUCT_VERSION": "1.1.13-test"}):
            payload = self.client.get("/health").json()
        self.assertEqual(payload["product_version"], "1.1.13-test")

    def test_reverse_geocode_returns_nearby_road_with_truth_boundary(self) -> None:
        response = self.client.get(
            "/api/reverse-geocode",
            params={"lat": 30.5937, "lon": 114.3055},
        )
        self.assertEqual(response.status_code, 200, response.text)
        payload = response.json()
        self.assertEqual(payload["road_name"], "示例路")
        self.assertIn("示例路附近", payload["display_address"])
        self.assertIn("不代表门牌号", payload["truth_boundary"])
        self.assertEqual(response.headers["cache-control"], "no-store")

    def test_reverse_geocode_fails_closed_when_provider_unavailable(self) -> None:
        self.road_geocoder.error = RoadGeocoderError("provider down")
        response = self.client.get(
            "/api/reverse-geocode",
            params={"lat": 30.5937, "lon": 114.3055},
        )
        self.assertEqual(response.status_code, 503)

    def test_reverse_geocode_rejects_invalid_coordinates(self) -> None:
        response = self.client.get(
            "/api/reverse-geocode",
            params={"lat": 91, "lon": 114.3055},
        )
        self.assertEqual(response.status_code, 400)

    def test_tts_endpoint_returns_wav_from_local_voice_service(self) -> None:
        quiet_wav = io.BytesIO()
        with wave.open(quiet_wav, "wb") as source:
            source.setnchannels(1)
            source.setsampwidth(2)
            source.setframerate(16000)
            source.writeframes(array("h", [1200] * 3200).tobytes())

        class FakeResponse:
            status = 200

            def __enter__(self):
                return self

            def __exit__(self, exc_type, exc, traceback):
                return False

            def read(self) -> bytes:
                return quiet_wav.getvalue()

        with patch(
            "runtime.saig_host.server.urllib.request.urlopen",
            return_value=FakeResponse(),
        ):
            response = self.client.get("/tts", params={"text": "你好呀"})
        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.headers["content-type"], "audio/wav")
        self.assertTrue(response.content.startswith(b"RIFF"))
        with wave.open(io.BytesIO(response.content), "rb") as audio:
            samples = array("h")
            samples.frombytes(audio.readframes(audio.getnframes()))
        self.assertGreater(max(samples), 1200)

    def test_weather_plugin_returns_structured_result(self) -> None:
        geocode = {
            "results": [
                {
                    "latitude": 30.59,
                    "longitude": 114.30,
                    "name": "武汉",
                }
            ]
        }
        forecast = {
            "current": {
                "temperature_2m": 13.2,
                "apparent_temperature": 11.1,
                "relative_humidity_2m": 62,
                "precipitation": 0,
                "weather_code": 3,
                "wind_speed_10m": 7.4,
                "time": utc_now().strftime("%Y-%m-%dT%H:%M"),
            },
            "daily": {
                "time": ["2026-11-24", "2026-11-25"],
                "weather_code": [3, 61],
                "temperature_2m_max": [16, 14],
                "temperature_2m_min": [8, 7],
                "precipitation_probability_max": [10, 60],
            },
        }
        with patch.object(
            self.client.app.state.manager.services,
            "_read_json",
            side_effect=[geocode, forecast],
        ):
            events = self._post(
                "user_message",
                {"text": "武汉今天天气怎么样？"},
            )
        message = next(item for item in events if item["type"] == "assistant_message")
        weather = message["payload"]["service"]
        self.assertEqual(weather["kind"], "weather")
        self.assertEqual(weather["city"], "武汉")
        self.assertEqual(weather["condition"], "阴")
        self.assertIn("降雨概率", message["payload"]["text"])

    def test_local_places_plugin_returns_food_candidates(self) -> None:
        events = self._post(
            "user_message",
            {"text": "我想找附近吃饭的地方"},
        )
        message = next(item for item in events if item["type"] == "assistant_message")
        places = message["payload"]["service"]
        self.assertEqual(places["kind"], "places")
        self.assertGreaterEqual(len(places["items"]), 3)
        self.assertTrue(
            any("吉庆街" in item["name"] or "万松园" in item["name"] for item in places["items"])
        )

    def test_hunger_and_hot_food_are_local_places(self) -> None:
        for text in ("我饿了，有推荐吗", "想吃点热乎的"):
            events = self._post("user_message", {"text": text})
            message = next(
                item for item in events if item["type"] == "assistant_message"
            )
            self.assertEqual(message["payload"]["intent"], "local_places")
            self.assertEqual(message["payload"]["service"]["kind"], "places")
            self.assertNotIn("不能瞎报", message["payload"]["text"])

    def test_river_walk_routes_to_place_recommendation(self) -> None:
        events = self._post(
            "user_message",
            {"text": "带我去江边走走"},
        )
        message = next(item for item in events if item["type"] == "assistant_message")
        self.assertEqual(message["payload"]["intent"], "local_places")
        names = [
            item["name"] for item in message["payload"]["service"]["items"]
        ]
        self.assertIn("汉口江滩", names)
        self.assertIn("慢慢走", message["payload"]["text"])
        self.assertNotIn("吃得开心", message["payload"]["text"])

    def test_place_followup_uses_recent_recommendation(self) -> None:
        self._post("user_message", {"text": "带我去江边走走"})
        events = self._post("user_message", {"text": "刚才那个地方叫什么？"})
        message = next(item for item in events if item["type"] == "assistant_message")
        self.assertEqual(message["payload"]["intent"], "place_followup")
        self.assertIn("汉口江滩", message["payload"]["text"])

    def test_conversation_memory_is_cleared_on_host_restart(self) -> None:
        self._post("user_message", {"text": "我叫阿青，记住。"})
        second_app = create_app(
            ledger_dir=Path(self.temp.name) / "ledgers",
            state_dir=Path(self.temp.name) / "sessions",
            narrator=DeterministicNarrator(),
        )
        second = TestClient(second_app)
        try:
            restored = second.post(
                f"/api/sessions/{self.session_id}/events",
                json={
                    "type": "hello",
                    "session_id": self.session_id,
                    "seq": 2,
                    "occurred_at": utc_now().isoformat(),
                    "payload": {},
                },
            )
            self.assertEqual(restored.status_code, 200)
            payload = restored.json()["events"][0]["payload"]
            self.assertNotIn("conversation_history", payload)
            restored_session = second_app.state.manager.get(self.session_id)
            self.assertEqual(
                restored_session.conversation.stats()["message_count"],
                0,
            )
        finally:
            second.close()

    def _fresh_location_payload(self) -> dict:
        return {
            "location": {
                "latitude": 30.5928,
                "longitude": 114.3055,
                "accuracy_m": 18,
                "captured_at": utc_now().isoformat(),
                "source": "gps",
                "is_mock": False,
                "display_address": "中国 · 湖北省 · 武汉市 · 江岸区 · 测试地点",
                "address_source": "HarmonyOS Geocoder",
                "address_level": "place",
            }
        }

    def test_route_requires_location(self) -> None:
        events = self._post("user_message", {"text": "我只有九十分钟，规划一条老汉口路线"})
        message = next(e for e in events if e["type"] == "assistant_message")
        self.assertIn("不能确认你当前的位置", message["payload"]["text"])
        self.assertFalse(any(e["type"] == "plan_candidate" for e in events))

    def test_wuhan_answer_is_conversational_and_actionable(self) -> None:
        events = self._post("user_message", {"text": "请简要介绍武汉"})
        message = next(e for e in events if e["type"] == "assistant_message")
        text = message["payload"]["text"]
        speech = message["payload"]["speech_text"]
        self.assertLessEqual(len(text), 100)
        self.assertLessEqual(len(speech), MAX_SPEECH_CHARS)
        self.assertIn("两江三镇", speech)
        self.assertNotIn("真正好用", text)
        self.assertNotIn("不能只背百科", text)
        self.assertTrue(message["payload"]["delivery"]["sources"])

    def test_identity_question_gets_identity_answer(self) -> None:
        events = self._post("user_message", {"text": "你到底是谁"})
        message = next(e for e in events if e["type"] == "assistant_message")
        self.assertEqual(message["payload"]["intent"], "identity")
        self.assertIn("接待员", message["payload"]["text"])
        self.assertIn("接待员", message["payload"]["speech_text"])

    def test_time_question_uses_host_clock_and_shanghai_timezone(self) -> None:
        fixed = datetime(2026, 11, 25, 7, 30, 42, tzinfo=timezone.utc)
        with patch("runtime.saig_host.session._now", return_value=fixed):
            events = self._post("user_message", {"text": "现在几点了？"})
        message = next(e for e in events if e["type"] == "assistant_message")
        self.assertEqual(message["payload"]["intent"], "time")
        self.assertIn("2026年11月25日", message["payload"]["text"])
        self.assertIn("星期三", message["payload"]["text"])
        self.assertIn("15:30:42", message["payload"]["text"])
        self.assertIn("Asia/Shanghai", message["payload"]["text"])
        self.assertIn("设备时钟", message["payload"]["text"])
        self.assertEqual(message["payload"]["delivery"]["sources"], [])
        self.assertFalse(
            any(event["type"] == "source_selected" for event in events)
        )

    def test_session_context_refreshes_time_for_each_turn(self) -> None:
        session = self.client.app.state.manager.get(self.session_id)
        first_fixed = datetime(2026, 11, 25, 7, 30, 42, tzinfo=timezone.utc)
        second_fixed = datetime(2026, 11, 25, 7, 31, 43, tzinfo=timezone.utc)
        with patch(
            "runtime.saig_host.session._now",
            side_effect=[first_fixed, second_fixed],
        ):
            first = session._narrator_session_context()["current_time"]
            second = session._narrator_session_context()["current_time"]
        self.assertEqual(first["local_time"], "15:30:42")
        self.assertEqual(second["local_time"], "15:31:43")

    def test_streaming_time_turn_uses_device_clock_without_model(self) -> None:
        session = self.client.app.state.manager.get(self.session_id)
        fixed = datetime(2026, 11, 25, 7, 30, 42, tzinfo=timezone.utc)
        event = ClientEvent(
            type="user_message",
            session_id=self.session_id,
            seq=1,
            occurred_at=fixed,
            payload={"text": "现在几点了？"},
        )
        with patch("runtime.saig_host.session._now", return_value=fixed):
            context = session.begin_stream_user_message(event)
        self.assertEqual(context.intent, "time")
        self.assertTrue(context.skip_model)
        self.assertIn("2026年11月25日", context.fallback_text)
        self.assertIn("15:30:42", context.fallback_text)

    def test_english_mode_is_optional_and_persisted(self) -> None:
        events = self._post(
            "user_message",
            {"text": "请简要介绍武汉", "language_mode": "en"},
        )
        message = next(e for e in events if e["type"] == "assistant_message")
        self.assertEqual(message["payload"]["language_mode"], "en")
        self.assertIn("English mode is selected", message["payload"]["text"])
        self.assertNotIn("武汉是", message["payload"]["text"])
        self.assertIn("Wuhan", message["payload"]["speech_text"])

        session = self.client.get(
            f"/api/sessions/{self.session_id}"
        ).json()["session"]
        self.assertEqual(session["language_mode"], "en")

        chinese_only = self._post(
            "user_message",
            {"text": "再说一遍", "language_mode": "zh-CN"},
        )
        chinese_message = next(
            e for e in chinese_only if e["type"] == "assistant_message"
        )
        self.assertEqual(chinese_message["payload"]["language_mode"], "zh-CN")
        self.assertNotIn("English mode is selected", chinese_message["payload"]["text"])

    def test_general_fallback_does_not_append_unrelated_knowledge(self) -> None:
        for text in (
            "1",
            "随便打几个字",
            "公司",
            "我们公司是武汉的",
            "我住在武汉附近",
            "12345",
        ):
            events = self._post("user_message", {"text": text})
            message = next(
                e for e in events if e["type"] == "assistant_message"
            )
            self.assertEqual(message["payload"]["intent"], "general")
            self.assertIn("没判断出具体需求", message["payload"]["text"])
            self.assertLessEqual(len(message["payload"]["text"]), 80)
            self.assertNotIn("线上四项", message["payload"]["text"])
            self.assertNotIn("108", message["payload"]["text"])
            self.assertEqual(message["payload"]["delivery"]["sources"], [])

    def test_stale_location_does_not_generate_route(self) -> None:
        payload = self._fresh_location_payload()
        payload["location"]["captured_at"] = (
            utc_now() - timedelta(seconds=120)
        ).isoformat()
        payload["location"]["accuracy_m"] = 160
        self._post("context_update", payload)
        events = self._post("user_message", {"text": "给我一条九十分钟路线"})
        self.assertFalse(any(e["type"] == "plan_candidate" for e in events))

    def test_route_and_confirmation_are_idempotent(self) -> None:
        self._post("context_update", self._fresh_location_payload())
        events = self._post(
            "user_message",
            {"text": "我只有九十分钟，想看老汉口，也想边走边吃点东西，最后回到智民里。"},
        )
        plan_event = next(e for e in events if e["type"] == "plan_candidate")
        action_event = next(e for e in events if e["type"] == "action_proposal")
        message_event = next(e for e in events if e["type"] == "assistant_message")
        self.assertEqual(
            message_event["payload"]["display_text"],
            message_event["payload"]["text"],
        )
        self.assertLessEqual(
            len(message_event["payload"]["speech_text"]),
            MAX_SPEECH_CHARS,
        )
        self.assertIn("90", message_event["payload"]["speech_text"])
        self.assertIn("江汉关", message_event["payload"]["speech_text"])
        self.assertLessEqual(
            plan_event["payload"]["plan"]["estimated_total_minutes"],
            plan_event["payload"]["plan"]["available_minutes"],
        )
        self.assertTrue(any(
            source.get("file") == plan_event["payload"]["plan"]["source_file"]
            for source in message_event["payload"]["delivery"]["sources"]
        ))
        action_id = action_event["payload"]["action"]["action_id"]
        self.assertNotIn(
            "external_links",
            action_event["payload"]["action"],
        )

        first = self._post("action_confirm", {"action_id": action_id})
        second = self._post("action_confirm", {"action_id": action_id})
        first_receipt = next(e for e in first if e["type"] == "receipt")
        self.assertEqual(first_receipt["payload"]["receipt"]["status"], "PREPARED")
        self.assertFalse(first_receipt["payload"]["receipt"]["order_started"])
        self.assertEqual(
            len(first_receipt["payload"]["receipt"]["external_links"]),
            3,
        )
        self.assertTrue(any(e["type"] == "error" for e in second))

    def test_interrupt_clears_pending_action(self) -> None:
        self._post("context_update", self._fresh_location_payload())
        events = self._post("user_message", {"text": "给我一条90分钟老汉口路线"})
        action_id = next(
            e for e in events if e["type"] == "action_proposal"
        )["payload"]["action"]["action_id"]
        interrupted = self._post("interrupt", {"reason": "audio_focus_lost"})
        self.assertTrue(any(e["state"] == "INTERRUPTED" for e in interrupted))
        after = self._post("action_confirm", {"action_id": action_id})
        self.assertEqual(after[0]["type"], "error")
        self.assertEqual(after[0]["payload"]["code"], "NO_PENDING_ACTION")

    def test_action_cancel_creates_receipt(self) -> None:
        self._post("context_update", self._fresh_location_payload())
        events = self._post("user_message", {"text": "给我一条90分钟老汉口路线"})
        action_id = next(
            e for e in events if e["type"] == "action_proposal"
        )["payload"]["action"]["action_id"]
        cancelled = self._post("action_cancel", {"action_id": action_id})
        receipt = next(e for e in cancelled if e["type"] == "receipt")
        self.assertEqual(receipt["payload"]["receipt"]["status"], "CANCELLED")

    def test_action_cancel_without_pending_does_not_rewrite_task(self) -> None:
        events = self._post("user_message", {"text": "介绍武汉"})
        self.assertFalse(any(e["type"] == "action_proposal" for e in events))
        before = self._post("hello", {})[0]["payload"]["task"]
        self.assertEqual(before["status"], "COMPLETE")

        cancelled = self._post("action_cancel", {})
        self.assertEqual(cancelled[0]["type"], "error")
        self.assertEqual(cancelled[0]["payload"]["code"], "NO_PENDING_ACTION")

        after = self._post("hello", {})[0]["payload"]["task"]
        self.assertEqual(after["task_id"], before["task_id"])
        self.assertEqual(after["revision"], before["revision"])
        self.assertEqual(after["status"], before["status"])

    def test_full_demo_path_covers_four_functions(self) -> None:
        self._post("context_update", self._fresh_location_payload())
        route_events = self._post(
            "user_message",
            {"text": "我只有九十分钟，想看老汉口，也想边走边吃点东西。"},
        )
        self.assertTrue(any(e["type"] == "plan_candidate" for e in route_events))
        implicit_revision = self._post(
            "user_message",
            {"text": "带老人，少走路；如果雨大了，给我一版不用来回折返的。"},
        )
        implicit_revision_payload = next(
            event
            for event in implicit_revision
            if event["type"] == "assistant_message"
        )["payload"]
        self.assertEqual(implicit_revision_payload["intent"], "route")
        self.assertGreaterEqual(
            implicit_revision_payload["task"]["revision"],
            2,
        )
        interrupted = self._post("interrupt", {"reason": "audio_focus_lost"})
        self.assertTrue(any(e["state"] == "INTERRUPTED" for e in interrupted))
        resumed = self._post("resume", {})
        self.assertTrue(any(e["state"] == "IDLE" for e in resumed))
        community = self._post("user_message", {"text": "介绍数命SPU社区"})
        self.assertIn(
            "江岸智民里",
            next(e for e in community if e["type"] == "assistant_message")[
                "payload"
            ]["text"],
        )
        spu_saig = self._post(
            "user_message",
            {"text": "解释SPU、U=P^S，再介绍SAIG的要求"},
        )
        spu_text = next(
            e for e in spu_saig if e["type"] == "assistant_message"
        )["payload"]["text"]
        self.assertIn("独立判断", spu_text)
        self.assertIn("U = P^S", spu_text)
        implicit_spu = self._post(
            "user_message",
            {
                "text": (
                    "刚才有人说，一个人加 AI 就是一个生产单元。"
                    "那这次比赛为什么不比谁的模型多，"
                    "反而让参赛者做城市接待员？"
                )
            },
        )
        implicit_payload = next(
            event
            for event in implicit_spu
            if event["type"] == "assistant_message"
        )["payload"]
        self.assertEqual(implicit_payload["intent"], "spu_saig")
        self.assertIn("SPU", implicit_payload["text"])
        source_titles = [
            source.get("title", "")
            for source in implicit_payload.get("delivery", {}).get(
                "sources", []
            )
        ]
        self.assertFalse(
            any("百度" in title for title in source_titles),
            source_titles,
        )

    def test_websocket_event_round_trip(self) -> None:
        with self.client.websocket_connect(f"/ws/{self.session_id}") as websocket:
            initial = websocket.receive_json()
            self.assertEqual(initial["type"], "session_state")
            websocket.send_json(
                self._event(
                    "user_message",
                    {"text": "介绍一下数命SPU社区"},
                )
            )
            events = []
            while True:
                payload = websocket.receive_json()
                events.append(payload)
                if payload["type"] == "session_state":
                    break
            self.assertTrue(any(event["type"] == "assistant_message" for event in events))

    def test_session_id_mismatch_is_rejected(self) -> None:
        event = self._event("resume", {})
        event["session_id"] = "another-session"
        response = self.client.post(
            f"/api/sessions/{self.session_id}/events",
            json=event,
        )
        self.assertEqual(response.status_code, 400)

    def test_duplicate_and_missing_client_seq_are_rejected(self) -> None:
        event = self._event("user_message", {"text": "请简要介绍武汉"})
        first = self.client.post(
            f"/api/sessions/{self.session_id}/events",
            json=event,
        )
        self.assertEqual(first.status_code, 200, first.text)
        self.assertTrue(
            any(
                item["type"] == "assistant_message"
                for item in first.json()["events"]
            )
        )

        duplicate = self.client.post(
            f"/api/sessions/{self.session_id}/events",
            json=event,
        )
        self.assertEqual(duplicate.status_code, 200, duplicate.text)
        self.assertEqual(
            duplicate.json()["events"][0]["payload"]["code"],
            "STALE_OR_DUPLICATE_SEQ",
        )
        session = self.client.app.state.manager.get(self.session_id)
        self.assertEqual(session.last_client_seq, event["seq"])

        missing = self._event("resume", {})
        missing.pop("seq")
        rejected = self.client.post(
            f"/api/sessions/{self.session_id}/events",
            json=missing,
        )
        self.assertEqual(rejected.status_code, 200, rejected.text)
        self.assertEqual(
            rejected.json()["events"][0]["payload"]["code"],
            "CLIENT_SEQ_REQUIRED",
        )

    def test_action_confirmation_requires_explicit_action_id(self) -> None:
        self._post("context_update", self._fresh_location_payload())
        proposed = self._post(
            "user_message",
            {"text": "给我一条90分钟老汉口路线"},
        )
        action = next(
            item
            for item in proposed
            if item["type"] == "action_proposal"
        )["payload"]["action"]
        confirmed = self._post("action_confirm", {})
        self.assertEqual(confirmed[0]["type"], "error")
        self.assertEqual(
            confirmed[0]["payload"]["code"],
            "MISSING_ACTION_ID",
        )
        self.assertFalse(
            any(item["type"] == "receipt" for item in confirmed)
        )
        session = self.client.app.state.manager.get(self.session_id)
        self.assertEqual(
            session.pending_action["action_id"],
            action["action_id"],
        )

    def test_health_reports_corrupt_snapshot(self) -> None:
        state_dir = Path(self.temp.name) / "corrupt-sessions"
        state_dir.mkdir(parents=True)
        (state_dir / "saig-broken.json").write_text(
            "{not-json",
            encoding="utf-8",
        )
        with TestClient(
            create_app(
                ledger_dir=Path(self.temp.name) / "corrupt-ledgers",
                state_dir=state_dir,
                narrator=DeterministicNarrator(),
            )
        ) as client:
            health = client.get("/health").json()
        self.assertEqual(health["snapshot_skip_count"], 1)
        self.assertTrue(
            any(
                reason.startswith("saig-broken.json:")
                for reason in health["snapshot_skip_reasons"]
            )
        )

    def test_ledger_is_hash_chained(self) -> None:
        self._post("context_update", self._fresh_location_payload())
        self._post("user_message", {"text": "这是一段不应明文进入普通账本的用户问题"})
        response = self.client.get(f"/api/sessions/{self.session_id}/ledger")
        self.assertEqual(response.status_code, 200)
        records = response.json()["events"]
        self.assertGreaterEqual(len(records), 3)
        previous = "GENESIS"
        for record in records:
            self.assertEqual(record["previous_hash"], previous)
            previous = record["hash"]
        ledger_raw = Path(
            self.temp.name, "ledgers", f"{self.session_id}.jsonl"
        ).read_text(encoding="utf-8")
        self.assertNotIn("30.5928", ledger_raw)
        self.assertNotIn("114.3055", ledger_raw)
        self.assertNotIn("中国 · 湖北省 · 武汉市 · 江岸区 · 测试地点", ledger_raw)
        self.assertNotIn("这是一段不应明文进入普通账本的用户问题", ledger_raw)
        self.assertNotIn('"display_text":', ledger_raw)
        self.assertNotIn('"speech_text":', ledger_raw)

    def test_delete_session_removes_state_ledger_and_memory(self) -> None:
        self._post("context_update", self._fresh_location_payload())
        other_session = self.client.post("/api/sessions")
        self.assertEqual(other_session.status_code, 200)
        other_session_id = other_session.json()["session"]["session_id"]
        snapshot_path = Path(
            self.temp.name,
            "sessions",
            f"{self.session_id}.json",
        )
        ledger_path = Path(
            self.temp.name,
            "ledgers",
            f"{self.session_id}.jsonl",
        )
        self.assertTrue(snapshot_path.is_file())
        self.assertTrue(ledger_path.is_file())

        response = self.client.delete(f"/api/sessions/{self.session_id}")

        self.assertEqual(response.status_code, 200, response.text)
        self.assertEqual(
            response.json(),
            {"deleted": True, "session_id": self.session_id},
        )
        self.assertIsNone(
            self.client.app.state.manager.get(self.session_id)
        )
        self.assertFalse(snapshot_path.exists())
        self.assertFalse(ledger_path.exists())
        self.assertEqual(
            self.client.get(
                f"/api/sessions/{other_session_id}"
            ).status_code,
            200,
        )
        self.assertEqual(
            self.client.get(f"/api/sessions/{self.session_id}").status_code,
            404,
        )
        self.assertEqual(
            self.client.delete(
                f"/api/sessions/{self.session_id}"
            ).status_code,
            404,
        )

    def test_address_stays_in_memory_and_is_available_to_narrator(self) -> None:
        self._post("context_update", self._fresh_location_payload())

        session = self.client.get(
            f"/api/sessions/{self.session_id}"
        ).json()["session"]
        self.assertEqual(
            session["location"]["display_address"],
            "中国 · 湖北省 · 武汉市 · 江岸区 · 测试地点",
        )
        self.assertEqual(
            session["location"]["address_source"],
            "HarmonyOS Geocoder",
        )
        self.assertEqual(session["location"]["address_level"], "place")

        ledger_raw = Path(
            self.temp.name, "ledgers", f"{self.session_id}.jsonl"
        ).read_text(encoding="utf-8")
        snapshot_raw = Path(
            self.temp.name, "sessions", f"{self.session_id}.json"
        ).read_text(encoding="utf-8")
        for raw in (ledger_raw, snapshot_raw):
            self.assertNotIn(
                "中国 · 湖北省 · 武汉市 · 江岸区 · 测试地点",
                raw,
            )
            self.assertNotIn("30.5928", raw)
            self.assertNotIn("114.3055", raw)

    def test_ui_is_served(self) -> None:
        root = self.client.get("/")
        styles = self.client.get("/assets/styles.css")
        self.assertEqual(root.status_code, 200)
        self.assertIn("城市 AI 接待员", root.text)
        self.assertEqual(styles.status_code, 200)

    def test_session_survives_host_restart(self) -> None:
        ledger_dir = Path(self.temp.name) / "restart-ledgers"
        state_dir = Path(self.temp.name) / "restart-sessions"
        first_app = create_app(
            ledger_dir=ledger_dir,
            state_dir=state_dir,
            narrator=DeterministicNarrator(),
        )
        first = TestClient(first_app)
        try:
            session = first.post("/api/sessions").json()["session"]
            session_id = session["session_id"]
            for seq, (event_type, payload) in enumerate(
                (
                    ("context_update", self._fresh_location_payload()),
                    (
                        "user_message",
                        {"text": "给我一条九十分钟老汉口路线"},
                    ),
                ),
                start=1,
            ):
                response = first.post(
                    f"/api/sessions/{session_id}/events",
                    json={
                        "type": event_type,
                        "session_id": session_id,
                        "seq": seq,
                        "occurred_at": utc_now().isoformat(),
                        "payload": payload,
                    },
                )
                self.assertEqual(response.status_code, 200, response.text)
                if event_type == "user_message":
                    events = response.json()["events"]
                    action_id = next(
                        event
                        for event in events
                        if event["type"] == "action_proposal"
                    )["payload"]["action"]["action_id"]
        finally:
            first.close()

        second_app = create_app(
            ledger_dir=ledger_dir,
            state_dir=state_dir,
            narrator=DeterministicNarrator(),
        )
        second = TestClient(second_app)
        try:
            restored = second.get(f"/api/sessions/{session_id}")
            self.assertEqual(restored.status_code, 200)
            body = restored.json()["session"]
            self.assertEqual(body["state"], "WAITING_CONFIRMATION")
            self.assertEqual(body["pending_action"]["action_id"], action_id)
            self.assertEqual(body["location"], None)
            self.assertIn("本地快照恢复", body["restored_notice"])
            snapshot_raw = Path(
                state_dir, f"{session_id}.json"
            ).read_text(encoding="utf-8")
            self.assertNotIn("30.5928", snapshot_raw)
            self.assertNotIn("114.3055", snapshot_raw)
            self.assertNotIn("conversation_history", snapshot_raw)
            self.assertIn("audit_summary", snapshot_raw)
            self.assertNotIn("我叫阿青", snapshot_raw)
            restored_session = second_app.state.manager.get(session_id)
            self.assertEqual(
                restored_session.conversation.stats()["message_count"],
                0,
            )

            confirmed = second.post(
                f"/api/sessions/{session_id}/events",
                json={
                    "type": "action_confirm",
                    "session_id": session_id,
                    "seq": 3,
                    "occurred_at": utc_now().isoformat(),
                    "payload": {"action_id": action_id},
                },
            )
            self.assertEqual(confirmed.status_code, 200)
            receipt = next(
                event
                for event in confirmed.json()["events"]
                if event["type"] == "receipt"
            )
            self.assertEqual(receipt["payload"]["receipt"]["status"], "PREPARED")
        finally:
            second.close()

    def test_restored_session_reports_pending_action_on_hello(self) -> None:
        ledger_dir = Path(self.temp.name) / "hello-ledgers"
        state_dir = Path(self.temp.name) / "hello-sessions"
        first_app = create_app(
            ledger_dir=ledger_dir,
            state_dir=state_dir,
            narrator=DeterministicNarrator(),
        )
        first = TestClient(first_app)
        try:
            session_id = first.post("/api/sessions").json()["session"]["session_id"]
            for seq, (event_type, payload) in enumerate(
                (
                    ("context_update", self._fresh_location_payload()),
                    ("user_message", {"text": "给我一条90分钟老汉口路线"}),
                ),
                start=1,
            ):
                first.post(
                    f"/api/sessions/{session_id}/events",
                    json={
                        "type": event_type,
                        "session_id": session_id,
                        "seq": seq,
                        "occurred_at": utc_now().isoformat(),
                        "payload": payload,
                    },
                )
        finally:
            first.close()

        second_app = create_app(
            ledger_dir=ledger_dir,
            state_dir=state_dir,
            narrator=DeterministicNarrator(),
        )
        second = TestClient(second_app)
        try:
            with second.websocket_connect(f"/ws/{session_id}") as websocket:
                hello = websocket.receive_json()
                self.assertEqual(hello["type"], "session_state")
                self.assertIn("pending_action", hello["payload"])
                self.assertIn("last_plan", hello["payload"])
        finally:
            second.close()


class StreamingHostTests(unittest.TestCase):
    def setUp(self) -> None:
        self.temp = tempfile.TemporaryDirectory()
        self.clients: list[TestClient] = []

    def tearDown(self) -> None:
        for client in self.clients:
            client.close()
        self.temp.cleanup()

    def _create(self, narrator):
        client = TestClient(
            create_app(
                ledger_dir=Path(self.temp.name) / "ledgers",
                state_dir=Path(self.temp.name) / "sessions",
                narrator=narrator,
            )
        )
        self.clients.append(client)
        response = client.post("/api/sessions")
        self.assertEqual(response.status_code, 200, response.text)
        return client, response.json()["session"]["session_id"]

    def _event(
        self,
        session_id: str,
        event_type: str,
        payload: dict,
        seq: int = 1,
    ) -> dict:
        return {
            "type": event_type,
            "session_id": session_id,
            "seq": seq,
            "occurred_at": utc_now().isoformat(),
            "payload": payload,
        }

    def _location_payload(self) -> dict:
        return {
            "location": {
                "latitude": 30.5928,
                "longitude": 114.3055,
                "accuracy_m": 18,
                "captured_at": utc_now().isoformat(),
                "source": "gps",
                "is_mock": False,
            }
        }

    def _mismatched_location_payload(self) -> dict:
        payload = self._location_payload()
        payload["location"].update(
            {
                "display_address": (
                    "中国 · 河北省 · 廊坊市 · 大厂回族自治县 附近"
                ),
                "address_source": "HarmonyOS Geocoder",
                "address_level": "district",
            }
        )
        return payload

    def test_unverified_fact_claims_are_sanitized_in_final_message(self) -> None:
        client, session_id = self._create(UnverifiedFactNarrator())
        with client.websocket_connect(f"/ws/{session_id}") as websocket:
            self.assertEqual(websocket.receive_json()["type"], "session_state")
            websocket.send_json(
                self._event(
                    session_id,
                    "user_message",
                    {"text": "介绍武汉，顺便给我一点实在建议。"},
                )
            )
            events = []
            while True:
                event = websocket.receive_json()
                events.append(event)
                if event["type"] == "assistant_message":
                    break

        message = next(
            event
            for event in events
            if event["type"] == "assistant_message"
        )
        final_text = message["payload"]["text"]
        self.assertNotIn("开门的店不多", final_text)
        self.assertNotIn("地铁2号线", final_text)
        self.assertNotIn("放到屏幕上", final_text)
        self.assertIn("不少店还没开", final_text)
        self.assertIn("确定到达站后再核", final_text)
        self.assertIn("找不到就不硬编", final_text)

    def test_location_confirmation_is_the_first_stream_delta_once(self) -> None:
        client, session_id = self._create(ShortStreamingNarrator())
        with client.websocket_connect(f"/ws/{session_id}") as websocket:
            self.assertEqual(websocket.receive_json()["type"], "session_state")
            websocket.send_json(
                self._event(
                    session_id,
                    "context_update",
                    self._mismatched_location_payload(),
                )
            )
            self.assertEqual(websocket.receive_json()["type"], "session_state")
            websocket.send_json(
                self._event(
                    session_id,
                    "user_message",
                    {
                        "text": (
                            "我现在在武汉，帮我用一句话说明你接下来"
                            "会怎么安排。"
                        )
                    },
                    seq=2,
                )
            )

            events = []
            while True:
                event = websocket.receive_json()
                events.append(event)
                if event["type"] == "assistant_message":
                    break

        deltas = [
            event["payload"]["delta"]
            for event in events
            if event["type"] == "assistant_delta"
        ]
        self.assertTrue(deltas)
        streamed_text = "".join(deltas)
        self.assertTrue(
            streamed_text.startswith(
                "你说从武汉出发，但当前设备定位显示河北廊坊。"
            )
        )
        self.assertEqual(streamed_text.count("请确认一下"), 1)

        message = next(
            event
            for event in events
            if event["type"] == "assistant_message"
        )
        final_text = message["payload"]["text"]
        self.assertTrue(
            final_text.startswith(
                "你说从武汉出发，但当前设备定位显示河北廊坊。"
            )
        )
        self.assertEqual(final_text.count("请确认一下"), 1)

    def test_location_confirmation_survives_stream_failure(self) -> None:
        client, session_id = self._create(ExplodingStreamingNarrator())
        with client.websocket_connect(f"/ws/{session_id}") as websocket:
            self.assertEqual(websocket.receive_json()["type"], "session_state")
            websocket.send_json(
                self._event(
                    session_id,
                    "context_update",
                    self._mismatched_location_payload(),
                )
            )
            self.assertEqual(websocket.receive_json()["type"], "session_state")
            websocket.send_json(
                self._event(
                    session_id,
                    "user_message",
                    {
                        "text": (
                            "我现在在武汉，帮我用一句话说明你接下来"
                            "会怎么安排。"
                        )
                    },
                    seq=2,
                )
            )

            events = []
            while True:
                event = websocket.receive_json()
                events.append(event)
                if event["type"] == "assistant_message":
                    break

        deltas = [
            event["payload"]["delta"]
            for event in events
            if event["type"] == "assistant_delta"
        ]
        self.assertTrue(
            "".join(deltas).startswith(
                "你说从武汉出发，但当前设备定位显示河北廊坊。"
            )
        )
        message = next(
            event
            for event in events
            if event["type"] == "assistant_message"
        )
        final_text = message["payload"]["text"]
        self.assertTrue(
            final_text.startswith(
                "你说从武汉出发，但当前设备定位显示河北廊坊。"
            )
        )
        self.assertEqual(final_text.count("请确认一下"), 1)

    def test_stop_cancels_stream_and_blocks_old_final_write(self) -> None:
        narrator = StubbornSlowNarrator()
        client, session_id = self._create(narrator)
        with client.websocket_connect(f"/ws/{session_id}") as websocket:
            self.assertEqual(websocket.receive_json()["type"], "session_state")
            websocket.send_json(
                self._event(session_id, "context_update", self._location_payload())
            )
            self.assertEqual(websocket.receive_json()["type"], "session_state")
            websocket.send_json(
                self._event(
                    session_id,
                    "user_message",
                    {"text": "给我一条九十分钟老汉口路线"},
                    seq=2,
                )
            )

            before_stop = []
            while True:
                event = websocket.receive_json()
                before_stop.append(event)
                if event["type"] == "assistant_started":
                    break
            self.assertEqual(before_stop[0]["type"], "assistant_started")
            generation_id = before_stop[0]["payload"]["generation_id"]
            self.assertTrue(narrator.first_chunk_emitted.wait(timeout=1.0))

            started_at = time.monotonic()
            websocket.send_json(
                self._event(
                    session_id,
                    "interrupt",
                    {"reason": "user_stop"},
                    seq=3,
                )
            )
            after_stop = []
            while True:
                event = websocket.receive_json()
                after_stop.append(event)
                if event["type"] == "session_state":
                    break
            cancelled = next(
                item
                for item in after_stop
                if item["type"] == "assistant_cancelled"
            )
            self.assertEqual(cancelled["payload"]["generation_id"], generation_id)
            self.assertFalse(cancelled["payload"]["already_stopped"])
            self.assertGreater(cancelled["payload"]["partial_chars"], 0)
            self.assertLess(time.monotonic() - started_at, 0.5)
            self.assertFalse(any(item["type"] == "assistant_message" for item in after_stop))
            self.assertFalse(any(item["type"] == "plan_candidate" for item in after_stop))
            self.assertFalse(any(item["type"] == "action_proposal" for item in after_stop))
            cancelled_index = after_stop.index(cancelled)
            self.assertFalse(
                any(
                    item["type"] == "assistant_delta"
                    for item in after_stop[cancelled_index + 1 :]
                )
            )

            websocket.send_json(
                self._event(
                    session_id,
                    "interrupt",
                    {"reason": "user_stop"},
                    seq=4,
                )
            )
            repeated = []
            while True:
                event = websocket.receive_json()
                repeated.append(event)
                if event["type"] == "session_state":
                    break
            repeated_cancel = next(
                item
                for item in repeated
                if item["type"] == "assistant_cancelled"
            )
            self.assertTrue(repeated_cancel["payload"]["already_stopped"])

        self.assertTrue(narrator.cancelled.wait(timeout=1.0))
        time.sleep(0.1)
        session_response = client.get(f"/api/sessions/{session_id}")
        self.assertEqual(session_response.status_code, 200)
        session = session_response.json()["session"]
        self.assertEqual(session["state"], "INTERRUPTED")
        self.assertIsNone(session["pending_action"])
        self.assertIsNone(session["last_plan"])
        self.assertEqual(client.get("/health").json()["active_generations"], 0)

        confirmed = client.post(
            f"/api/sessions/{session_id}/events",
            json=self._event(
                session_id,
                "action_confirm",
                {},
                seq=5,
            ),
        )
        self.assertEqual(confirmed.status_code, 200, confirmed.text)
        failure = confirmed.json()["events"][0]
        self.assertEqual(failure["type"], "error")
        self.assertEqual(failure["payload"]["code"], "NO_PENDING_ACTION")

        ledger_raw = Path(
            self.temp.name,
            "ledgers",
            f"{session_id}.jsonl",
        ).read_text(encoding="utf-8")
        self.assertNotIn("第一段增量", ledger_raw)
        self.assertNotIn("这段旧生成绝不能写回最终消息", ledger_raw)

    def test_short_delta_flushes_before_generation_completes(self) -> None:
        narrator = DelayedShortStreamingNarrator()
        client, session_id = self._create(narrator)
        with client.websocket_connect(f"/ws/{session_id}") as websocket:
            self.assertEqual(
                websocket.receive_json()["type"],
                "session_state",
            )
            websocket.send_json(
                self._event(
                    session_id,
                    "user_message",
                    {"text": "随便说一句"},
                )
            )
            while websocket.receive_json()["type"] != "assistant_started":
                pass
            self.assertTrue(narrator.delta_emitted.wait(timeout=1.0))

            received: queue.Queue[dict] = queue.Queue()

            def receive_one() -> None:
                received.put(websocket.receive_json())

            reader = threading.Thread(target=receive_one, daemon=True)
            reader.start()
            delta = received.get(timeout=0.8)
            reader.join(timeout=1.0)
            self.assertFalse(reader.is_alive())
            self.assertEqual(delta["type"], "assistant_delta")
            self.assertEqual(delta["payload"]["delta"], "你好")

            narrator.release.set()
            while True:
                event = websocket.receive_json()
                if event["type"] == "assistant_message":
                    self.assertEqual(event["payload"]["text"], "你好")
                    break

    def test_second_websocket_disconnect_keeps_first_generation(
        self,
    ) -> None:
        narrator = StubbornSlowNarrator()
        client, session_id = self._create(narrator)
        with client.websocket_connect(f"/ws/{session_id}") as first:
            self.assertEqual(first.receive_json()["type"], "session_state")
            first.send_json(
                self._event(session_id, "context_update", self._location_payload())
            )
            self.assertEqual(first.receive_json()["type"], "session_state")
            first.send_json(
                self._event(
                    session_id,
                    "user_message",
                    {"text": "给我一条九十分钟老汉口路线"},
                    seq=2,
                )
            )
            while first.receive_json()["type"] != "assistant_started":
                pass
            self.assertTrue(narrator.first_chunk_emitted.wait(timeout=1.0))

            with client.websocket_connect(f"/ws/{session_id}") as second:
                self.assertEqual(second.receive_json()["type"], "session_state")

            deadline = time.monotonic() + 1.0
            while (
                client.get("/health").json()["active_generations"] != 1
                and time.monotonic() < deadline
            ):
                time.sleep(0.01)
            self.assertEqual(
                client.get("/health").json()["active_generations"],
                1,
            )

            first.send_json(
                self._event(
                    session_id,
                    "interrupt",
                    {"reason": "test_cleanup"},
                    seq=3,
                )
            )
            while True:
                event = first.receive_json()
                if event["type"] == "session_state":
                    break
        self.assertTrue(narrator.cancelled.wait(timeout=1.0))

    def test_plan_and_action_wait_for_complete_answer(self) -> None:
        narrator = PausedStreamingNarrator()
        client, session_id = self._create(narrator)
        with client.websocket_connect(f"/ws/{session_id}") as websocket:
            self.assertEqual(websocket.receive_json()["type"], "session_state")
            websocket.send_json(
                self._event(session_id, "context_update", self._location_payload())
            )
            self.assertEqual(websocket.receive_json()["type"], "session_state")
            websocket.send_json(
                self._event(
                    session_id,
                    "user_message",
                    {"text": "给我一条九十分钟老汉口路线"},
                    seq=2,
                )
            )
            self.assertEqual(websocket.receive_json()["type"], "assistant_started")
            self.assertTrue(narrator.first_delta_sent.wait(timeout=1.0))

            during = client.get(f"/api/sessions/{session_id}").json()["session"]
            self.assertEqual(during["state"], "SPEAKING")
            self.assertIsNone(during["pending_action"])
            self.assertIsNone(during["last_plan"])

            narrator.release.set()
            events = []
            while True:
                event = websocket.receive_json()
                events.append(event)
                if event["type"] == "session_state":
                    break
            message = next(item for item in events if item["type"] == "assistant_message")
            self.assertTrue(message["payload"]["text"].startswith("第一段第二段"))
            self.assertEqual(message["payload"]["generation"]["usage"]["total_tokens"], 29)
            self.assertEqual(message["payload"]["generation"]["finish_reason"], "stop")
            self.assertTrue(any(item["type"] == "plan_candidate" for item in events))
            self.assertTrue(any(item["type"] == "action_proposal" for item in events))
            completed = next(item for item in events if item["type"] == "assistant_completed")
            self.assertEqual(completed["payload"]["text_length"], len(message["payload"]["text"]))
            sequences = [item["seq"] for item in events]
            self.assertEqual(sequences, sorted(sequences))
        self.assertEqual(client.get("/health").json()["active_generations"], 0)

        ledger_raw = Path(
            self.temp.name,
            "ledgers",
            f"{session_id}.jsonl",
        ).read_text(encoding="utf-8")
        self.assertNotIn("第一段第二段", ledger_raw)
        self.assertNotIn("给我一条九十分钟老汉口路线", ledger_raw)
        records = client.get(f"/api/sessions/{session_id}/ledger").json()["events"]
        previous = "GENESIS"
        for record in records:
            self.assertEqual(record["previous_hash"], previous)
            previous = record["hash"]

    def test_thinking_snapshot_restores_as_interrupted_without_raw_input(self) -> None:
        ledger_dir = Path(self.temp.name) / "thinking-ledgers"
        state_dir = Path(self.temp.name) / "thinking-sessions"
        app = create_app(
            ledger_dir=ledger_dir,
            state_dir=state_dir,
            narrator=StubbornSlowNarrator(),
        )
        manager = app.state.manager
        session = manager.create()
        event = self._event(
            session.session_id,
            "user_message",
            {"text": "这是一段只存在于本次生成中的原始输入"},
        )
        context = session.begin_stream_user_message(ClientEvent.model_validate(event))
        self.assertTrue(context.generation_id.startswith("gen-"))
        snapshot_raw = Path(
            state_dir,
            f"{session.session_id}.json",
        ).read_text(encoding="utf-8")
        self.assertIn('"state": "THINKING"', snapshot_raw)
        self.assertNotIn("这是一段只存在于本次生成中的原始输入", snapshot_raw)

        restored_app = create_app(
            ledger_dir=ledger_dir,
            state_dir=state_dir,
            narrator=DeterministicNarrator(),
        )
        restored_client = TestClient(restored_app)
        self.clients.append(restored_client)
        restored = restored_client.get(
            f"/api/sessions/{session.session_id}"
        ).json()["session"]
        self.assertEqual(restored["state"], "INTERRUPTED")
        self.assertIsNone(restored["pending_action"])
        self.assertIsNone(restored["last_plan"])
        self.assertIn("任务进行中重启", restored["restored_notice"])

    def test_websocket_disconnect_aborts_active_generation(self) -> None:
        narrator = StubbornSlowNarrator()
        client, session_id = self._create(narrator)
        with client.websocket_connect(f"/ws/{session_id}") as websocket:
            self.assertEqual(websocket.receive_json()["type"], "session_state")
            websocket.send_json(
                self._event(
                    session_id,
                    "user_message",
                    {"text": "介绍一下数命SPU社区"},
                )
            )
            self.assertEqual(websocket.receive_json()["type"], "assistant_started")
            self.assertTrue(narrator.first_chunk_emitted.wait(timeout=1.0))

        self.assertTrue(narrator.cancelled.wait(timeout=1.0))
        time.sleep(0.1)
        session = client.get(f"/api/sessions/{session_id}").json()["session"]
        self.assertEqual(session["state"], "INTERRUPTED")
        self.assertIsNone(session["pending_action"])
        self.assertIsNone(session["last_plan"])
        self.assertEqual(client.get("/health").json()["active_generations"], 0)

    def test_sync_output_guard_blocks_false_action_claim(self) -> None:
        client, session_id = self._create(UnsafeActionClaimNarrator())
        response = client.post(
            f"/api/sessions/{session_id}/events",
            json=self._event(
                session_id,
                "user_message",
                {"text": "帮我准备打车"},
            ),
        )
        self.assertEqual(response.status_code, 200, response.text)
        message = next(
            event
            for event in response.json()["events"]
            if event["type"] == "assistant_message"
        )
        self.assertNotIn("下单成功", message["payload"]["text"])
        self.assertTrue(message["payload"]["generation"]["degraded"])
        self.assertEqual(
            message["payload"]["generation"]["error_code"],
            "ACTION_CLAIM_REWRITTEN",
        )

    def test_stream_output_guard_blocks_split_false_action_claim(self) -> None:
        client, session_id = self._create(UnsafeActionClaimNarrator())
        with client.websocket_connect(f"/ws/{session_id}") as websocket:
            self.assertEqual(websocket.receive_json()["type"], "session_state")
            websocket.send_json(
                self._event(
                    session_id,
                    "user_message",
                    {"text": "帮我准备打车"},
                )
            )
            events = []
            while True:
                event = websocket.receive_json()
                events.append(event)
                if event["type"] == "session_state":
                    break
            self.assertFalse(
                any(event["type"] == "assistant_delta" for event in events)
            )
            message = next(
                event
                for event in events
                if event["type"] == "assistant_message"
            )
            self.assertNotIn("下单成功", message["payload"]["text"])
            self.assertTrue(message["payload"]["generation"]["degraded"])
            self.assertEqual(
                message["payload"]["generation"]["error_code"],
                "ACTION_CLAIM_BLOCKED",
            )

    def test_stream_output_guard_allows_negated_completion_claim(self) -> None:
        narrator = SafeNegationNarrator()
        client, session_id = self._create(narrator)
        with client.websocket_connect(f"/ws/{session_id}") as websocket:
            self.assertEqual(websocket.receive_json()["type"], "session_state")
            websocket.send_json(
                self._event(
                    session_id,
                    "user_message",
                    {"text": "你能直接替我下单吗？"},
                )
            )
            events = []
            while True:
                event = websocket.receive_json()
                events.append(event)
                if event["type"] == "session_state":
                    break
            message = next(
                event
                for event in events
                if event["type"] == "assistant_message"
            )
            self.assertEqual(message["payload"]["text"], narrator.text)
            self.assertFalse(message["payload"]["generation"]["degraded"])
            self.assertGreater(
                sum(1 for event in events if event["type"] == "assistant_delta"),
                0,
            )
            self.assertLessEqual(
                sum(1 for event in events if event["type"] == "assistant_delta"),
                4,
            )
    def test_provider_stream_failure_uses_visible_fallback(self) -> None:
        narrator = ExplodingStreamingNarrator()
        client, session_id = self._create(narrator)
        with client.websocket_connect(f"/ws/{session_id}") as websocket:
            self.assertEqual(websocket.receive_json()["type"], "session_state")
            websocket.send_json(
                self._event(
                    session_id,
                    "user_message",
                    {"text": "介绍一下数命SPU社区"},
                    seq=1,
                )
            )
            events = []
            while True:
                event = websocket.receive_json()
                events.append(event)
                if event["type"] == "session_state":
                    break
            message = next(item for item in events if item["type"] == "assistant_message")
            self.assertTrue(message["payload"]["generation"]["degraded"])
            self.assertEqual(
                message["payload"]["generation"]["error_code"],
                "GENERATION_RUNTIMEERROR",
            )
            self.assertIn("数命社区", message["payload"]["text"])


class OutputGuardTests(unittest.TestCase):
    def test_positive_action_claim_is_blocked(self) -> None:
        self.assertEqual(
            find_unsafe_action_claims("已经下单成功，也已付款。"),
            ["已经下单", "下单成功", "已付款"],
        )

    def test_negated_action_claim_is_safe(self) -> None:
        self.assertEqual(
            find_unsafe_action_claims("我不能声称已经下单成功，也不会说已付款。"),
            [],
        )

    def test_action_claim_only_rewrites_offending_sentence(self) -> None:
        result = sanitize_unsafe_action_claims(
            "先去江汉关看看。已经下单成功。晚上可以去江滩散步。"
        )
        self.assertTrue(result.rewritten)
        self.assertIn("先去江汉关看看。", result.text)
        self.assertIn("晚上可以去江滩散步。", result.text)
        self.assertNotIn("已经下单成功", result.text)
        self.assertEqual(result.claims, ("已经下单", "下单成功"))

    def test_blocks_affirmative_english_action_claims(self) -> None:
        result = sanitize_unsafe_action_claims(
            "Your payment completed successfully. The order has been placed."
        )
        self.assertTrue(result.rewritten)
        self.assertNotIn("payment completed", result.text.casefold())
        self.assertNotIn("order has been placed", result.text.casefold())

    def test_softens_unverified_realtime_and_ui_claims(self) -> None:
        result = sanitize_unverified_realtime_claims(
            "这个点开门的店不多。"
            "我把步行十分钟内的搜索入口按距离放到屏幕上了。"
        )
        self.assertTrue(result.rewritten)
        self.assertNotIn("开门的店不多", result.text)
        self.assertNotIn("放到屏幕上", result.text)
        self.assertIn("找不到就不硬编", result.text)
        safe = sanitize_unverified_realtime_claims(
            "这家已知门店当前关闭，来源显示它今天停业。"
        )
        self.assertFalse(safe.rewritten)
        self.assertEqual(
            safe.text,
            "这家已知门店当前关闭，来源显示它今天停业。",
        )

    def test_counts_only_unverified_transit_without_route_result(self) -> None:
        text = (
            "住地铁2号线沿线最省事，"
            "东湖、省博、黄鹤楼都能顺着走。"
        )
        blocked = sanitize_unverified_reception_claims(text)
        self.assertTrue(blocked.rewritten)
        self.assertNotIn("2号线", blocked.text)
        allowed = sanitize_unverified_reception_claims(
            text,
            allow_transit_claims=True,
        )
        self.assertFalse(allowed.rewritten)
        self.assertEqual(allowed.text, text)
        direct = sanitize_unverified_transit_claims(
            "Plan around Metro Line 2; all attractions are on the same line."
        )
        self.assertTrue(direct.rewritten)
        self.assertNotIn("same line", direct.text.casefold())


class DeepSeekNarratorTests(unittest.TestCase):
    def test_request_shape_and_content(self) -> None:
        captured = {}

        def handler(request: httpx.Request) -> httpx.Response:
            captured["url"] = str(request.url)
            captured["authorization"] = request.headers.get("Authorization")
            captured["body"] = __import__("json").loads(request.content)
            return httpx.Response(
                200,
                json={
                    "choices": [
                        {"message": {"content": "这是经过约束的实时模型回答。"}}
                    ],
                    "usage": {"total_tokens": 42},
                },
            )

        narrator = DeepSeekNarrator(
            api_key="test-only-key",
            transport=httpx.MockTransport(handler),
        )
        result = narrator.compose(
            intent="wuhan",
            user_text="介绍一下武汉",
            cards=[],
            fallback_text="fallback",
            plan=None,
            location={
                "latitude": 30.5928,
                "longitude": 114.3055,
                "accuracy_m": 18,
                "captured_at": "2026-11-23T18:00:00+00:00",
                "source": "gps",
                "is_mock": False,
                "freshness": "FRESH",
                "display_address": "中国 · 湖北省 · 武汉市 · 江岸区 · 测试地点",
                "address_source": "HarmonyOS Geocoder",
                "address_level": "place",
            },
        )
        self.assertEqual(result.text, "这是经过约束的实时模型回答。")
        self.assertFalse(result.degraded)
        self.assertEqual(result.provider, "deepseek-flash")
        self.assertEqual(captured["url"], DeepSeekNarrator.endpoint)
        self.assertEqual(captured["authorization"], "Bearer test-only-key")
        self.assertEqual(captured["body"]["model"], "deepseek-flash")
        self.assertEqual(captured["body"]["thinking"], {"type": "disabled"})
        self.assertFalse(captured["body"]["stream"])
        self.assertEqual(captured["body"]["max_tokens"], 1200)
        system_prompt = captured["body"]["messages"][0]["content"]
        self.assertNotIn("260", system_prompt)
        self.assertIn("工作方式：", system_prompt)
        self.assertIn("资料与事实：", system_prompt)
        self.assertIn("动作边界：", system_prompt)
        self.assertIn("位置前提：", system_prompt)
        self.assertIn("临时假设", system_prompt)
        self.assertIn("不得因定位不同而拒绝或停止", system_prompt)
        self.assertIn("表达：", system_prompt)
        self.assertIn("简短分点", system_prompt)
        self.assertIn("先说结果或下一步", system_prompt)
        self.assertIn("当前时间只能说明时段", system_prompt)
        self.assertIn("只有本轮确实包含交付卡", system_prompt)
        self.assertIn("不得断言某条地铁线最方便", system_prompt)
        self.assertIn("表达示例", system_prompt)
        self.assertIn("明早到武汉，带爸妈", system_prompt)
        self.assertLess(len(system_prompt), 2600)
        self.assertNotIn(
            "只根据消息中提供的",
            captured["body"]["messages"][0]["content"],
        )
        self.assertNotIn("latitude", captured["body"]["messages"][1]["content"])
        self.assertNotIn("longitude", captured["body"]["messages"][1]["content"])
        current_payload = __import__("json").loads(
            captured["body"]["messages"][1]["content"]
        )
        self.assertEqual(
            current_payload["location"]["display_address"],
            "中国 · 湖北省 · 武汉市 · 江岸区 · 测试地点",
        )
        self.assertEqual(
            current_payload["location"]["address_source"],
            "HarmonyOS Geocoder",
        )
        self.assertEqual(
            current_payload["location"]["address_level"],
            "place",
        )

    def test_provider_failure_falls_back_without_hiding_it(self) -> None:
        def handler(request: httpx.Request) -> httpx.Response:
            return httpx.Response(503, text="unavailable")

        narrator = DeepSeekNarrator(
            api_key="test-only-key",
            transport=httpx.MockTransport(handler),
        )
        result = narrator.compose(
            intent="community",
            user_text="社区是什么",
            cards=[],
            fallback_text="确定性兜底回答",
            plan=None,
            location=None,
        )
        self.assertEqual(result.text, "确定性兜底回答")
        self.assertTrue(result.degraded)
        self.assertEqual(result.error_code, "HTTP_503")

    def test_history_and_session_context_are_in_request(self) -> None:
        captured = {}

        def handler(request: httpx.Request) -> httpx.Response:
            captured["body"] = __import__("json").loads(request.content)
            return httpx.Response(
                200,
                json={
                    "choices": [
                        {
                            "message": {"content": "第二个停靠点是江汉关。"},
                            "finish_reason": "stop",
                        }
                    ],
                    "usage": {"total_tokens": 42},
                },
            )

        narrator = DeepSeekNarrator(
            api_key="test-only-key",
            transport=httpx.MockTransport(handler),
        )
        result = narrator.compose(
            intent="plan_followup",
            user_text="那第二个停靠点是什么？",
            cards=[],
            fallback_text="fallback",
            plan=None,
            location=None,
            history=[
                {"role": "user", "text": "规划一条老汉口路线"},
                {"role": "assistant", "text": "第一站是江汉关"},
            ],
            session_context={
                "last_plan": {"stops": [{"name": "江汉关"}]},
                "pending_action": {"action": "OPEN_MAP_DESTINATION"},
            },
        )
        self.assertEqual(result.text, "第二个停靠点是江汉关。")
        messages = captured["body"]["messages"]
        self.assertEqual(
            [message["role"] for message in messages],
            ["system", "user", "assistant", "user"],
        )
        self.assertEqual(messages[1]["content"], "规划一条老汉口路线")
        self.assertEqual(messages[2]["content"], "第一站是江汉关")
        current_payload = __import__("json").loads(messages[3]["content"])
        self.assertEqual(
            current_payload["session_context"]["pending_action"]["action"],
            "OPEN_MAP_DESTINATION",
        )

    def test_english_session_context_requires_english_only(self) -> None:
        narrator = DeepSeekNarrator(api_key="test-only-key")
        body = narrator._request_body(
            intent="wuhan",
            user_text="介绍武汉",
            cards=[],
            plan=None,
            location=None,
            history=None,
            session_context={"language_mode": "en"},
            stream=False,
        )
        system_prompt = body["messages"][0]["content"]
        self.assertIn("Language mode: English", system_prompt)
        self.assertIn("English only", system_prompt)
        self.assertNotIn("中文：", system_prompt)


class DeepSeekStreamingNarratorTests(unittest.IsolatedAsyncioTestCase):
    async def test_sse_deltas_usage_and_request_shape(self) -> None:
        captured = {}

        def handler(request: httpx.Request) -> httpx.Response:
            captured["body"] = __import__("json").loads(request.content)
            payload = (
                'data: {"choices":[{"delta":{"content":"武汉"},"finish_reason":null}],'
                '"usage":null}\n\n'
                'data: {"choices":[{"delta":{"content":"欢迎你"},"finish_reason":null}],'
                '"usage":null}\n\n'
                'data: {"choices":[{"delta":{"content":""},"finish_reason":"stop"}],'
                '"usage":{"total_tokens":31}}\n\n'
                "data: [DONE]\n\n"
            )
            return httpx.Response(
                200,
                text=payload,
                headers={"content-type": "text/event-stream"},
            )

        narrator = DeepSeekNarrator(
            api_key="test-only-key",
            transport=httpx.MockTransport(handler),
        )
        deltas = []

        async def collect_delta(value: str) -> None:
            deltas.append(value)

        result = await narrator.compose_stream(
            intent="wuhan",
            user_text="介绍一下武汉",
            cards=[],
            fallback_text="fallback",
            plan=None,
            location={
                "latitude": 30.5928,
                "longitude": 114.3055,
                "accuracy_m": 18,
                "captured_at": "2026-11-23T18:00:00+00:00",
                "source": "gps",
                "is_mock": False,
                "freshness": "FRESH",
            },
            on_delta=collect_delta,
        )
        self.assertEqual(deltas, ["武汉", "欢迎你"])
        self.assertEqual(result.text, "武汉欢迎你")
        self.assertEqual(result.usage, {"total_tokens": 31})
        self.assertEqual(result.finish_reason, "stop")
        self.assertFalse(result.degraded)
        self.assertTrue(captured["body"]["stream"])
        self.assertEqual(captured["body"]["thinking"], {"type": "disabled"})
        self.assertNotIn("latitude", captured["body"]["messages"][1]["content"])
        self.assertNotIn("longitude", captured["body"]["messages"][1]["content"])

    async def test_cancel_closes_async_stream_transport(self) -> None:
        class BlockingStream(httpx.AsyncByteStream):
            def __init__(self) -> None:
                self.closed = asyncio.Event()
                self.first_yielded = asyncio.Event()

            async def __aiter__(self):
                yield (
                    b'data: {"choices":[{"delta":{"content":"first"},'
                    b'"finish_reason":null}],"usage":null}\n\n'
                )
                self.first_yielded.set()
                await asyncio.sleep(30)

            async def aclose(self) -> None:
                self.closed.set()

        stream = BlockingStream()

        async def handler(request: httpx.Request) -> httpx.Response:
            return httpx.Response(
                200,
                stream=stream,
                headers={"content-type": "text/event-stream"},
            )

        narrator = DeepSeekNarrator(
            api_key="test-only-key",
            transport=httpx.MockTransport(handler),
        )
        deltas = []

        async def collect_delta(value: str) -> None:
            deltas.append(value)

        task = asyncio.create_task(
            narrator.compose_stream(
                intent="wuhan",
                user_text="介绍一下武汉",
                cards=[],
                fallback_text="fallback",
                plan=None,
                location=None,
                on_delta=collect_delta,
            )
        )
        await asyncio.wait_for(stream.first_yielded.wait(), timeout=2.0)
        self.assertEqual(deltas, ["first"])
        task.cancel()
        with self.assertRaises(asyncio.CancelledError):
            await task
        await asyncio.wait_for(stream.closed.wait(), timeout=1.0)


if __name__ == "__main__":
    unittest.main()

