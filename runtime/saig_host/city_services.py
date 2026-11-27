from __future__ import annotations

import json
import re
import time
import urllib.parse
import urllib.request
from datetime import datetime
from pathlib import Path
from threading import RLock
from typing import Any
from zoneinfo import ZoneInfo


class CityServiceError(RuntimeError):
    pass


WEATHER_CODES = {
    0: "晴",
    1: "大部晴朗",
    2: "多云",
    3: "阴",
    45: "有雾",
    48: "雾凇",
    51: "小毛毛雨",
    53: "毛毛雨",
    55: "较强毛毛雨",
    61: "小雨",
    63: "中雨",
    65: "大雨",
    71: "小雪",
    73: "中雪",
    75: "大雪",
    80: "阵雨",
    81: "较强阵雨",
    82: "强阵雨",
    95: "雷雨",
    96: "雷雨伴冰雹",
    99: "强雷雨伴冰雹",
}


def infer_city(text: str, location: dict[str, Any] | None = None) -> str:
    match = re.search(
        r"(北京|上海|广州|深圳|武汉|成都|杭州|南京|重庆|西安|长沙|郑州|天津)"
        r".{0,8}天气",
        text,
    )
    if match:
        return match.group(1)
    address = str((location or {}).get("display_address") or "")
    city_match = re.search(r"([\u4e00-\u9fff]{2,8}市)", address)
    if city_match:
        return city_match.group(1).removesuffix("市")
    return "武汉"


def infer_day_offset(text: str) -> int:
    return 1 if "明天" in text else 0


