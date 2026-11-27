from __future__ import annotations

from typing import Any
from urllib.parse import quote


DEFAULT_MAP_CITY = "武汉"
AMAP_SEARCH_ORIGIN = "saig-city-agent"


def _clean_destination(destination: str) -> str:
    value = destination.strip()
    if not value:
        raise ValueError("destination must not be empty")
    if len(value) > 80:
        raise ValueError("destination is too long")
    if any(char in value for char in ("\r", "\n", "\x00")):
        raise ValueError("destination contains control characters")
    return value


def build_amap_destination_links(
    destination: str,
    *,
    city: str = DEFAULT_MAP_CITY,
) -> list[dict[str, Any]]:
    destination = _clean_destination(destination)
    city = _clean_destination(city)
    keyword = quote(destination, safe="")
    city_value = quote(city, safe="")
    app_url = (
        "https://uri.amap.com/search"
        f"?keyword={keyword}&city={city_value}&view=map"
        f"&src={AMAP_SEARCH_ORIGIN}&callnative=1"
    )
    web_url = (
        "https://uri.amap.com/search"
        f"?keyword={keyword}&city={city_value}&view=map"
        f"&src={AMAP_SEARCH_ORIGIN}&callnative=0"
    )
    geo_url = f"geo:0,0?q={quote(f'{destination},{city}', safe='')}"
    return [
        {
            "kind": "MAP_SEARCH_APP",
            "label": f"在高德地图查看“{destination}”",
            "url": app_url,
            "opens_external_app": True,
            "order_started": False,
        },
        {
            "kind": "MAP_SEARCH_WEB",
            "label": f"在高德地图网页查看“{destination}”",
            "url": web_url,
            "opens_external_app": False,
            "order_started": False,
        },
        {
            "kind": "GEO_FALLBACK",
            "label": f"用系统地图搜索“{destination}”",
            "url": geo_url,
            "opens_external_app": True,
            "order_started": False,
        },
    ]
