from __future__ import annotations

from dataclasses import dataclass
import re


KNOWN_CITIES = (
    "武汉", "上海", "北京", "天津", "重庆", "广州", "深圳", "杭州",
    "南京", "苏州", "成都", "西安", "郑州", "长沙", "合肥", "济南",
    "青岛", "大连", "沈阳", "长春", "哈尔滨", "石家庄", "廊坊",
    "太原", "呼和浩特", "南昌", "福州", "厦门", "南宁", "海口",
    "贵阳", "昆明", "拉萨", "兰州", "西宁", "银川", "乌鲁木齐",
    "香港", "澳门", "台北",
)


@dataclass(frozen=True)
class LocationPremiseAssessment:
    status: str
    stated_city: str
    current_city: str
    current_region: str
    confirmation: str


def _normalize_city(value: str) -> str:
    city = value.strip()
    city = re.sub(r"(?:特别行政区|自治州|地区|市)$", "", city)
    for known in KNOWN_CITIES:
        if known in city:
            return known
    return city


def extract_location_city(address: str) -> str:
    explicit = re.search(r"([\u4e00-\u9fa5]{2,8})市", address)
    if explicit is not None:
        return _normalize_city(explicit.group(1))
    for known in KNOWN_CITIES:
        if known in address:
            return known
    return ""


def _current_region_label(address: str, current_city: str) -> str:
    province = re.search(
        r"([\u4e00-\u9fa5]{2,8})(?:省|自治区|特别行政区)",
        address,
    )
    if province is not None and current_city:
        return f"{province.group(1)}{current_city}"
    return current_city


def extract_stated_origin_city(text: str) -> str:
    patterns = (
        r"(?:我|本人)?(?:现在|目前)?(?:人在|在|从)"
        r"([^，。；、,\s]{1,16}?)(?:市)?"
        r"(?:出发|走|过去|到|来|参加|开会|出差|旅游|玩|附近|，|。|$)",
        r"以([^，。；、,\s]{1,16}?)(?:为|作为)(?:起点|出发地)",
    )
    for pattern in patterns:
        match = re.search(pattern, text)
        if match is None:
            continue
        city = _normalize_city(match.group(1))
        if city in KNOWN_CITIES:
            return city
    return ""


def extract_stated_destination_city(text: str) -> str:
    for match in re.finditer(
        r"(?:到|去|飞往|前往)([^，。；、,\s]{1,16}?)(?:市)?"
        r"(?:开会|出差|参加|旅游|玩|，|。|$)",
        text,
    ):
        city = _normalize_city(match.group(1))
        if city in KNOWN_CITIES:
            return city
    return ""


def assess_location_premise(
    text: str,
    display_address: str,
    confirmed_city: str = "",
    language_mode: str = "zh-CN",
) -> LocationPremiseAssessment:
    stated_city = extract_stated_origin_city(text)
    current_city = extract_location_city(display_address)
    current_region = _current_region_label(display_address, current_city)
    conflict = bool(
        stated_city
        and current_city
        and stated_city != current_city
        and confirmed_city != stated_city
    )
    if conflict and language_mode == "en":
        confirmation = (
            f"You said {stated_city}, but the current device location is "
            f"{current_region or current_city}. I will continue under the "
            f"temporary assumption that {stated_city} is the departure city. "
            "Please confirm: is this a test or scenario?\n\n"
        )
    elif conflict:
        confirmation = (
            f"你说从{stated_city}出发，但当前设备定位显示"
            f"{current_region or current_city}。我先按“{stated_city}出发”"
            "作为临时假设继续处理。请确认一下：这是测试或情景演练吗？\n\n"
        )
    else:
        confirmation = ""
    return LocationPremiseAssessment(
        status="CONFLICT" if conflict else "ALIGNED",
        stated_city=stated_city,
        current_city=current_city,
        current_region=current_region,
        confirmation=confirmation,
    )


def is_location_assumption_confirmation(
    text: str,
    pending_city: str,
) -> bool:
    if not pending_city:
        return False
    normalized = text.strip()
    if re.fullmatch(r"(?:是|对|是的|确认|可以|继续)[。！!]?", normalized):
        return True
    if re.search(r"(?:这是|是|按).{0,6}(?:测试|情景|演练|假设)", normalized):
        return True
    return bool(
        re.search(r"测试|情景|演练|假设|按你理解|按这个|继续按", normalized)
        and pending_city in normalized
    )
