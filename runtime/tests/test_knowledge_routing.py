from __future__ import annotations

import tempfile
import unittest
from pathlib import Path

from runtime.saig_host.narrator import DeterministicNarrator
from runtime.saig_host.server import create_app


ROUTING_CASES = (
    ("ticket", "北京买到上海的票，哪个票价最便宜？", False),
    ("weather", "武汉今天天气怎么样？", False),
    ("hotel", "帮我找汉口附近明天住的宾馆", False),
    ("action", "帮我叫车去黄鹤楼", False),
    ("flight", "查一下武汉到上海的航班", False),
    ("time", "现在几点？", False),
    ("hotel_order", "帮我订一个酒店房间", False),
    ("navigation", "导航到东湖", False),
    ("map", "帮我打开高德地图", False),
    ("generic_city", "我们公司是武汉的", False),
    ("friend", "我朋友在武汉上班", False),
    ("phone", "我想给武汉朋友打电话", False),
    ("generic_spu", "这个商品 SPU 怎么设置", False),
    ("video", "视频为什么加载慢", False),
    ("generic_contest", "这个比赛怎么报名", False),
    ("english_incidental", "My colleague is from Wuhan", False),
    ("short_number", "1", False),
    ("incomplete", "假设说我要在。", False),
    ("bare_wuhan", "武汉", False),
    ("bare_spu", "SPU", False),
    ("bare_saig", "SAIG", False),
    ("wuhan_city", "武汉为什么叫江城？", True),
    ("yellow_crane", "黄鹤楼和蛇山怎么讲？", True),
    ("east_lake", "东湖适合亲子骑行吗？", True),
    ("museum", "湖北省博物馆不能错过什么？", True),
    ("community", "智民里是不是普通孵化器？", True),
    ("workshop", "AI工坊怎么接真实订单？", True),
    ("spu_case", "一个人加 AI 为什么能成为生产单元？", True),
    (
        "selection",
        "SAIG 的108席位和15个线下名额是什么关系？",
        True,
    ),
    (
        "submission",
        "SAIG 报名和视频提交有什么要求？",
        True,
    ),
)


class KnowledgeRoutingTests(unittest.TestCase):
    def setUp(self) -> None:
        self.temp = tempfile.TemporaryDirectory()
        app = create_app(
            ledger_dir=Path(self.temp.name) / "ledgers",
            state_dir=Path(self.temp.name) / "sessions",
            narrator=DeterministicNarrator(),
        )
        self.manager = app.state.manager

    def tearDown(self) -> None:
        self.temp.cleanup()

    def test_thirty_case_low_relevance_routing_matrix(self) -> None:
        self.assertEqual(len(ROUTING_CASES), 30)
        failures: list[str] = []
        for name, text, expected in ROUTING_CASES:
            session = self.manager.create()
            intent = session._classify_intent(text)
            hits = session._knowledge_hits_for_turn(text, intent)
            actual = bool(hits)
            if actual != expected:
                failures.append(
                    f"{name}: expected={expected} actual={actual} "
                    f"intent={intent} "
                    f"hits={[hit.card.get('id') for hit in hits]}"
                )
        self.assertEqual(failures, [])

    def test_action_and_bare_domain_terms_never_hit_knowledge(self) -> None:
        for text in ("帮我叫车去黄鹤楼", "SPU", "SAIG", "武汉"):
            with self.subTest(text=text):
                session = self.manager.create()
                intent = session._classify_intent(text)
                self.assertEqual(
                    session._knowledge_hits_for_turn(text, intent),
                    [],
                )

    def test_real_knowledge_questions_still_hit(self) -> None:
        for text in (
            "武汉为什么叫江城？",
            "东湖适合亲子骑行吗？",
            "智民里是不是普通孵化器？",
            "SAIG 报名和视频提交有什么要求？",
        ):
            with self.subTest(text=text):
                session = self.manager.create()
                intent = session._classify_intent(text)
                self.assertTrue(
                    session._knowledge_hits_for_turn(text, intent)
                )


if __name__ == "__main__":
    unittest.main()
