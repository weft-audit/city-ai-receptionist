from __future__ import annotations

import json
import re
import time
import urllib.parse
import urllib.request
from dataclasses import dataclass
from datetime import date, datetime, timedelta, timezone
from http.cookiejar import CookieJar
from threading import RLock
from typing import Any
from zoneinfo import ZoneInfo


RAIL_BASE_URL = "https://kyfw.12306.cn/otn/"
RAIL_INIT_URL = f"{RAIL_BASE_URL}leftTicket/init?linktypeid=dc"
RAIL_STATION_URL = (
    "https://kyfw.12306.cn/otn/resources/js/framework/station_name.js"
)
USER_AGENT = (
    "Mozilla/5.0 (Windows NT 10.0; Win64; x64) "
    "AppleWebKit/537.36 (KHTML, like Gecko) "
    "Chrome/124.0 Safari/537.36"
)

_SEAT_PRICE_KEYS = {
    "A9": "商务座",
    "9": "商务座",
    "P": "特等座",
    "M": "一等座",
    "O": "二等座",
    "A6": "高级软卧",
    "A4": "软卧",
    "F": "动卧",
    "A3": "硬卧",
    "A2": "软座",
    "A1": "硬座",
    "WZ": "无座",
}

_INVENTORY_FIELDS = {
    "商务座": 32,
    "一等座": 31,
    "二等座": 30,
    "软卧": 23,
    "硬卧": 28,
    "硬座": 29,
    "无座": 26,
}

_CN_NUMBERS = {
    "一": 1,
    "二": 2,
    "两": 2,
    "三": 3,
    "四": 4,
    "五": 5,
    "六": 6,
    "七": 7,
    "八": 8,
    "九": 9,
    "十": 10,
    "十一": 11,
    "十二": 12,
    "十三": 13,
    "十四": 14,
    "十五": 15,
    "十六": 16,
    "十七": 17,
    "十八": 18,
    "十九": 19,
    "二十": 20,
    "二十一": 21,
    "二十二": 22,
    "二十三": 23,
}


class RailFareError(RuntimeError):
    def __init__(self, code: str, detail: str = "") -> None:
        super().__init__(code)
        self.code = code
        self.detail = detail


@dataclass(frozen=True)
class RailStation:
    name: str
    telecode: str


@dataclass(frozen=True)
class RailSeatQuote:
    name: str
    price_cny: float
    remaining: str

    def to_dict(self) -> dict[str, Any]:
        return {
            "name": self.name,
            "price_cny": self.price_cny,
            "remaining": self.remaining,
        }


@dataclass(frozen=True)
class _RailCandidate:
    train_no: str
    code: str
    from_station: str
    to_station: str
    start_time: str
    arrive_time: str
    duration: str
    arrival_day_offset: int
    from_station_no: str
    to_station_no: str
    seat_types: str
    row: tuple[str, ...]


def _now_shanghai() -> datetime:
    return datetime.now(ZoneInfo("Asia/Shanghai"))


def _parse_money(value: Any) -> float | None:
    if not isinstance(value, str):
        return None
    match = re.search(r"[¥￥]\s*([0-9]+(?:\.[0-9]+)?)", value)
    if not match:
        return None
    return round(float(match.group(1)), 2)


def _parse_clock_value(value: str) -> int | None:
    raw = value.strip()
    if raw.isdigit():
        return int(raw)
    return _CN_NUMBERS.get(raw)


def resolve_travel_date(
    text: str,
    *,
    now: datetime | None = None,
) -> str:
    current = now or _now_shanghai()
    if current.tzinfo is None:
        current = current.replace(tzinfo=ZoneInfo("Asia/Shanghai"))
    current = current.astimezone(ZoneInfo("Asia/Shanghai"))
    base = current.date()

    iso = re.search(r"(20\d{2})[-/年](\d{1,2})[-/月](\d{1,2})日?", text)
    if iso:
        return date(
            int(iso.group(1)),
            int(iso.group(2)),
            int(iso.group(3)),
        ).isoformat()

    month_day = re.search(r"(\d{1,2})月(\d{1,2})[日号]", text)
    if month_day:
        candidate = date(
            base.year,
            int(month_day.group(1)),
            int(month_day.group(2)),
        )
        if candidate < base:
            candidate = candidate.replace(year=base.year + 1)
        return candidate.isoformat()

    if "后天" in text:
        return (base + timedelta(days=2)).isoformat()
    if "明天" in text or "明早" in text or "明晚" in text:
        return (base + timedelta(days=1)).isoformat()
    return base.isoformat()


