from __future__ import annotations

import unittest

from runtime.saig_host.content_index import ContentIndex
from runtime.saig_host.hybrid_retrieval import (
    retrieve_hybrid,
    should_retrieve_knowledge,
)
from runtime.saig_host.server import PROJECT_ROOT


class HybridRetrievalTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.content = ContentIndex.load(
            PROJECT_ROOT / "runtime" / "data" / "content_cards.json",
            route_seeds_path=PROJECT_ROOT / "content" / "wuhan_routes_v0.json",
        )

    def test_general_incidental_place_mention_is_not_retrieved(self) -> None:
        decision = retrieve_hybrid(
            self.content,
            query="我们公司是武汉的",
            intent="general",
            allow_general=False,
        )
        self.assertEqual(decision.status, "SKIPPED")
        self.assertEqual(decision.hits, ())

    def test_static_knowledge_requires_an_explicit_knowledge_intent(self) -> None:
        self.assertTrue(should_retrieve_knowledge("wuhan"))
        self.assertTrue(should_retrieve_knowledge("community"))
        self.assertTrue(should_retrieve_knowledge("spu_saig"))
        self.assertFalse(should_retrieve_knowledge("tickets"))
        self.assertFalse(should_retrieve_knowledge("hotel"))
        self.assertFalse(should_retrieve_knowledge("weather"))
        self.assertFalse(should_retrieve_knowledge("route"))
        self.assertFalse(should_retrieve_knowledge("general"))
        self.assertTrue(
            should_retrieve_knowledge("route", exact_entity=True)
        )
        self.assertTrue(
            should_retrieve_knowledge("general", exact_entity=True)
        )

    def test_explicit_wuhan_question_uses_hybrid_channels(self) -> None:
        decision = retrieve_hybrid(
            self.content,
            query="武汉为什么叫江城？",
            intent="wuhan",
            allow_general=False,
        )
        self.assertTrue(decision.hits)
        self.assertEqual(decision.hits[0].card["id"], "wuhan-river-city")
        self.assertIn("lexical", decision.hits[0].channels)
        self.assertGreater(decision.top_score, 0.05)

    def test_community_question_ranks_workshop_card(self) -> None:
        decision = retrieve_hybrid(
            self.content,
            query="AI工坊主要做什么？",
            intent="community",
            allow_general=False,
        )
        self.assertTrue(decision.hits)
        self.assertEqual(
            decision.hits[0].card["id"],
            "community-ai-workshop",
        )

    def test_exact_entity_can_retrieve_without_question_word(self) -> None:
        content = ContentIndex(
            [
                {
                    "id": "exact-entity-card",
                    "title": "测试双图地点",
                    "text": "测试双图地点用于验证图片上限。",
                    "tags": ["wuhan"],
                    "keywords": ["测试双图地点"],
                    "source": {"file": "测试素材.md", "pages": [1]},
                }
            ]
        )
        decision = retrieve_hybrid(
            content,
            query="测试双图地点",
            intent="general",
            allow_general=True,
        )
        self.assertTrue(decision.hits)
        self.assertEqual(decision.hits[0].card["id"], "exact-entity-card")


if __name__ == "__main__":
    unittest.main()
