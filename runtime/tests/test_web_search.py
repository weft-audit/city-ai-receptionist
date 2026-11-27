from __future__ import annotations

import tempfile
import unittest
from datetime import datetime, timezone
from pathlib import Path
from unittest.mock import patch

from fastapi.testclient import TestClient

from runtime.saig_host import web_search as web_search_module
from runtime.saig_host.server import create_app
from runtime.saig_host.web_search import (
    BOCHA_ENDPOINT,
    TAVILY_ENDPOINT,
    WebSearchController,
    WebSearchService,
    WebSearchSource,
    WebSearchTrace,
    extract_readable_page_text,
    should_use_web_search,
    validate_public_https_url,
    web_search_query,
)


class WebSearchServiceTests(unittest.TestCase):
    def setUp(self) -> None:
        # validate_public_https_url performs live DNS. Keep fixture URL tests
        # hermetic on offline, Fake-IP, and DNS-sinkhole review machines.
        self._resolver = patch(
            "runtime.saig_host.web_search.socket.getaddrinfo",
            return_value=[
                (
                    2,
                    1,
                    6,
                    "",
                    ("93.184.216.34", 443),
                )
            ],
        )
        self._resolver.start()

    def tearDown(self) -> None:
        self._resolver.stop()

    def test_bocha_search_reads_two_sanitized_pages(self) -> None:
        def post_json(endpoint, payload, api_key):
            self.assertEqual(endpoint, BOCHA_ENDPOINT)
            self.assertEqual(api_key, "bocha-test-key")
            self.assertEqual(payload["count"], 5)
            return {
                "webPages": {
                    "value": [
                        {
                            "name": "武汉官方消息",
                            "url": "https://example.com/one",
                            "siteName": "示例官网",
                            "snippet": "第一条摘要",
                            "summary": "第一条完整摘要",
                            "datePublished": "2026-11-24",
                        },
                        {
                            "name": "武汉第二条",
                            "url": "https://example.com/two",
                            "siteName": "第二站点",
                            "snippet": "第二条摘要",
                        },
                    ]
                }
            }

        def get_text(url):
            return (
                "text/html",
                "<html><script>do-not-copy</script><body>"
                f"<h1>{url}</h1><p>正文内容足够长，用于验证单页读取。" * 10
                + "</p></body></html>",
            )

        service = WebSearchService(
            provider="bocha",
            api_key="bocha-test-key",
            post_json=post_json,
            get_text=get_text,
        )
        trace = service.search("武汉最新消息")
        self.assertEqual(trace.status, "PASS")
        self.assertEqual(len(trace.sources), 2)
        self.assertEqual(trace.pages_read, 2)
        self.assertIn("正文内容", trace.sources[0].page_excerpt)
        self.assertNotIn("do-not-copy", trace.sources[0].page_excerpt)

    def test_tavily_maps_title_content_and_published_date(self) -> None:
        def post_json(endpoint, payload, api_key):
            self.assertEqual(endpoint, TAVILY_ENDPOINT)
            self.assertEqual(api_key, "tavily-test-key")
            self.assertEqual(payload["max_results"], 5)
            return {
                "results": [
                    {
                        "title": "Tavily Result",
                        "url": "https://example.org/news",
                        "content": "result content",
                        "published_date": "2026-11-24",
                    }
                ]
            }

        service = WebSearchService(
            provider="tavily",
            api_key="tavily-test-key",
            post_json=post_json,
            get_text=lambda _url: ("text/html", "<p>" + "正文" * 80 + "</p>"),
        )
        trace = service.search("latest news", read_pages=1)
        self.assertEqual(trace.status, "PASS")
        source = trace.sources[0]
        self.assertEqual(source.title, "Tavily Result")
        self.assertEqual(source.site_name, "example.org")
        self.assertEqual(source.published_at, "2026-11-24")
        self.assertEqual(trace.pages_read, 1)

    def test_bing_rss_is_keyless_and_reads_public_page(self) -> None:
        feed = b"""<?xml version="1.0" encoding="utf-8"?>
        <rss><channel><item>
          <title>Bing result</title>
          <link>https://example.com/bing</link>
          <description>Bing summary</description>
          <pubDate>Tue, 24 Nov 2026 10:00:00 GMT</pubDate>
        </item></channel></rss>"""
        service = WebSearchService(
            provider="bing",
            api_key="",
            enabled=True,
            get_feed=lambda _url: feed,
            get_text=lambda _url: (
                "text/html",
                "<p>" + "Bing page body " * 20 + "</p>",
            ),
        )
        trace = service.search("latest hotel", read_pages=1)
        self.assertEqual(trace.status, "PASS")
        self.assertEqual(trace.provider, "bing")
        self.assertEqual(trace.sources[0].title, "Bing result")
        self.assertEqual(trace.sources[0].site_name, "example.com")
        self.assertEqual(trace.pages_read, 1)

    def test_private_and_non_https_urls_are_rejected(self) -> None:
        for url in (
            "http://example.com",
            "https://127.0.0.1/a",
            "https://10.0.0.8/a",
            "https://localhost/a",
            "https://printer.local/a",
        ):
            with self.subTest(url=url):
                with self.assertRaises(ValueError):
                    validate_public_https_url(url)

    def test_dns_is_resolved_once_and_connection_is_pinned(self) -> None:
        class FakeResponse:
            status = 200

            @staticmethod
            def getheaders():
                return [("Content-Type", "text/plain")]

            @staticmethod
            def read(_limit):
                return b"ok"

        class FakeConnection:
            def __init__(self):
                self.closed = False

            @staticmethod
            def request(method, target, body=None, headers=None):
                self = FakeConnection.current
                self.request_args = (method, target, body, headers)

            @staticmethod
            def getresponse():
                return FakeResponse()

            def close(self):
                self.closed = True

        fake_connection = FakeConnection()
        FakeConnection.current = fake_connection
        with patch(
            "runtime.saig_host.web_search.socket.getaddrinfo",
            return_value=[
                (2, 1, 6, "", ("93.184.216.34", 443)),
            ],
        ) as resolver:
            with patch.object(
                web_search_module,
                "_PinnedHTTPSConnection",
                return_value=fake_connection,
            ) as connection_factory:
                status, _headers, body, final_url = (
                    web_search_module._pinned_https_request(
                        "GET",
                        "https://example.com/page",
                        headers={"User-Agent": "test"},
                        body=None,
                        timeout=1,
                        max_bytes=10,
                        too_large_code="TOO_LARGE",
                    )
                )
        self.assertEqual(resolver.call_count, 1)
        connection_factory.assert_called_once_with(
            "example.com",
            443,
            "93.184.216.34",
            timeout=1,
        )
        self.assertEqual(status, 200)
        self.assertEqual(body, b"ok")
        self.assertEqual(final_url, "https://example.com/page")
        self.assertTrue(fake_connection.closed)

    def test_pinned_connection_uses_domain_for_tls_verification(self) -> None:
        class FakeSocket:
            def __init__(self):
                self.closed = False

            def close(self):
                self.closed = True

        class FakeContext:
            def __init__(self):
                self.server_hostname = ""

            def wrap_socket(self, sock, *, server_hostname):
                self.server_hostname = server_hostname
                return sock

        sock = FakeSocket()
        context = FakeContext()
        with patch(
            "runtime.saig_host.web_search.ssl.create_default_context",
            return_value=context,
        ):
            with patch(
                "runtime.saig_host.web_search.socket.create_connection",
                return_value=sock,
            ) as connect:
                connection = web_search_module._PinnedHTTPSConnection(
                    "example.com",
                    443,
                    "93.184.216.34",
                    timeout=2,
                )
                connection.connect()
                connection.close()
        connect.assert_called_once_with(
            ("93.184.216.34", 443),
            2,
            None,
        )
        self.assertEqual(context.server_hostname, "example.com")
        self.assertTrue(sock.closed)

    def test_search_trigger_is_narrow(self) -> None:
        self.assertTrue(
            should_use_web_search("武汉今天有什么新闻", "general", 0)
        )
        self.assertTrue(
            should_use_web_search("查一下官网最新公告", "wuhan", 2)
        )
        self.assertFalse(
            should_use_web_search("武汉今天天气怎么样", "weather", 0)
        )
        self.assertFalse(
            should_use_web_search("为什么武汉叫江城", "wuhan", 1)
        )
        self.assertFalse(
            should_use_web_search(
                "我刚到武汉，只有一个下午。别只带我看网红打卡点，"
                "我想先知道这座城为什么会长成现在这样。",
                "wuhan",
                2,
            )
        )
        self.assertTrue(
            should_use_web_search("武汉最近有什么新活动", "wuhan", 0)
        )
        self.assertFalse(
            should_use_web_search("票价是什么意思", "general", 0)
        )
        for text in (
            "这个商品 SPU 怎么设置",
            "这个商品怎么设置",
            "这个怎么设置",
            "帮我叫车去黄鹤楼",
            "SAIG呢？",
        ):
            with self.subTest(text=text):
                self.assertFalse(
                    should_use_web_search(text, "general", 0)
                )
        self.assertTrue(
            should_use_web_search("黄鹤楼今天票价多少", "wuhan", 1)
        )
        query = web_search_query(
            "客户说明天下午三点到上海开会，看看高铁和飞机，先别买。",
            "tickets",
        )
        self.assertIn("高铁", query)
        self.assertIn("飞机", query)
        self.assertIn("12306", query)

    def test_html_parser_drops_scripts_navigation_and_controls(self) -> None:
        text = extract_readable_page_text(
            "<html><style>bad</style><nav>menu</nav><main>"
            "<h1>标题</h1><p>正文\u0000内容</p><script>alert(1)</script>"
            "</main></html>"
        )
        self.assertIn("标题", text)
        self.assertIn("正文", text)
        self.assertNotIn("bad", text)
        self.assertNotIn("menu", text)
        self.assertNotIn("alert", text)
        self.assertNotIn("\u0000", text)