def parse_rail_time_window(text: str) -> tuple[str, str]:
    departure_after = ""
    arrival_before = ""

    arrival_match = re.search(
        r"(?:最晚|不晚于|赶在)?\s*"
        r"(?P<hour>\d{1,2}|[一二两三四五六七八九十]+)\s*"
        r"(?:点|时)(?:\s*(?P<minute>\d{1,2})\s*分?)?"
        r"\s*(?:前|之前)?\s*(?:到|到达)",
        text,
    )
    if arrival_match:
        hour = _parse_clock_value(arrival_match.group("hour"))
        minute = int(arrival_match.group("minute") or 0)
        if hour is not None:
            if hour < 12 and re.search(r"下午|晚上|今晚|明晚", text):
                hour += 12
            arrival_before = f"{hour:02d}:{minute:02d}"

    if re.search(r"(?:下午|午后).{0,6}(?:出发|走|去)", text) or (
        not arrival_before and re.search(r"下午|午后", text)
    ):
        departure_after = "12:00"
    elif re.search(r"(?:晚上|今晚|明晚).{0,6}(?:出发|走|去)", text) or (
        not arrival_before and re.search(r"晚上|今晚|明晚", text)
    ):
        departure_after = "18:00"
    elif re.search(r"(?:早上|明早).{0,6}(?:出发|走|去)", text) or (
        not arrival_before and re.search(r"早上|明早", text)
    ):
        departure_after = "04:00"
    elif re.search(r"上午.{0,6}(?:出发|走|去)", text) or (
        not arrival_before and "上午" in text
    ):
        departure_after = "06:00"
    return departure_after, arrival_before


def _clock_minutes(value: str) -> int | None:
    match = re.fullmatch(r"(\d{1,2}):(\d{2})", value.strip())
    if not match:
        return None
    return int(match.group(1)) * 60 + int(match.group(2))


