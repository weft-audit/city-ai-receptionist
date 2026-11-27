from __future__ import annotations

import hashlib
import json
import math
import os
import time
import urllib.error
import urllib.request
from dataclasses import dataclass
from pathlib import Path
from threading import RLock
from typing import Any, Callable

from .content_index import ContentIndex


DEFAULT_OLLAMA_ENDPOINT = "http://127.0.0.1:11434"
DEFAULT_EMBEDDING_MODEL = "bge-m3"
DEFAULT_MIN_SIMILARITY = 0.50


class EmbeddingProviderError(RuntimeError):
    pass


@dataclass(frozen=True)
class SemanticSearchResult:
    scores: dict[str, float]
    status: str
    error_code: str = ""


class OllamaEmbeddingProvider:
    def __init__(
        self,
        *,
        endpoint: str = DEFAULT_OLLAMA_ENDPOINT,
        model: str = DEFAULT_EMBEDDING_MODEL,
        timeout_seconds: float = 8.0,
    ) -> None:
        self.endpoint = endpoint.rstrip("/")
        self.model = model
        self.timeout_seconds = timeout_seconds

    def embed(self, texts: list[str]) -> list[list[float]]:
        if not texts:
            return []
        body = json.dumps(
            {
                "model": self.model,
                "input": texts,
                "truncate": True,
                "keep_alive": "10m",
            },
            ensure_ascii=False,
        ).encode("utf-8")
        request = urllib.request.Request(
            f"{self.endpoint}/api/embed",
            data=body,
            headers={"Content-Type": "application/json"},
            method="POST",
        )
        try:
            with urllib.request.urlopen(
                request,
                timeout=self.timeout_seconds,
            ) as response:
                payload = json.loads(response.read().decode("utf-8"))
        except (
            OSError,
            ValueError,
            urllib.error.URLError,
            urllib.error.HTTPError,
        ) as exc:
            raise EmbeddingProviderError(
                f"OLLAMA_EMBED_{type(exc).__name__.upper()}"
            ) from exc
        embeddings = payload.get("embeddings")
        if not isinstance(embeddings, list) or len(embeddings) != len(texts):
            raise EmbeddingProviderError("OLLAMA_EMBED_INVALID_RESPONSE")
        normalized: list[list[float]] = []
        for vector in embeddings:
            if not isinstance(vector, list) or not vector:
                raise EmbeddingProviderError("OLLAMA_EMBED_INVALID_VECTOR")
            try:
                normalized.append([float(value) for value in vector])
            except (TypeError, ValueError) as exc:
                raise EmbeddingProviderError(
                    "OLLAMA_EMBED_INVALID_VECTOR"
                ) from exc
        return normalized


