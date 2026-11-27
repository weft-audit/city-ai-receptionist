from __future__ import annotations

import tempfile
import unittest
from pathlib import Path

from runtime.saig_host.content_index import ContentIndex
from runtime.saig_host.hybrid_retrieval import retrieve_hybrid
from runtime.saig_host.semantic_retrieval import (
    EmbeddingProviderError,
    SemanticKnowledgeIndex,
)


class FakeEmbeddingProvider:
    model = "fake-embedding"

    def embed(self, texts: list[str]) -> list[list[float]]:
        vectors: list[list[float]] = []
        for text in texts:
            if "公司" in text or "企业" in text:
                vectors.append([1.0, 0.0, 0.0])
            elif "武汉" in text:
                vectors.append([0.0, 1.0, 0.0])
            else:
                vectors.append([0.0, 0.0, 1.0])
        return vectors


class FailingEmbeddingProvider:
    model = "failing-embedding"

    def __init__(self) -> None:
        self.calls = 0

    def embed(self, texts: list[str]) -> list[list[float]]:
        self.calls += 1
        raise EmbeddingProviderError("EMBEDDING_OFFLINE")


class SemanticRetrievalTests(unittest.TestCase):
    def setUp(self) -> None:
        self.content = ContentIndex(
            [
                {
                    "id": "company-card",
                    "title": "公司经营",
                    "text": "企业组织与经营方法。",
                    "tags": ["business"],
                    "keywords": ["公司"],
                    "source": {"file": "公司.md", "pages": [1]},
                },
                {
                    "id": "wuhan-card",
                    "title": "武汉城市",
                    "text": "武汉两江三镇。",
                    "tags": ["wuhan"],
                    "keywords": ["武汉"],
                    "source": {"file": "武汉.md", "pages": [1]},
                },
            ]
        )

    def test_semantic_channel_can_rescue_a_synonym(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            index = SemanticKnowledgeIndex(
                self.content,
                provider=FakeEmbeddingProvider(),
                cache_dir=Path(directory),
                enabled=True,
            )
            semantic = index.search("企业怎么经营")
            self.assertIn("company-card", semantic.scores)
            decision = retrieve_hybrid(
                self.content,
                query="企业怎么经营",
                intent="general",
                allow_general=True,
                semantic_scores=semantic.scores,
            )
            self.assertTrue(decision.hits)
            self.assertEqual(decision.hits[0].card["id"], "company-card")
            self.assertIn("semantic", decision.hits[0].channels)

    def test_unavailable_provider_degrades_without_raising(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            provider = FailingEmbeddingProvider()
            now = [100.0]
            index = SemanticKnowledgeIndex(
                self.content,
                provider=provider,
                cache_dir=Path(directory),
                enabled=True,
                clock=lambda: now[0],
            )
            first = index.search("企业怎么经营")
            second = index.search("武汉是什么")
            self.assertEqual(first.status, "UNAVAILABLE")
            self.assertEqual(second.status, "DEGRADED")
            self.assertEqual(provider.calls, 1)


if __name__ == "__main__":
    unittest.main()
