from __future__ import annotations

import json
import math
import unicodedata
from dataclasses import dataclass
from pathlib import Path
from typing import Any


def normalize(text: str) -> str:
    text = unicodedata.normalize("NFKC", text).casefold()
    return "".join(char for char in text if char.isalnum())


def grams(text: str, size: int) -> set[str]:
    normalized = normalize(text)
    if len(normalized) < size:
        return {normalized} if normalized else set()
    return {normalized[index : index + size] for index in range(len(normalized) - size + 1)}


@dataclass(frozen=True)
class ContentHit:
    card: dict[str, Any]
    score: float
    native_score: float = 0.0
    coverage: float = 0.0
    authority: float = 0.0
    confidence: float = 0.0
    semantic_score: float = 0.0
    status: str = "current"
    channels: tuple[str, ...] = ()


def _route_cards(path: Path) -> list[dict[str, Any]]:
    payload = json.loads(path.read_text(encoding="utf-8"))
    seeds = payload.get("route_seeds", [])
    if not isinstance(seeds, list):
        raise ValueError("route seeds must be a list")
    cards: list[dict[str, Any]] = []
    route_media = {
        "river_and_towers": {
            "asset_id": "knowledge_yellow_crane",
            "caption": "黄鹤楼与武汉江桥景观",
            "external_query": "黄鹤楼夜景 武汉",
            "source": "2026武汉旅游产品手册.pdf 第6页",
        },
        "east_lake": {
            "asset_id": "knowledge_east_lake",
            "caption": "东湖绿道",
            "external_query": "武汉 东湖 风景区",
            "source": "2026武汉旅游产品手册.pdf 第8页",
        },
        "jingchu_culture": {
            "asset_id": "knowledge_hubei_museum",
            "caption": "湖北省博物馆",
            "external_query": "湖北省博物馆 大门",
            "source": "2026武汉旅游产品手册.pdf 第16页",
        },
        "hankou_citywalk": {
            "asset_id": "knowledge_jianghan_customs",
            "caption": "江汉关与老汉口街区",
            "external_query": "武汉 江汉关 大楼",
            "source": "2026武汉旅游产品手册.pdf 第19页",
        },
        "metro_city": {
            "asset_id": "knowledge_yangtze_bridges",
            "caption": "武汉跨江城市空间",
            "external_query": "武汉长江大桥 实景",
            "source": "2026武汉旅游产品手册.pdf 第4页",
        },
    }
    for seed in seeds:
        if not isinstance(seed, dict):
            continue
        route_id = str(seed.get("id", "")).strip()
        title = str(seed.get("title", "")).strip()
        if not route_id or not title:
            continue
        stops = [str(item).strip() for item in seed.get("stops", []) if str(item).strip()]
        seasonal = seed.get("stops_by_season")
        seasonal_text = ""
        if isinstance(seasonal, dict):
            parts: list[str] = []
            for season, names in seasonal.items():
                values = [
                    str(item).strip()
                    for item in names
                    if str(item).strip()
                ]
                if values:
                    parts.append(f"{season}: {'、'.join(values)}")
            seasonal_text = "；".join(parts)
        best_for = [
            str(item).strip()
            for item in seed.get("best_for", [])
            if str(item).strip()
        ]
        route_text = (
            f"{title}路线可作为武汉旅游规划候选。"
            f"核心点位：{'、'.join(stops) if stops else seasonal_text}。"
            f"适合：{'、'.join(best_for) if best_for else '按用户时间与位置调整'}。"
            "开放时间、预约、交通、天气、客流量和临时关闭需在使用当天核验。"
        )
        card = {
                "id": f"route-{route_id}",
                "title": f"武汉路线：{title}",
                "text": route_text,
                "tags": ["wuhan", "route", *best_for],
                "keywords": [title, *stops, *best_for],
                "content_type": "route_seed",
                "source": {
                    "file": path.name,
                    "pages": seed.get("pdf_pages", []),
                },
            }
        if route_id in route_media:
            card["media_refs"] = [route_media[route_id]]
        cards.append(card)
    return cards


class ContentIndex:
    def __init__(self, cards: list[dict[str, Any]]) -> None:
        self.cards = cards

    @classmethod
    def load(
        cls,
        path: Path,
        *,
        route_seeds_path: Path | None = None,
        extra_card_paths: tuple[Path, ...] = (),
    ) -> "ContentIndex":
        payload = json.loads(path.read_text(encoding="utf-8"))
        cards = payload.get("cards", [])
        if not isinstance(cards, list):
            raise ValueError("content cards must be a list")
        merged = list(cards)
        for extra_path in extra_card_paths:
            if not extra_path.is_file():
                continue
            extra_payload = json.loads(extra_path.read_text(encoding="utf-8"))
            extra_cards = extra_payload.get("cards", [])
            if not isinstance(extra_cards, list):
                raise ValueError(
                    f"extra content cards must be a list: {extra_path}"
                )
            merged.extend(extra_cards)
        if route_seeds_path is not None:
            merged.extend(_route_cards(route_seeds_path))
        ids: set[str] = set()
        for card in merged:
            card_id = str(card.get("id", "")).strip()
            if not card_id:
                raise ValueError("content card id is required")
            if card_id in ids:
                raise ValueError(f"duplicate content card id: {card_id}")
            ids.add(card_id)
        return cls(merged)

    def search(
        self,
        query: str,
        *,
        tags: set[str] | None = None,
        top_k: int = 4,
    ) -> list[ContentHit]:
        normalized_query = normalize(query)
        if len(normalized_query) < 2:
            return []
        query_bi = grams(normalized_query, 2)
        query_tri = grams(normalized_query, 3)
        hits: list[ContentHit] = []
        for card in self.cards:
            card_tags = set(card.get("tags", []))
            if tags and card_tags.isdisjoint(tags):
                continue
            title = normalize(card.get("title", ""))
            body = normalize(card.get("text", ""))
            keywords = {
                normalize(str(keyword)) for keyword in card.get("keywords", [])
            }
            keywords.update(
                normalize(str(alias)) for alias in card.get("aliases", [])
            )
            score = 0.0
            if normalized_query and normalized_query in keywords:
                score += 40.0
            for keyword in keywords:
                if keyword and keyword in normalized_query:
                    score += 8.0 + min(len(keyword), 6) * 1.5
            if normalized_query and normalized_query in title:
                score += 30.0
            if normalized_query and normalized_query in body:
                score += 12.0
            score += 3.0 * len(query_tri & grams(title, 3))
            score += 2.0 * len(query_bi & grams(title, 2))
            score += 1.5 * len(query_tri & grams(body, 3))
            score += 0.7 * len(query_bi & grams(body, 2))
            if tags:
                score += 2.0 * len(tags & card_tags)
            if score > 0:
                hits.append(ContentHit(card=card, score=round(score, 4)))
        hits.sort(key=lambda hit: (-hit.score, str(hit.card.get("id", ""))))
        return hits[: max(1, min(top_k, 12))]