class RailFareClient:
    def __init__(
        self,
        *,
        timeout_seconds: int = 12,
        max_trains: int = 8,
        station_ttl_seconds: int = 24 * 60 * 60,
        result_ttl_seconds: int = 60,
    ) -> None:
        self.timeout_seconds = max(3, int(timeout_seconds))
        self.max_trains = max(1, min(int(max_trains), 20))
        self.station_ttl_seconds = max(300, int(station_ttl_seconds))
        self.result_ttl_seconds = max(10, int(result_ttl_seconds))
        self._cookie_jar = CookieJar()
        self._opener = urllib.request.build_opener(
            urllib.request.HTTPCookieProcessor(self._cookie_jar)
        )
        self._lock = RLock()
        self._stations: dict[str, RailStation] | None = None
        self._stations_loaded_at = 0.0
        self._cache: dict[
            tuple[str, str, str, str, str],
            tuple[float, dict[str, Any]],
        ] = {}

    def search(
        self,
        *,
        origin: str,
        destination: str,
        departure_text: str,
        now: datetime | None = None,
    ) -> dict[str, Any]:
        origin = origin.strip()
        destination = destination.strip()
        if not origin or not destination:
            raise RailFareError("RAIL_ROUTE_MISSING")

        current = now or _now_shanghai()
        departure_date = resolve_travel_date(departure_text, now=current)
        departure_after, arrival_before = parse_rail_time_window(
            departure_text
        )
        cache_key = (
            origin,
            destination,
            departure_date,
            departure_after,
            arrival_before,
        )
        current_ts = time.time()
        with self._lock:
            cached = self._cache.get(cache_key)
            if cached and current_ts - cached[0] <= self.result_ttl_seconds:
                return dict(cached[1])

        origin_station = self._resolve_station(origin)
        destination_station = self._resolve_station(destination)
        init_html = self._get_text(RAIL_INIT_URL)
        query_path = self._extract_query_path(init_html)
        query_url = (
            f"https://kyfw.12306.cn/otn/{query_path}?"
            + urllib.parse.urlencode(
                {
                    "leftTicketDTO.train_date": departure_date,
                    "leftTicketDTO.from_station": origin_station.telecode,
                    "leftTicketDTO.to_station": destination_station.telecode,
                    "purpose_codes": "ADULT",
                }
            )
        )
        payload = self._get_json(
            query_url,
            referer=RAIL_INIT_URL,
            requested_with=True,
        )
        if payload.get("httpstatus") not in {200, None}:
            raise RailFareError(
                "RAIL_QUERY_STATUS",
                str(payload.get("httpstatus")),
            )
        data = payload.get("data")
        if not isinstance(data, dict):
            raise RailFareError("RAIL_QUERY_INVALID")
        rows = data.get("result")
        station_map = data.get("map")
        if not isinstance(rows, list) or not isinstance(station_map, dict):
            raise RailFareError("RAIL_QUERY_INVALID")

        candidates: list[_RailCandidate] = []
        for raw_row in rows:
            candidate = self._parse_candidate(
                raw_row,
                station_map=station_map,
            )
            if candidate is None:
                continue
            if not self._matches_window(candidate, departure_after, arrival_before):
                continue
            candidates.append(candidate)

        candidates.sort(
            key=lambda item: (
                _clock_minutes(item.start_time) or 24 * 60,
                item.code,
            )
        )
        if not candidates:
            raise RailFareError("RAIL_NO_TRAINS")

        items: list[dict[str, Any]] = []
        query_page_url = self._query_page_url(
            origin_station,
            destination_station,
            departure_date,
        )
        for candidate in candidates[: self.max_trains]:
            seats = self._query_prices(candidate, departure_date)
            if not seats:
                continue
            available_prices = [
                seat.price_cny
                for seat in seats
                if seat.remaining not in {"--", "无"}
            ]
            lowest = (
                min(available_prices)
                if available_prices
                else min(seat.price_cny for seat in seats)
            )
            availability = (
                "AVAILABLE"
                if available_prices
                else (
                    "WAITLIST"
                    if any(seat.remaining == "候补" for seat in seats)
                    else "SOLD_OUT"
                )
            )
            best = min(
                seats,
                key=lambda seat: (
                    seat.remaining in {"--", "无"},
                    seat.price_cny,
                ),
            )
            remaining_label = self._remaining_label(best.remaining)
            items.append(
                {
                    "name": (
                        f"{candidate.code} {candidate.start_time}→"
                        f"{candidate.arrive_time} "
                        f"{candidate.from_station}→{candidate.to_station} "
                        f"{best.name} ¥{lowest:g} "
                        f"{remaining_label}"
                    ),
                    "code": candidate.code,
                    "train_no": candidate.train_no,
                    "from_station": candidate.from_station,
                    "to_station": candidate.to_station,
                    "start_time": candidate.start_time,
                    "arrive_time": candidate.arrive_time,
                    "duration": candidate.duration,
                    "availability": availability,
                    "lowest_price_cny": lowest,
                    "best_seat": best.to_dict(),
                    "seats": [seat.to_dict() for seat in seats],
                    "booking_url": query_page_url,
                }
            )

        if not items:
            raise RailFareError("RAIL_NO_PRICES")

        observed = _now_shanghai()
        result = {
            "kind": "rail_fares",
            "status": "PASS",
            "provider": "12306",
            "origin": origin,
            "destination": destination,
            "origin_station": origin_station.name,
            "destination_station": destination_station.name,
            "departure_date": departure_date,
            "departure_after": departure_after,
            "arrival_before": arrival_before,
            "candidate_count": len(candidates),
            "queried_count": min(len(candidates), self.max_trains),
            "items": items,
            "source": query_page_url,
            "source_label": "中国铁路12306列车时刻与票价查询页",
            "observed_at": observed.isoformat(timespec="seconds"),
            "expires_at": (
                observed + timedelta(seconds=self.result_ttl_seconds)
            ).isoformat(timespec="seconds"),
            "truth_boundary": (
                "票价和余票是本次查询时 12306 页面返回的动态结果，"
                "不保证支付时仍有票；不登录、不抢票、不代购、不付款。"
            ),
        }
        with self._lock:
            self._cache[cache_key] = (current_ts, result)
        return dict(result)

    @staticmethod
    def _remaining_label(value: str) -> str:
        if value == "有":
            return "有票"
        if value.isdigit():
            return f"{value}张"
        if value in {"", "--"}:
            return "余票未知"
        return value

    def _extract_query_path(self, html: str) -> str:
        match = re.search(
            r"CLeftTicketUrl\s*=\s*['\"]([^'\"]+)['\"]",
            html,
        )
        if not match:
            raise RailFareError("RAIL_QUERY_PATH_MISSING")
        return match.group(1).lstrip("/")

    def _resolve_station(self, name: str) -> RailStation:
        stations = self._load_stations()
        normalized = name.removesuffix("市").strip()
        station = stations.get(normalized)
        if station is None:
            raise RailFareError("RAIL_STATION_NOT_FOUND", normalized)
        return station

    def _load_stations(self) -> dict[str, RailStation]:
        now = time.time()
        with self._lock:
            if (
                self._stations is not None
                and now - self._stations_loaded_at <= self.station_ttl_seconds
            ):
                return self._stations
        text = self._get_text(RAIL_STATION_URL)
        match = re.search(r"var station_names\s*=\s*'(.*)'", text, re.S)
        if not match:
            raise RailFareError("RAIL_STATION_CATALOG_INVALID")
        stations: dict[str, RailStation] = {}
        for entry in match.group(1).split("@"):
            parts = entry.split("|")
            if len(parts) < 3:
                continue
            station_name = parts[1].strip()
            telecode = parts[2].strip()
            if station_name and telecode:
                stations[station_name] = RailStation(station_name, telecode)
        if not stations:
            raise RailFareError("RAIL_STATION_CATALOG_EMPTY")
        with self._lock:
            self._stations = stations
            self._stations_loaded_at = now
        return stations

    def _parse_candidate(
        self,
        raw_row: Any,
        *,
        station_map: dict[str, Any],
    ) -> _RailCandidate | None:
        if not isinstance(raw_row, str):
            return None
        parts = tuple(raw_row.split("|"))
        if len(parts) < 54:
            return None
        can_buy = parts[11].strip()
        if can_buy not in {"Y", "y", ""}:
            return None
        from_code = parts[6].strip()
        to_code = parts[7].strip()
        from_station = str(station_map.get(from_code) or from_code)
        to_station = str(station_map.get(to_code) or to_code)
        if not parts[3] or not parts[8] or not parts[9]:
            return None
        return _RailCandidate(
            train_no=parts[2],
            code=parts[3],
            from_station=from_station,
            to_station=to_station,
            start_time=parts[8],
            arrive_time=parts[9],
            duration=parts[10],
            arrival_day_offset=self._arrival_day_offset(
                parts[8],
                parts[10],
            ),
            from_station_no=parts[16],
            to_station_no=parts[17],
            seat_types=parts[35],
            row=parts,
        )

    def _matches_window(
        self,
        candidate: _RailCandidate,
        departure_after: str,
        arrival_before: str,
    ) -> bool:
        start_minutes = _clock_minutes(candidate.start_time)
        arrive_minutes = _clock_minutes(candidate.arrive_time)
        after_minutes = _clock_minutes(departure_after)
        before_minutes = _clock_minutes(arrival_before)
        if (
            arrival_before
            and arrive_minutes is not None
            and before_minutes is not None
            and (
                candidate.arrival_day_offset > 0
                or arrive_minutes > before_minutes
            )
        ):
            return False
        if (
            departure_after
            and start_minutes is not None
            and after_minutes is not None
            and start_minutes < after_minutes
        ):
            return False
        return True

    @staticmethod
    def _arrival_day_offset(start_time: str, duration: str) -> int:
        start_minutes = _clock_minutes(start_time)
        duration_match = re.fullmatch(r"(\d{1,2}):(\d{2})", duration)
        if start_minutes is None or not duration_match:
            return 0
        duration_minutes = (
            int(duration_match.group(1)) * 60
            + int(duration_match.group(2))
        )
        return max(0, (start_minutes + duration_minutes) // (24 * 60))

    def _query_prices(
        self,
        candidate: _RailCandidate,
        departure_date: str,
    ) -> list[RailSeatQuote]:
        url = (
            f"{RAIL_BASE_URL}leftTicket/queryTicketPrice?"
            + urllib.parse.urlencode(
                {
                    "train_no": candidate.train_no,
                    "from_station_no": candidate.from_station_no,
                    "to_station_no": candidate.to_station_no,
                    "seat_types": candidate.seat_types,
                    "train_date": departure_date,
                }
            )
        )
        try:
            payload = self._get_json(
                url,
                referer=RAIL_INIT_URL,
                requested_with=True,
            )
        except Exception:
            return []
        if not payload.get("status"):
            return []
        data = payload.get("data")
        if not isinstance(data, dict):
            return []

        inventory = {
            seat_name: (
                candidate.row[index].strip()
                if index < len(candidate.row) and candidate.row[index].strip()
                else "--"
            )
            for seat_name, index in _INVENTORY_FIELDS.items()
        }
        seats: dict[str, RailSeatQuote] = {}
        for key, seat_name in _SEAT_PRICE_KEYS.items():
            price = _parse_money(data.get(key))
            if price is None:
                continue
            seats[seat_name] = RailSeatQuote(
                name=seat_name,
                price_cny=price,
                remaining=inventory.get(seat_name, "--"),
            )

        extra = data.get("OT")
        if isinstance(extra, list):
            for item in extra:
                if not isinstance(item, str) or ":" not in item:
                    continue
                label, raw_price = item.rsplit(":", 1)
                price = _parse_money(raw_price.strip())
                label = label.strip()
                if price is None or not label:
                    continue
                seats[label] = RailSeatQuote(
                    name=label,
                    price_cny=price,
                    remaining=inventory.get(label, "--"),
                )
        return sorted(
            seats.values(),
            key=lambda seat: (
                seat.remaining in {"--", "无"},
                seat.price_cny,
            ),
        )

    def _query_page_url(
        self,
        origin: RailStation,
        destination: RailStation,
        departure_date: str,
    ) -> str:
        origin_name = urllib.parse.quote(origin.name, safe="")
        destination_name = urllib.parse.quote(destination.name, safe="")
        return (
            f"{RAIL_INIT_URL}&fs={origin_name},{origin_name}"
            f"&ts={destination_name},{destination_name}"
            f"&date={urllib.parse.quote(departure_date, safe='-')}"
        )

    def _get_text(self, url: str) -> str:
        request = urllib.request.Request(
            url,
            headers={
                "User-Agent": USER_AGENT,
                "Referer": "https://www.12306.cn/",
                "Accept": "text/html,application/json,*/*",
            },
        )
        try:
            with self._opener.open(
                request,
                timeout=self.timeout_seconds,
            ) as response:
                content = response.read()
                charset = response.headers.get_content_charset() or "utf-8"
                return content.decode(charset, errors="replace")
        except Exception as exc:
            raise RailFareError(
                "RAIL_NETWORK_ERROR",
                type(exc).__name__,
            ) from exc

    def _get_json(
        self,
        url: str,
        *,
        referer: str,
        requested_with: bool = False,
    ) -> dict[str, Any]:
        headers = {
            "User-Agent": USER_AGENT,
            "Referer": referer,
            "Accept": "application/json,text/plain,*/*",
            "Cache-Control": "no-cache",
        }
        if requested_with:
            headers["X-Requested-With"] = "XMLHttpRequest"
        request = urllib.request.Request(url, headers=headers)
        try:
            with self._opener.open(
                request,
                timeout=self.timeout_seconds,
            ) as response:
                content = response.read()
                charset = response.headers.get_content_charset() or "utf-8"
                payload = json.loads(content.decode(charset, errors="replace"))
        except Exception as exc:
            raise RailFareError(
                "RAIL_NETWORK_ERROR",
                type(exc).__name__,
            ) from exc
        if not isinstance(payload, dict):
            raise RailFareError("RAIL_JSON_INVALID")
        return payload

