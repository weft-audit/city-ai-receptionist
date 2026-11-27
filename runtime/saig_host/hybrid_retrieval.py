from __future__ import annotations

import re
import unicodedata
from collections.abc import Mapping
from dataclasses import dataclass
from pathlib import Path
from typing import Any

from .content_index import ContentHit, ContentIndex


RRF_K = 20.0
CHANNEL_WEIGHTS = {
    "exact": 1.25,
    "lexical": 1.0,
    "structured": 0.8,
    "semantic": 1.1,
}
GENERAL_MIN_SCORE = 0.12
EXPLICIT_MIN_SCORE = 0.06
GENERAL_MIN_LENGTH = 4

INTENT_TAGS = {
    "wuhan": {
        "wuhan",
        "history",
        "culture",
        "geography",
        "landmark",
        "seasonal",
        "transport",
    },
    "community": {"community"},
    "spu_saig": {"spu", "saig"},
    "route": {"route", "wuhan", "seasonal", "family"},
    "local_places": {"merchant", "food", "walk"},
    "weather": {"weather"},
}

STATIC_KNOWLEDGE_INTENTS = {"wuhan", "community", "spu_saig"}


def should_retrieve_knowledge(
    intent: str,
    *,
    exact_entity: bool = False,
) -> bool:
    return intent in STATIC_KNOWLEDGE_INTENTS or (
        intent in {"general", "route"} and exact_entity
    )


@dataclass(frozen=True)
class RetrievalDecision:
    hits: tuple[ContentHit, ...]
    mode: str
    status: str
    reason_code: str
    channel_counts: dict[str, int]
    top_score: float


def normalize_text(text: str) -> str:
    value = unicodedata.normalize("NFKC", text).casefold()
    return "".join(char for char in value if char.isalnum())


def query_tokens(text: str) -> set[str]:
    normalized = normalize_text(text)
    if not normalized:
        return set()
    latin = set(re.findall(r"[a-z0-9]{2,}", normalized))
    values = set(latin)
    for size in (2, 3):
        if len(normalized) < size:
            continue
        values.update(
            normalized[index : index + size]
            for index in range(len(normalized) - size + 1)
        )
    return values


def _coverage(tokens: set[str], text: str) -> float:
    if not tokens:
        return 0.0
    return sum(1 for token in tokens if token in text) / len(tokens)


def _card_fields(card: dict[str, Any]) -> dict[str, str | list[str]]:
    keywords = [
        normalize_text(str(value))
        for value in card.get("keywords", [])
        if str(value).strip()
    ]
    aliases = [
        normalize_text(str(value))
        for value in card.get("aliases", [])
        if str(value).strip()
    ]
    return {
        "title": normalize_text(str(card.get("title", ""))),
        "body": normalize_text(str(card.get("text", ""))),
        "tags": [
            normalize_text(str(value))
            for value in card.get("tags", [])
            if str(value).strip()
        ],
        "keywords": keywords,
        "aliases": aliases,
    }


def _exact_strength(
    query: str,
    keywords: list[str],
    aliases: list[str],
    title: str,
) -> float:
    values = keywords + aliases
    if query and query in values:
        return 1.0
    if query and query in title:
        return 0.85
    matched = [
        len(value) / max(1, len(query))
        for value in values
        if len(value) >= 3 and value in query
    ]
    return min(0.75, max(matched, default=0.0))


def _lexical_score(
    query: str,
    tokens: set[str],
    fields: dict[str, str | list[str]],
) -> float:
    title = str(fields["title"])
    body = str(fields["body"])
    tags = " ".join(str(value) for value in fields["tags"])
    keywords = list(fields["keywords"])
    aliases = list(fields["aliases"])
    score = (
        2.5 * _coverage(tokens, title)
        + 1.0 * _coverage(tokens, body)
        + 1.2 * _coverage(tokens, tags)
    )
    if query and query in keywords + aliases:
        score += 3.0
    if query and query in title:
        score += 2.0
    return score


