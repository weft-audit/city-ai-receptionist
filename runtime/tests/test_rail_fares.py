from __future__ import annotations

import unittest
import urllib.parse
from datetime import datetime
from pathlib import Path
import tempfile
from unittest.mock import patch
from zoneinfo import ZoneInfo

from fastapi.testclient import TestClient

from runtime.saig_host.contracts import utc_now
from runtime.saig_host.narrator import DeterministicNarrator
from runtime.saig_host.rail_fares import (
    RailFareClient,
    parse_rail_time_window,
    resolve_travel_date,
)
from runtime.saig_host.server import create_app


def _train_row() -> str:
    row = [""] * 60
    row[2] = "240000G54700"
    row[3] = "G547"
    row[6] = "VNP"
    row[7] = "AOH"
    row[8] = "06:18"
    row[9] = "12:11"
    row[10] = "05:53"
    row[11] = "Y"
    row[16] = "01"
    row[17] = "13"
    row[23] = "--"
    row[26] = "--"
    row[28] = "--"
    row[29] = "--"
    row[30] = "有"
    row[31] = "有"
    row[32] = "18"
    row[35] = "9MODO"
    return "|".join(row)


class RailFareParsingTests(unittest.TestCase):
    def test_resolves_relative_date_in_shanghai(self) -> None:
        now = datetime(
            2026,
            11,
            25,
            8,
            0,
            tzinfo=ZoneInfo("Asia/Shanghai"),
        )
        self.assertEqual(
            resolve_travel_date("明天下午三点前到", now=now),
            "2026-11-26",
        )
        self.assertEqual(
            resolve_travel_date("后天", now=now),
            "2026-11-27",
        )
        self.assertEqual(
            resolve_travel_date("12月1日", now=now),
            "2026-12-01",
        )

    def test_parses_arrival_before_and_afternoon_departure(self) -> None:
        self.assertEqual(
            parse_rail_time_window("明天下午三点前到上海"),
            ("", "15:00"),
        )
        self.assertEqual(
            parse_rail_time_window("明早出发"),
            ("04:00", ""),
        )

    def test_search_returns_structured_prices(self) -> None:
        station_js = (
            "var station_names = '@bji|北京|BJP|beijing|bj|2|0357|北京|||"
            "@sha|上海|SHH|shanghai|sh|20|0712|上海|||';"
        )
        init_html = "var CLeftTicketUrl = 'leftTicket/queryG';"
        query_payload = {
            "httpstatus": 200,
            "data": {
                "result": [_train_row()],
                "map": {"VNP": "北京南", "AOH": "上海虹桥"},
            },
        }
        price_payload = {
            "status": True,
            "data": {
                "A9": "¥1995.0",
                "M": "¥929.0",
                "O": "¥553.0",
                "OT": ["优选一等座: ¥1277.0"],
            },
        }
        client = RailFareClient(max_trains=1)
        with (
            patch.object(
                client,
                "_get_text",
                side_effect=[station_js, init_html],
            ),
            patch.object(
                client,
                "_get_json",
                side_effect=[query_payload, price_payload],
            ),
        ):
            result = client.search(
                origin="北京",
                destination="上海",
                departure_text="2026-11-26",
            )

        self.assertEqual(result["status"], "PASS")
        self.assertEqual(result["candidate_count"], 1)
        self.assertEqual(result["items"][0]["code"], "G547")
        self.assertEqual(result["items"][0]["lowest_price_cny"], 553.0)
        self.assertEqual(
            result["items"][0]["best_seat"]["remaining"],
            "有",
        )
        self.assertIn("¥553", result["items"][0]["name"])
        source_query = urllib.parse.parse_qs(
            urllib.parse.urlparse(result["source"]).query
        )
        self.assertEqual(source_query["fs"], ["北京,北京"])
        self.assertEqual(source_query["ts"], ["上海,上海"])
        self.assertEqual(source_query["date"], ["2026-11-26"])
        self.assertNotIn("flag", source_query)
        self.assertNotIn("%2C", result["source"])
        self.assertNotIn("leftTicketDTO.from_station", source_query)


class StubRailFareClient:
    def search(
        self,
        *,
        origin: str,
        destination: str,
        departure_text: str,
    ) -> dict:
        del departure_text
        return {
            "kind": "rail_fares",
            "status": "PASS",
            "provider": "12306",
            "origin": origin,
            "destination": destination,
            "departure_date": "2026-11-26",
            "items": [
                {
                    "name": (
                        "G547 06:18→12:11 北京南→上海虹桥 ¥553起"
                    ),
                    "code": "G547",
                    "start_time": "06:18",
                    "arrive_time": "12:11",
                    "duration": "05:53",
                    "best_seat": {
                        "name": "二等座",
                        "price_cny": 553.0,
                        "remaining": "有",
                    },
                }
            ],
            "source": "https://kyfw.12306.cn/otn/leftTicket/init",
            "source_label": "中国铁路12306列车时刻与票价查询页",
            "observed_at": utc_now().isoformat(),
            "truth_boundary": (
                "票价和余票是查询时的动态结果，不保证支付时仍有票；"
                "不登录、不抢票、不代购、不付款。"
            ),
        }


class RailFareHostIntegrationTests(unittest.TestCase):
    def setUp(self) -> None:
        self.temp = tempfile.TemporaryDirectory()
        root = Path(self.temp.name)
        self.client = TestClient(
            create_app(
                ledger_dir=root / "ledgers",
                state_dir=root / "sessions",
                narrator=DeterministicNarrator(),
                rail_fare_client=StubRailFareClient(),
            )
        )

    def tearDown(self) -> None:
        self.client.close()
        self.temp.cleanup()

    def test_rail_ticket_turn_returns_quote_delivery_without_action(self) -> None:
        session_id = self.client.post("/api/sessions").json()["session"][
            "session_id"
        ]
        response = self.client.post(
            f"/api/sessions/{session_id}/events",
            json={
                "type": "user_message",
                "session_id": session_id,
                "seq": 1,
                "occurred_at": utc_now().isoformat(),
                "payload": {
                    "text": "北京明天到上海高铁票，下午三点前到，便宜点"
                },
            },
        )
        self.assertEqual(response.status_code, 200, response.text)
        events = response.json()["events"]
        message = next(
            event["payload"]
            for event in events
            if event["type"] == "assistant_message"
        )
        self.assertEqual(message["task"]["order_type"], "TICKET_RECOMMENDATION")
        self.assertEqual(message["task"]["status"], "COMPLETE")
        self.assertIn("G547", message["text"])
        self.assertIn("¥553", message["text"])
        self.assertIsNotNone(message["delivery"])
        self.assertTrue(
            any(
                source.get("file")
                == "https://kyfw.12306.cn/otn/leftTicket/init"
                for source in message["delivery"]["sources"]
            )
        )
        web_source = next(
            (
                source
                for source in message["delivery"]["sources"]
                if source.get("kind") == "web"
            ),
            None,
        )
        self.assertIsNotNone(web_source)
        self.assertEqual(web_source["site_name"], "中国铁路12306")
        self.assertFalse(
            any(event["type"] == "action_proposal" for event in events)
        )


if __name__ == "__main__":
    unittest.main()

