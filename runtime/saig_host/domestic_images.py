from __future__ import annotations

import json
import re
import time
from dataclasses import dataclass, asdict
from typing import Any
from urllib.parse import urlencode, urlsplit
from urllib.request import Request, urlopen


class DomesticImageError(RuntimeError):
    pass


@dataclass(frozen=True)
class DomesticImage:
    title: str
    thumbnail_url: str
    page_url: str
    source_domain: str
    width: int
    height: int

    def to_media(self) -> dict[str, Any]:
        return {
            "kind": "internet",
            "asset_id": "",
            "thumbnail_url": self.thumbnail_url,
            "preview_url": self.thumbnail_url,
            "page_url": self.page_url,
            "caption": self.title,
            "source": f"360图片 · {self.source_domain}",
            "origin": "internet",
        }


class DomesticImageRetriever:
    endpoint = "https://image.so.com/j"
    _suffixes = (
        ".cn",
        ".com.cn",
        ".gov.cn",
        ".org.cn",
        ".net.cn",
    )
    _known_domains = (
        "cnwest.com",
        "cjn.cn",
        "ifeng.com",
        "sina.com.cn",
        "qq.com",
        "163.com",
        "sohu.com",
        "baidu.com",
        "amap.com",
        "dlife.love",
        "ctrip.com",
        "qunar.com",
        "mafengwo.cn",
        "nipic.com",
        "699pic.com",
        "photophoto.cn",
        "cncn.com",
        "tuniu.com",
        "cri.cn",
        "wenming.cn",
        "hubei.gov.cn",
        "wuhan.gov.cn",
    )
    _blocked_title_terms = (
        "色情",
        "裸",
        "成人",
        "博彩",
    )

    def __init__(
        self,
        *,
        timeout_seconds: float = 8.0,
        cache_ttl_seconds: int = 600,
        min_width: int = 500,
        min_height: int = 300,
    ) -> None:
        self.timeout_seconds = timeout_seconds
        self.cache_ttl_seconds = cache_ttl_seconds
        self.min_width = min_width
        self.min_height = min_height
        self._cache: dict[str, tuple[float, list[dict[str, Any]]]] = {}

    def search(self, query: str, *, limit: int = 1) -> list[dict[str, Any]]:
        clean_query = re.sub(r"\s+", " ", query).strip()[:120]
        if not clean_query:
            return []
        cache_key = f"{clean_query}:{max(1, min(limit, 3))}"
        cached = self._cache.get(cache_key)
        now = time.monotonic()
        if cached is not None and now - cached[0] <= self.cache_ttl_seconds:
            return [dict(item) for item in cached[1]]
        params = urlencode(
            {
                "q": clean_query,
                "pn": 0,
                "rn": 20,
                "sn": 0,
            }
        )
        request = Request(
            f"{self.endpoint}?{params}",
            headers={
                "Accept": "application/json",
                "Referer": "https://image.so.com/",
                "User-Agent": (
                    "Mozilla/5.0 (Windows NT 10.0; Win64; x64) "
                    "AppleWebKit/537.36 Chrome/131 Safari/537.36"
                ),
            },
        )
        try:
            with urlopen(request, timeout=self.timeout_seconds) as response:
                payload = json.loads(response.read(2_000_000).decode("utf-8"))
        except Exception as exc:
            raise DomesticImageError(f"DOMESTIC_IMAGE_SEARCH_FAILED:{type(exc).__name__}") from exc
        results = self.parse_payload(payload, limit=limit, query=clean_query)
        self._cache[cache_key] = (now, [dict(item) for item in results])
        return results

    def parse_payload(
        self,
        payload: dict[str, Any],
        *,
        limit: int = 1,
        query: str = "",
    ) -> list[dict[str, Any]]:
        items = payload.get("list", [])
        if not isinstance(items, list):
            return []
        output: list[dict[str, Any]] = []
        seen: set[str] = set()
        for item in items:
            if not isinstance(item, dict):
                continue
            title = self._clean_title(str(item.get("title") or ""))
            thumb = str(item.get("thumb") or "").strip()
            page_url = str(item.get("link") or "").strip()
            site = str(item.get("site") or "").strip()
            width = self._to_int(item.get("width"))
            height = self._to_int(item.get("height"))
            if not title or not thumb.startswith("https://"):
                continue
            if width < self.min_width or height < self.min_height:
                continue
            if any(term in title for term in self._blocked_title_terms):
                continue
            if not self._is_domestic_url(page_url, site):
                continue
            if query and not self._matches_query(title, query):
                continue
            if thumb in seen:
                continue
            image = DomesticImage(
                title=title,
                thumbnail_url=thumb,
                page_url=page_url,
                source_domain=site or self._domain(page_url),
                width=width,
                height=height,
            )
            output.append(asdict(image))
            seen.add(thumb)
            if len(output) >= max(1, min(limit, 3)):
                break
        return output

    def _is_domestic_url(self, page_url: str, site: str) -> bool:
        domain = site or self._domain(page_url)
        domain = domain.casefold().lstrip(".")
        if not domain:
            return False
        if any(domain == known or domain.endswith(f".{known}") for known in self._known_domains):
            return True
        return any(domain.endswith(suffix) for suffix in self._suffixes)

    @staticmethod
    def _matches_query(title: str, query: str) -> bool:
        generic = {"武汉", "实景", "图片", "照片", "高清", "介绍", "看看", "风景"}
        core_terms: list[str] = []
        for raw in query.split():
            term = raw.strip()
            if term.startswith("武汉") and len(term) > 2:
                term = term[2:]
            if len(term) >= 2 and term not in generic:
                core_terms.append(term)
        if not core_terms:
            return True
        return any(term in title for term in core_terms)

    @staticmethod
    def _domain(url: str) -> str:
        try:
            return (urlsplit(url).hostname or "").casefold()
        except ValueError:
            return ""

    @staticmethod
    def _to_int(value: Any) -> int:
        try:
            return int(str(value))
        except (TypeError, ValueError):
            return 0

    @staticmethod
    def _clean_title(value: str) -> str:
        text = re.sub(r"<[^>]+>", " ", value)
        return re.sub(r"\s+", " ", text).strip()[:120]
