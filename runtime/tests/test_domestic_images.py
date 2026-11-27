from __future__ import annotations

import unittest

from runtime.saig_host.domestic_images import DomesticImageRetriever


class DomesticImageRetrieverTests(unittest.TestCase):
    def test_parse_filters_foreign_and_low_resolution_results(self) -> None:
        retriever = DomesticImageRetriever()
        payload = {
            "list": [
                {
                    "title": "武汉黄鹤楼",
                    "thumb": "https://p3.ssl.qhimgs1.com/high.jpg",
                    "link": "https://news.cnwest.com/a/1.html",
                    "site": "news.cnwest.com",
                    "width": "1080",
                    "height": "1636",
                },
                {
                    "title": "foreign",
                    "thumb": "https://example.com/foreign.jpg",
                    "link": "https://example.com/page",
                    "site": "example.com",
                    "width": "1200",
                    "height": "800",
                },
                {
                    "title": "too small",
                    "thumb": "https://p0.ssl.qhimgs1.com/small.jpg",
                    "link": "https://www.wuhan.gov.cn/small",
                    "site": "www.wuhan.gov.cn",
                    "width": "320",
                    "height": "200",
                },
            ]
        }
        results = retriever.parse_payload(payload, limit=2)
        self.assertEqual(len(results), 1)
        self.assertEqual(results[0]["source_domain"], "news.cnwest.com")
        media = retriever.parse_payload(payload, limit=1)[0]
        self.assertEqual(media["thumbnail_url"], "https://p3.ssl.qhimgs1.com/high.jpg")

    def test_parse_rejects_domestic_but_irrelevant_title(self) -> None:
        retriever = DomesticImageRetriever()
        payload = {
            "list": [
                {
                    "title": "湖北省博物馆",
                    "thumb": "https://p3.ssl.qhimgs1.com/museum.jpg",
                    "link": "https://www.wuhan.gov.cn/museum",
                    "site": "www.wuhan.gov.cn",
                    "width": "900",
                    "height": "600",
                },
                {
                    "title": "武汉某路口夜景",
                    "thumb": "https://p3.ssl.qhimgs1.com/road.jpg",
                    "link": "https://www.wuhan.gov.cn/road",
                    "site": "www.wuhan.gov.cn",
                    "width": "1200",
                    "height": "800",
                },
            ]
        }
        results = retriever.parse_payload(
            payload,
            limit=1,
            query="武汉 湖北省博物馆 大门",
        )
        self.assertEqual(len(results), 1)
        self.assertEqual(results[0]["title"], "湖北省博物馆")


if __name__ == "__main__":
    unittest.main()