class SemanticKnowledgeIndex:
    def __init__(
        self,
        content: ContentIndex,
        *,
        provider: OllamaEmbeddingProvider | None = None,
        cache_dir: Path | None = None,
        min_similarity: float = DEFAULT_MIN_SIMILARITY,
        enabled: bool | None = None,
        clock: Callable[[], float] = time.monotonic,
    ) -> None:
        self.content = content
        self.provider = provider or OllamaEmbeddingProvider()
        self.cache_dir = (
            cache_dir
            or Path(__file__).resolve().parents[2] / "runtime" / "cache"
        )
        self.min_similarity = max(0.0, min(float(min_similarity), 1.0))
        environment = os.environ.get(
            "SAIG_SEMANTIC_RETRIEVAL",
            "off",
        ).strip().casefold()
        self.enabled = (
            enabled
            if enabled is not None
            else environment in {"auto", "ollama", "on", "enabled"}
        )
        self._clock = clock
        self._lock = RLock()
        self._document_vectors: dict[str, list[float]] | None = None
        self._query_cache: dict[str, list[float]] = {}
        self._disabled_until = 0.0
        self.last_status = "NOT_ATTEMPTED"
        self.last_error_code = ""
        self._fingerprint = self._content_fingerprint()

    def _content_fingerprint(self) -> str:
        cards = [
            {
                "id": str(card.get("id", "")),
                "title": str(card.get("title", "")),
                "text": str(card.get("text", "")),
            }
            for card in self.content.cards
        ]
        encoded = json.dumps(
            cards,
            ensure_ascii=False,
            sort_keys=True,
            separators=(",", ":"),
        ).encode("utf-8")
        digest = hashlib.sha256(encoded).hexdigest()[:24]
        model = "".join(
            char if char.isalnum() else "-"
            for char in self.provider.model.casefold()
        )
        return f"{model}-{digest}"

    def _cache_path(self) -> Path:
        return self.cache_dir / f"semantic-{self._fingerprint}.json"

    def _load_document_vectors(self) -> dict[str, list[float]] | None:
        cards = [
            card
            for card in self.content.cards
            if str(card.get("id", "")).strip()
        ]
        cache_path = self._cache_path()
        try:
            payload = json.loads(cache_path.read_text(encoding="utf-8"))
            vectors = payload.get("vectors")
            if (
                payload.get("fingerprint") == self._fingerprint
                and payload.get("model") == self.provider.model
                and isinstance(vectors, dict)
            ):
                return {
                    str(card_id): [float(value) for value in vector]
                    for card_id, vector in vectors.items()
                    if isinstance(vector, list) and vector
                }
        except (OSError, ValueError, TypeError):
            pass

        texts = [
            f"{card.get('title', '')}\n{card.get('text', '')}"
            for card in cards
        ]
        try:
            embeddings = self.provider.embed(texts)
        except EmbeddingProviderError as exc:
            self.last_status = "UNAVAILABLE"
            self.last_error_code = str(exc)
            self._disabled_until = self._clock() + 30.0
            return None
        vectors = {
            str(card.get("id", "")): vector
            for card, vector in zip(cards, embeddings)
        }
        try:
            cache_path.parent.mkdir(parents=True, exist_ok=True)
            temporary = cache_path.with_suffix(".tmp")
            temporary.write_text(
                json.dumps(
                    {
                        "schema_version": "saig-semantic-cache/v1",
                        "model": self.provider.model,
                        "fingerprint": self._fingerprint,
                        "vectors": vectors,
                    },
                    ensure_ascii=False,
                    separators=(",", ":"),
                ),
                encoding="utf-8",
            )
            temporary.replace(cache_path)
        except OSError:
            pass
        self.last_status = "READY"
        self.last_error_code = ""
        return vectors

    def _query_vector(self, query: str) -> list[float] | None:
        with self._lock:
            cached = self._query_cache.get(query)
            if cached is not None:
                return cached
        try:
            vector = self.provider.embed([query])[0]
        except EmbeddingProviderError as exc:
            self.last_status = "UNAVAILABLE"
            self.last_error_code = str(exc)
            self._disabled_until = self._clock() + 30.0
            return None
        with self._lock:
            if len(self._query_cache) >= 64:
                self._query_cache.pop(next(iter(self._query_cache)))
            self._query_cache[query] = vector
        return vector

    def search(self, query: str) -> SemanticSearchResult:
        if not self.enabled:
            return SemanticSearchResult({}, "DISABLED", "SEMANTIC_DISABLED")
        with self._lock:
            if self._clock() < self._disabled_until:
                return SemanticSearchResult(
                    {},
                    "DEGRADED",
                    self.last_error_code or "SEMANTIC_RETRIEVAL_COOLDOWN",
                )
            if self._document_vectors is None:
                self._document_vectors = self._load_document_vectors()
            vectors = self._document_vectors
        if not vectors:
            return SemanticSearchResult(
                {},
                self.last_status,
                self.last_error_code or "SEMANTIC_INDEX_EMPTY",
            )
        query_vector = self._query_vector(query)
        if query_vector is None:
            return SemanticSearchResult(
                {},
                "UNAVAILABLE",
                self.last_error_code or "SEMANTIC_QUERY_EMBED_FAILED",
            )
        query_norm = math.sqrt(sum(value * value for value in query_vector))
        if query_norm <= 0:
            return SemanticSearchResult(
                {},
                "DEGRADED",
                "SEMANTIC_QUERY_VECTOR_EMPTY",
            )
        scores: dict[str, float] = {}
        for card_id, vector in vectors.items():
            if len(vector) != len(query_vector):
                continue
            vector_norm = math.sqrt(sum(value * value for value in vector))
            if vector_norm <= 0:
                continue
            similarity = sum(
                left * right
                for left, right in zip(query_vector, vector)
            ) / (query_norm * vector_norm)
            if similarity >= self.min_similarity:
                scores[card_id] = round(similarity, 6)
        self.last_status = "READY" if scores else "EMPTY"
        self.last_error_code = ""
        return SemanticSearchResult(scores, self.last_status)


__all__ = [
    "DEFAULT_EMBEDDING_MODEL",
    "DEFAULT_MIN_SIMILARITY",
    "DEFAULT_OLLAMA_ENDPOINT",
    "EmbeddingProviderError",
    "OllamaEmbeddingProvider",
    "SemanticKnowledgeIndex",
    "SemanticSearchResult",
]