def _structured_score(
    card: dict[str, Any],
    intent: str,
    tokens: set[str],
) -> float:
    tags = {
        normalize_text(str(value))
        for value in card.get("tags", [])
    }
    desired = INTENT_TAGS.get(intent, set())
    tag_hits = len(tags & desired)
    score = min(1.0, tag_hits / 3.0)
    if card.get("content_type") == "route_seed" and intent == "route":
        score += 0.4
    title_body = normalize_text(
        f"{card.get('title', '')} {card.get('text', '')}"
    )
    score += 0.3 * _coverage(tokens, title_body)
    return score


def _authority(card: dict[str, Any]) -> float:
    source = card.get("source") if isinstance(card.get("source"), dict) else {}
    file_name = Path(str(source.get("file", ""))).suffix.casefold()
    if file_name in {".pdf", ".docx"}:
        return 1.0
    if card.get("content_type") == "route_seed":
        return 0.9
    if "merchant" in str(card.get("content_type", "")).casefold():
        return 0.78
    return 0.72


def _intent_prior(card: dict[str, Any], intent: str, query: str) -> float:
    tags = {
        normalize_text(str(value))
        for value in card.get("tags", [])
    }
    card_text = normalize_text(
        f"{card.get('title', '')} {card.get('text', '')}"
    )
    if intent == "wuhan" and re.search(
        r"过早|美食|热干面|豆皮|汤粉|小吃|吃什么|吃点什么",
        query,
    ):
        return 1.5 if "food" in tags else 0.75
    if intent in {"wuhan", "community"} and re.search(
        r"招募|费用|报名|入驻|截止|开放时间|票价|预约|当期|动态",
        query,
    ):
        dynamic_terms = (
            "招募",
            "费用",
            "报名",
            "入驻",
            "截止",
            "开放时间",
            "票价",
            "预约",
            "当期",
            "动态",
        )
        query_dynamic_terms = [
            term for term in dynamic_terms if term in query
        ]
        overlap = sum(
            term in card_text for term in query_dynamic_terms
        )
        ratio = overlap / max(1, len(query_dynamic_terms))
        if ratio >= 0.99:
            return 1.8
        if ratio >= 0.5:
            return 1.25
        return 0.75
    if (
        intent == "wuhan"
        and "saig" in tags
        and not re.search(
            r"SAIG|比赛|参赛|城市\s*AI|接待员|产品要求",
            query,
            re.IGNORECASE,
        )
    ):
        return 0.2
    if intent == "wuhan" and "symbols" in tags and not re.search(
        r"市树|市花|城市精神|城市符号|盘龙城|每天不一样|敢为人先",
        query,
    ):
        return 0.7
    if intent == "wuhan" and "museum" in tags and not re.search(
        r"博物馆|编钟|越王勾践|文物|展厅",
        query,
    ):
        return 0.65
    if intent == "wuhan" and "city" in tags:
        return 1.15
    if card.get("content_type") != "route_seed":
        return 1.0
    if intent == "route":
        return 1.15
    if intent == "wuhan":
        if re.search(r"路线|行程|怎么走|安排|半日|一日|散步|游玩", query):
            return 1.05
        return 0.45
    if intent in {"community", "spu_saig"}:
        return 0.2
    return 0.8