class CityServiceClient:
    def __init__(self, catalog_path: Path) -> None:
        self.catalog_path = catalog_path
        self._lock = RLock()
        self._weather_cache: dict[tuple[str, int], tuple[float, dict[str, Any]]] = {}
        self._catalog = json.loads(catalog_path.read_text(encoding="utf-8"))

    def weather(
        self,
        *,
        text: str,
        location: dict[str, Any] | None = None,
    ) -> dict[str, Any]:
        city = infer_city(text, location)
        day_offset = infer_day_offset(text)
        cache_key = (city, day_offset)
        now = time.time()
        with self._lock:
            cached = self._weather_cache.get(cache_key)
            if cached is not None and now - cached[0] < 600:
                return dict(cached[1])
        try:
            latitude, longitude = self._geocode_city(city)
            query = urllib.parse.urlencode(
                {
                    "latitude": latitude,
                    "longitude": longitude,
                    "current": (
                        "temperature_2m,apparent_temperature,"
                        "relative_humidity_2m,precipitation,weather_code,"
                        "wind_speed_10m"
                    ),
                    "daily": (
                        "temperature_2m_max,temperature_2m_min,"
                        "precipitation_probability_max,weather_code"
                    ),
                    "timezone": "Asia/Shanghai",
                    "forecast_days": 2,
                }
            )
            payload = self._read_json(
                f"https://api.open-meteo.com/v1/forecast?{query}",
                timeout=10,
            )
            current = payload["current"]
            daily = payload["daily"]
            index = min(day_offset, len(daily["time"]) - 1)
            code = int(daily["weather_code"][index])
            result = {
                "kind": "weather",
                "city": city,
                "day_label": "明天" if index == 1 else "今天",
                "condition": WEATHER_CODES.get(code, f"天气代码 {code}"),
                "temperature_c": round(float(current["temperature_2m"]), 1),
                "feels_like_c": round(float(current["apparent_temperature"]), 1),
                "humidity_percent": int(current["relative_humidity_2m"]),
                "precipitation_mm": round(float(current["precipitation"]), 1),
                "wind_kmh": round(float(current["wind_speed_10m"]), 1),
                "high_c": round(float(daily["temperature_2m_max"][index]), 1),
                "low_c": round(float(daily["temperature_2m_min"][index]), 1),
                "precipitation_probability": int(
                    daily["precipitation_probability_max"][index] or 0
                ),
                "observed_at": current["time"],
                "source": "Open-Meteo",
                "truth_boundary": "天气预报，不是现场实况；出门前仍需复核。",
            }
        except Exception as exc:
            raise CityServiceError(f"WEATHER_UNAVAILABLE:{type(exc).__name__}") from exc
        with self._lock:
            self._weather_cache[cache_key] = (now, result)
        return dict(result)

    def local_places(
        self,
        *,
        text: str,
        location: dict[str, Any] | None = None,
        limit: int = 5,
    ) -> dict[str, Any]:
        address = str((location or {}).get("display_address") or "")
        district_match = re.search(r"武汉[市]?·?([\u4e00-\u9fff]{2,4}区)", address)
        district = district_match.group(1) if district_match else ""
        tokens = {
            token
            for token in (
                "吃饭",
                "饿",
                "想吃",
                "热乎",
                "汤",
                "面",
                "美食",
                "小吃",
                "早餐",
                "过早",
                "宵夜",
                "烧烤",
                "火锅",
                "咖啡",
                "西餐",
                "湖北菜",
                "逛街",
                "商场",
                "购物",
                "约会",
                "江边",
                "江滩",
                "散步",
                "走走",
                "逛逛",
                "夜景",
                "晚饭",
                "午饭",
                "聚餐",
                "饭局",
                "夜宵",
                "烟火气",
                "坐坐",
                "老建筑",
            )
            if token in text
        }
        for place_name in (
            "吉庆街",
            "户部巷",
            "粮道街",
            "万松园",
            "江汉路",
            "黎黄陂路",
            "楚河汉街",
            "光谷",
        ):
            if place_name in text:
                tokens.add(place_name)
        if re.search(r"饿|馋|想吃|热乎|汤|面", text):
            tokens.update({"吃饭", "美食", "小吃"})
        hot_food = bool(re.search(r"热乎|汤|面", text))
        river_only = bool(re.search(r"江边|江滩", text))
        candidates = list(self._catalog["entries"])
        if river_only:
            candidates = [
                entry
                for entry in candidates
                if entry["category"] == "江边散步"
                or any(tag in entry["tags"] for tag in ("江边", "江滩"))
            ]
        ranked: list[tuple[int, dict[str, Any]]] = []
        for entry in candidates:
            score = 0
            if district and entry["district"] == district:
                score += 8
            haystack = " ".join(
                [
                    str(entry["name"]),
                    str(entry["category"]),
                    str(entry["area"]),
                    " ".join(str(tag) for tag in entry["tags"]),
                ]
            )
            score += sum(3 for token in tokens if token in haystack)
            if hot_food and entry["category"] in {"过早街", "美食街"}:
                score += 6
            if river_only and entry["category"] == "江边散步":
                score += 10
            if not tokens and entry["category"] in {"美食街", "过早街", "商业街区"}:
                score += 2
            if score > 0:
                ranked.append((score, entry))
        ranked.sort(key=lambda item: item[0], reverse=True)
        items = []
        for _, entry in ranked[:limit]:
            keyword = urllib.parse.quote(str(entry["map_keyword"]))
            items.append(
                {
                    "name": entry["name"],
                    "category": entry["category"],
                    "district": entry["district"],
                    "area": entry["area"],
                    "summary": entry["summary"],
                    "highlights": entry["highlights"],
                    "map_url": f"https://uri.amap.com/search?keyword={keyword}",
                }
            )
        if not items:
            raise CityServiceError("LOCAL_PLACES_NO_MATCH")
        return {
            "kind": "places",
            "scope": district or "武汉",
            "query": text,
            "items": items,
            "source": self._catalog["source"],
            "truth_boundary": (
                "这是旅游目录候选，不保证实时营业、排队、价格或预约状态；"
                "出发前请在地图中再次确认。"
            ),
        }

    def cached_weather(self, city: str = "武汉") -> dict[str, Any] | None:
        with self._lock:
            candidates = [
                (cached_at, payload)
                for (cached_city, _), (cached_at, payload) in self._weather_cache.items()
                if cached_city == city
            ]
        if not candidates:
            return None
        _, payload = max(candidates, key=lambda item: item[0])
        return dict(payload)

    def care_hint(
        self,
        *,
        location: dict[str, Any] | None,
        weather: dict[str, Any] | None = None,
        intent: str = "general",
    ) -> dict[str, str]:
        address = str((location or {}).get("display_address") or "")
        hour = datetime.now(ZoneInfo("Asia/Shanghai")).hour
        care: list[str] = []
        triggers: list[str] = []
        cold = False
        cool = False
        hot = False
        rain = False
        windy = False
        if weather is not None:
            low = float(weather.get("low_c", 0) or 0)
            high = float(weather.get("high_c", 0) or 0)
            rain = (
                int(weather.get("precipitation_probability", 0) or 0) >= 50
                or float(weather.get("precipitation_mm", 0) or 0) > 0
            )
            hot = high >= 30
            cold = low <= 10
            cool = 10 < low <= 16
            windy = float(weather.get("wind_kmh", 0) or 0) >= 20
        if any(keyword in address for keyword in ("江滩", "江汉关", "长江", "沿江")):
            if cold or cool or windy:
                care.append("外面偏凉、江边风又大，外套穿好，慢慢走")
            else:
                care.append("江边风大，慢慢走，别只顾着拍照")
            triggers.append("riverside")
        elif any(keyword in address for keyword in ("东湖", "绿道", "湖边")):
            if cold or cool:
                care.append("湖边开阔又有点凉，外套和水都带上")
            elif hot:
                care.append("湖边晒得开，水和遮阳都带上")
            else:
                care.append("湖边开阔，边走边补水，别一下走太远")
            triggers.append("lake")
        elif any(keyword in address for keyword in ("黄鹤楼", "蛇山")):
            care.append("这一带上下坡多，慢一点，不用赶")
            triggers.append("hill")
        elif any(keyword in address for keyword in ("商场", "广场", "购物")):
            care.append("室内外温差大，进出门留意冷热变化")
            triggers.append("indoor")
        elif any(keyword in address for keyword in ("美食街", "小吃", "餐厅", "户部巷", "万松园")):
            care.append("逛吃别急，少量多样，给胃留点余地")
            triggers.append("food")
        if rain and not any("伞" in item for item in care):
            care.append("可能下雨，伞带上，别让鞋袜湿了")
            triggers.append("rain")
        elif hot and not care:
            care.append("今天太阳有点认真，水和遮阳都带上")
            triggers.append("heat")
        elif cold and not care:
            care.append("外面有点凉，别逞强，加件外套")
            triggers.append("cold")
        elif cool and not care:
            care.append("外面偏凉，带件薄外套更稳妥")
            triggers.append("cool")
        if windy and not any("风" in item for item in care):
            care.append("风不小，帽子和小物件拿稳")
            triggers.append("wind")
        if intent == "walk" and not any("走" in item for item in care):
            care.append("走累了就歇一会儿，别硬撑")
            triggers.append("walk")
        elif intent == "food_places" and not any("吃" in item for item in care):
            care.append("点的时候少量多样，给胃留点余地")
            triggers.append("food_places")
        if (hour >= 22 or hour < 6) and (address or weather is not None):
            care.append("时间不早了，回去时注意安全")
            triggers.append("late")
        if not care:
            return {
                "text": "",
                "speech_text": "",
                "trigger": "",
            }
        text = "；".join(dict.fromkeys(care)) + "。"
        return {
            "text": text,
            "speech_text": text,
            "trigger": "+".join(dict.fromkeys(triggers)),
        }

    def _geocode_city(self, city: str) -> tuple[float, float]:
        query = urllib.parse.urlencode(
            {
                "name": city,
                "count": 1,
                "language": "zh",
                "format": "json",
            }
        )
        payload = self._read_json(
            f"https://geocoding-api.open-meteo.com/v1/search?{query}",
            timeout=10,
        )
        results = payload.get("results") or []
        if not results:
            if city == "武汉":
                return 30.5928, 114.3055
            raise CityServiceError("CITY_NOT_FOUND")
        return float(results[0]["latitude"]), float(results[0]["longitude"])

    @staticmethod
    def _read_json(url: str, *, timeout: int) -> dict[str, Any]:
        request = urllib.request.Request(
            url,
            headers={"User-Agent": "SAIG-City-Agent/0.1 local-demo"},
        )
        with urllib.request.urlopen(request, timeout=timeout) as response:
            if response.status != 200:
                raise CityServiceError(f"HTTP_{response.status}")
            return json.loads(response.read().decode("utf-8"))