class StubSearchController(WebSearchController):
    def __init__(self) -> None:
        super().__init__(provider="bocha", api_key="", enabled=False)
        self.last_query = ""
        self.last_trace = None

    def status(self):
        return {
            "enabled": self._enabled,
            "provider": self._provider,
            "configured": bool(self._api_key),
            "status": (
                "DISABLED"
                if not self._enabled
                else ("READY" if self._api_key else "KEY_MISSING")
            ),
            "persisted": False,
            "last_test": None,
        }

    def test(self, provider: str, api_key: str):
        return {
            "ok": True,
            "provider": provider,
            "code": "SEARCH_AND_READ_PASS",
            "latency_ms": 10,
            "result_count": 1,
            "first_title": "测试结果",
            "first_url": "https://example.com/test",
        }

    def configure(self, *, provider: str, api_key: str, enabled: bool = True):
        self._provider = provider
        self._api_key = api_key
        self._enabled = enabled
        return self.status()

    def set_enabled(self, enabled: bool):
        self._enabled = enabled
        return self.status()

    def search(self, query: str) -> WebSearchTrace:
        self.last_query = query
        if not self._enabled or not self._api_key:
            self.last_trace = WebSearchTrace(
                status="DISABLED",
                reason_code="SEARCH_DISABLED",
                query=query,
                provider=self._provider,
            )
            return self.last_trace
        self.last_trace = WebSearchTrace(
            status="PASS",
            reason_code="SEARCH_AND_READ_PASS",
            query=query,
            provider="bocha",
            sources=[
                WebSearchSource(
                    title="武汉最新政策",
                    url="https://example.com/policy",
                    site_name="示例官网",
                    snippet="政策摘要",
                    summary="政策完整摘要",
                    published_at="2026-11-24",
                    accessed_at="2026-11-24T12:00:00+00:00",
                    page_excerpt="网页正文政策信息。",
                )
            ],
            pages_read=1,
            elapsed_ms=120,
        )
        return self.last_trace