def retrieve_hybrid(
    content: ContentIndex,
    *,
    query: str,
    intent: str,
    allow_general: bool,
    semantic_scores: Mapping[str, float] | None = None,
    top_k: int = 4,
) -> RetrievalDecision:
    normalized_query = normalize_text(query)
    mode = "general" if intent == "general" else "explicit"
    if intent == "general" and (
        not allow_general or len(normalized_query) < GENERAL_MIN_LENGTH
    ):
        return RetrievalDecision(
            hits=(),
            mode=mode,
            status="SKIPPED",
            reason_code="GENERAL_RETRIEVAL_NOT_REQUESTED",
            channel_counts={
                "exact": 0,
                "lexical": 0,
                "structured": 0,
                "semantic": 0,
            },
            top_score=0.0,
        )

    tokens = query_tokens(query)
    semantic_floor = 0.56 if intent == "general" else 0.50
    semantic = {
        str(card_id): float(score)
        for card_id, score in (semantic_scores or {}).items()
        if isinstance(score, (int, float))
        and float(score) >= semantic_floor
    }
    candidates: dict[str, dict[str, Any]] = {}
    for card in content.cards:
        card_id = str(card.get("id", "")).strip()
        if not card_id:
            continue
        fields = _card_fields(card)
        exact = _exact_strength(
            normalized_query,
            list(fields["keywords"]),
            list(fields["aliases"]),
            str(fields["title"]),
        )
        lexical = _lexical_score(normalized_query, tokens, fields)
        structured = _structured_score(card, intent, tokens)
        coverage = _coverage(tokens, str(fields["body"]))
        candidates[card_id] = {
            "card": card,
            "exact": exact,
            "lexical": lexical,
            "structured": structured,
            "semantic": semantic.get(card_id, 0.0),
            "coverage": coverage,
        }

    channels: dict[str, list[str]] = {}
    for channel in ("exact", "lexical", "structured", "semantic"):
        ranked = sorted(
            (
                item
                for item in candidates.values()
                if float(item[channel]) > 0
            ),
            key=lambda item: (
                -float(item[channel]),
                str(item["card"].get("id", "")),
            ),
        )[:20]
        channels[channel] = [
            str(item["card"].get("id", ""))
            for item in ranked
        ]

    fused: list[tuple[float, dict[str, Any]]] = []
    for item in candidates.values():
        card_id = str(item["card"].get("id", ""))
        score = 0.0
        active_channels: list[str] = []
        for channel, ranked_ids in channels.items():
            if card_id not in ranked_ids:
                continue
            active_channels.append(channel)
            score += CHANNEL_WEIGHTS[channel] / (
                RRF_K + ranked_ids.index(card_id) + 1
            )
        if active_channels:
            score *= _intent_prior(item["card"], intent, query)
            item["channels"] = tuple(active_channels)
            fused.append((score, item))

    fused.sort(
        key=lambda pair: (
            -pair[0],
            -float(pair[1]["coverage"]),
            str(pair[1]["card"].get("id", "")),
        )
    )
    top_score = fused[0][0] if fused else 0.0
    threshold = (
        GENERAL_MIN_SCORE
        if intent == "general"
        else EXPLICIT_MIN_SCORE
    )
    if semantic:
        threshold = min(threshold, 0.045)
    floor = max(threshold, top_score * 0.5) if top_score else threshold
    hits = [
        ContentHit(
            card=item["card"],
            score=round(score, 6),
            native_score=round(float(item["lexical"]), 6),
            coverage=round(float(item["coverage"]), 6),
            authority=_authority(item["card"]),
            confidence=round(
                min(
                    1.0,
                    float(item["coverage"]) * 0.7
                    + float(item["exact"]) * 0.3,
                ),
                6,
            ),
            semantic_score=round(float(item["semantic"]), 6),
            status=str(item["card"].get("status", "current")),
            channels=tuple(item["channels"]),
        )
        for score, item in fused
        if score >= floor
    ][: max(1, min(top_k, 8))]
    if not hits:
        status = "EMPTY"
        reason_code = (
            "GENERAL_NO_RELEVANT_KNOWLEDGE"
            if intent == "general"
            else "EXPLICIT_NO_RELEVANT_KNOWLEDGE"
        )
    elif any(
        hit.coverage >= 0.2
        or "exact" in hit.channels
        or "semantic" in hit.channels
        for hit in hits
    ):
        status = "READY"
        reason_code = "HYBRID_RELEVANT_KNOWLEDGE"
    else:
        status = "PARTIAL"
        reason_code = "HYBRID_PARTIAL_KNOWLEDGE"
    return RetrievalDecision(
        hits=tuple(hits),
        mode=mode,
        status=status,
        reason_code=reason_code,
        channel_counts={
            channel: len(ranked_ids)
            for channel, ranked_ids in channels.items()
        },
        top_score=round(top_score, 6),
    )


__all__ = [
    "CHANNEL_WEIGHTS",
    "EXPLICIT_MIN_SCORE",
    "GENERAL_MIN_LENGTH",
    "GENERAL_MIN_SCORE",
    "RetrievalDecision",
    "normalize_text",
    "query_tokens",
    "retrieve_hybrid",
    "should_retrieve_knowledge",
]