class WebSearchHostIntegrationTests(unittest.TestCase):
    def setUp(self) -> None:
        self.temp = tempfile.TemporaryDirectory()
        root = Path(self.temp.name)
        self.controller = StubSearchController()
        self.client = TestClient(
            create_app(
                ledger_dir=root / "logs",
                state_dir=root / "sessions",
                web_search_controller=self.controller,
                rail_fares_enabled=False,
            )
        )

    def tearDown(self) -> None:
        self.client.close()
        self.temp.cleanup()

    def test_status_endpoint_and_web_source_delivery(self) -> None:
        status = self.client.get("/api/web-search")
        self.assertEqual(status.status_code, 200)
        self.assertEqual(status.json()["status"], "DISABLED")

        tested = self.client.post(
            "/api/web-search/test",
            json={
                "provider": "tavily",
                "api_key": "tavily-test-key-1234",
            },
        )
        self.assertEqual(tested.status_code, 200)
        self.assertTrue(tested.json()["ok"])
        configured = self.client.post(
            "/api/web-search/configure",
            json={
                "provider": "tavily",
                "api_key": "tavily-test-key-1234",
                "enabled": True,
            },
        )
        self.assertEqual(configured.status_code, 200)
        self.assertEqual(configured.json()["status"], "READY")
        disabled = self.client.post("/api/web-search/disable")
        self.assertEqual(disabled.status_code, 200)
        self.assertFalse(disabled.json()["enabled"])
        bing_configured = self.client.post(
            "/api/web-search/configure",
            json={
                "provider": "bing",
                "api_key": "",
                "enabled": True,
            },
        )
        self.assertEqual(bing_configured.status_code, 200)
        self.assertEqual(bing_configured.json()["provider"], "bing")

        session_id = self.client.post("/api/sessions").json()["session"][
            "session_id"
        ]

        self.controller.configure(
            provider="bocha",
            api_key="bocha-test-key-1234",
            enabled=True,
        )
        response = self.client.post(
            f"/api/sessions/{session_id}/events",
            json={
                "type": "user_message",
                "session_id": session_id,
                "seq": 1,
                "occurred_at": datetime.now(timezone.utc).isoformat(),
                "payload": {"text": "搜索武汉最新政策"},
            },
        )
        self.assertEqual(response.status_code, 200)
        events = response.json()["events"]
        message = next(
            event["payload"]
            for event in events
            if event["type"] == "assistant_message"
        )
        self.assertTrue(
            any(
                source.get("file") == "https://example.com/policy"
                for source in message["delivery"]["sources"]
            )
        )
        self.assertIn("联网", message["text"])

    def test_hotel_and_ticket_requests_are_recommendation_only(self) -> None:
        cases = (
            (
                "帮我找汉口附近明天住的宾馆",
                "HOTEL_RECOMMENDATION",
                "酒店 宾馆 住宿 推荐",
            ),
            (
                "武汉明天到北京高铁票有哪些",
                "TICKET_RECOMMENDATION",
                "火车票 高铁票 动车票 车次",
            ),
            (
                "武汉明天到上海飞机票",
                "TICKET_RECOMMENDATION",
                "飞机票 航班 时刻 价格 官方",
            ),
        )
        self.controller.configure(
            provider="bocha",
            api_key="bocha-test-key-1234",
            enabled=True,
        )
        for index, (text, order_type, query_fragment) in enumerate(
            cases,
            start=1,
        ):
            session_id = self.client.post("/api/sessions").json()["session"][
                "session_id"
            ]
            response = self.client.post(
                f"/api/sessions/{session_id}/events",
                json={
                    "type": "user_message",
                    "session_id": session_id,
                    "seq": index,
                    "occurred_at": datetime.now(timezone.utc).isoformat(),
                    "payload": {"text": text},
                },
            )
            self.assertEqual(response.status_code, 200)
            events = response.json()["events"]
            message = next(
                event["payload"]
                for event in events
                if event["type"] == "assistant_message"
            )
            self.assertEqual(message["task"]["order_type"], order_type)
            self.assertIn(query_fragment, self.controller.last_query)
            self.assertTrue(
                any(
                    source.get("kind") == "web"
                    for source in message["delivery"]["sources"]
                )
            )
            self.assertIn(
                "不连接库存、不代订、不付款",
                message["delivery"]["truth_boundary"],
            )
            self.assertFalse(
                any(event["type"] == "action_proposal" for event in events)
            )

    def test_travel_without_search_has_no_local_sources_or_actions(self) -> None:
        session_id = self.client.post("/api/sessions").json()["session"][
            "session_id"
        ]
        response = self.client.post(
            f"/api/sessions/{session_id}/events",
            json={
                "type": "user_message",
                "session_id": session_id,
                "seq": 1,
                "occurred_at": datetime.now(timezone.utc).isoformat(),
                "payload": {"text": "帮我找汉口附近的宾馆"},
            },
        )
        self.assertEqual(response.status_code, 200)
        events = response.json()["events"]
        message = next(
            event["payload"]
            for event in events
            if event["type"] == "assistant_message"
        )
        self.assertEqual(
            message["task"]["order_type"],
            "HOTEL_RECOMMENDATION",
        )
        self.assertEqual(message["task"]["status"], "NEEDS_EVIDENCE")
        self.assertIsNone(message["delivery"])
        self.assertEqual(message["media"], [])
        self.assertIn("没有拿到可核验的实时报价", message["text"])
        self.assertFalse(
            any(event["type"] == "action_proposal" for event in events)
        )

    def test_fresh_news_without_search_does_not_fall_back_to_local_guide(
        self,
    ) -> None:
        session_id = self.client.post("/api/sessions").json()["session"][
            "session_id"
        ]
        response = self.client.post(
            f"/api/sessions/{session_id}/events",
            json={
                "type": "user_message",
                "session_id": session_id,
                "seq": 1,
                "occurred_at": datetime.now(timezone.utc).isoformat(),
                "payload": {"text": "武汉今天有什么新闻"},
            },
        )
        self.assertEqual(response.status_code, 200)
        events = response.json()["events"]
        message = next(
            event["payload"]
            for event in events
            if event["type"] == "assistant_message"
        )
        self.assertEqual(message["task"]["status"], "NEEDS_EVIDENCE")
        self.assertIsNone(message["delivery"])
        self.assertEqual(message["media"], [])
        self.assertIn("联网搜索当前是关闭状态", message["text"])
        self.assertFalse(
            any(event["type"] == "action_proposal" for event in events)
        )

    def test_fresh_news_with_search_uses_web_sources_only(self) -> None:
        self.controller.configure(
            provider="bocha",
            api_key="bocha-test-key-1234",
            enabled=True,
        )
        session_id = self.client.post("/api/sessions").json()["session"][
            "session_id"
        ]
        response = self.client.post(
            f"/api/sessions/{session_id}/events",
            json={
                "type": "user_message",
                "session_id": session_id,
                "seq": 1,
                "occurred_at": datetime.now(timezone.utc).isoformat(),
                "payload": {"text": "武汉今天有什么新闻"},
            },
        )
        self.assertEqual(response.status_code, 200)
        events = response.json()["events"]
        message = next(
            event["payload"]
            for event in events
            if event["type"] == "assistant_message"
        )
        self.assertEqual(len(message["delivery"]["sources"]), 1)
        self.assertEqual(
            message["delivery"]["sources"][0]["kind"],
            "web",
        )
        self.assertEqual(message["delivery"]["title"], "联网检索交付")
        self.assertEqual(
            message["audit"]["sources_count"],
            len(message["delivery"]["sources"]),
        )
        self.assertEqual(message["media"], [])


if __name__ == "__main__":
    unittest.main()
