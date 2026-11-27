from __future__ import annotations

import re
from datetime import datetime, timezone
from typing import Any
from uuid import uuid4

from .contracts import CityOrderType, Freshness, TaskState, TaskStatus


ORDER_LABELS: dict[CityOrderType, str] = {
    CityOrderType.LOCAL_TIME: "实时时间",
    CityOrderType.WUHAN_GUIDE: "武汉讲解",
    CityOrderType.SHORT_ROUTE: "短时路线",
    CityOrderType.FOOD_LEISURE: "餐饮休闲",
    CityOrderType.HOTEL_RECOMMENDATION: "住宿推荐",
    CityOrderType.TICKET_RECOMMENDATION: "票务推荐",
    CityOrderType.COMMUNITY: "数命社区介绍",
    CityOrderType.SPU_SAIG: "SPU 与 SAIG",
    CityOrderType.CITY_SERVICE: "城市服务",
    CityOrderType.GENERAL: "城市接待",
}

INTENT_TO_ORDER: dict[str, CityOrderType] = {
    "time": CityOrderType.LOCAL_TIME,
    "wuhan": CityOrderType.WUHAN_GUIDE,
    "route": CityOrderType.SHORT_ROUTE,
    "plan_followup": CityOrderType.SHORT_ROUTE,
    "local_places": CityOrderType.FOOD_LEISURE,
    "place_followup": CityOrderType.FOOD_LEISURE,
    "hotel": CityOrderType.HOTEL_RECOMMENDATION,
    "tickets": CityOrderType.TICKET_RECOMMENDATION,
    "ticket_followup": CityOrderType.TICKET_RECOMMENDATION,
    "clarify": CityOrderType.GENERAL,
    "community": CityOrderType.COMMUNITY,
    "spu_saig": CityOrderType.SPU_SAIG,
    "weather": CityOrderType.CITY_SERVICE,
    "identity": CityOrderType.GENERAL,
    "general": CityOrderType.GENERAL,
}

_AREA_PATTERN = re.compile(
    r"江岸|江汉|硚口|汉阳|武昌|洪山|青山|东西湖|蔡甸|江夏|黄陂|"
    r"新洲|汉口|汉街|东湖|光谷|黄鹤楼|江汉路|吉庆街|万松园|智民里"
)

_TRAVEL_CITY_PATTERN = re.compile(
    r"武汉|北京|上海|天津|重庆|广州|深圳|杭州|南京|苏州|成都|西安|"
    r"郑州|长沙|合肥|济南|青岛|大连|沈阳|长春|哈尔滨|石家庄|廊坊|"
    r"太原|呼和浩特|南昌|福州|厦门|南宁|海口|贵阳|昆明|拉萨|兰州|"
    r"西宁|银川|乌鲁木齐|香港|澳门|台北"
)

_TRAVEL_TIME_PATTERN = re.compile(
    r"今天|明天|后天|今晚|明早|上午|下午|晚上|早上|最晚|到达|"
    r"\d{1,2}\s*(?:点|时)(?:\s*\d{1,2}\s*分?)?|"
    r"\d{1,2}月\d{1,2}[日号]"
)


def is_incomplete_utterance(text: str) -> bool:
    normalized = re.sub(r"[\s，。！？!?、]", "", text)
    if not normalized or len(normalized) > 12:
        return False
    return bool(
        re.search(r"(?:在|要|想|去|到|买|订|然后|假设|如果|帮|给我)$", normalized)
    )


def is_action_request(text: str) -> bool:
    return bool(
        re.search(
            r"叫车|打车|网约车|导航到|带我去|送我去|打开地图|"
            r"下单|支付|付款|预订|订票|订房|买票|订酒店",
            text,
        )
    )


def is_low_information_knowledge_query(text: str) -> bool:
    normalized = re.sub(
        r"[\s，。！？!?、,.：:；;\"'“”‘’]",
        "",
        text,
    ).casefold()
    if normalized in {
        "武汉",
        "江城",
        "spu",
        "saig",
        "数命",
        "数命spu",
        "社区",
    }:
        return True
    return bool(
        re.fullmatch(
            r"(?:武汉|江城|spu|saig|数命|数命spu|社区)"
            r"(?:那个|这个)?(?:呢)?",
            normalized,
            re.IGNORECASE,
        )
    )


def is_generic_product_spu_query(text: str) -> bool:
    return bool(
        re.search(
            r"(?:商品|产品|物料|SKU|库存|参数|属性).{0,12}SPU|"
            r"SPU.{0,12}(?:商品|产品|物料|SKU|库存|参数|属性|设置)",
            text,
            re.IGNORECASE,
        )
    )


def is_reference_only_low_information_query(text: str) -> bool:
    normalized = re.sub(
        r"[\s，。！？!?、,.：:；;\"'“”‘’]",
        "",
        text,
    ).casefold()
    return bool(
        re.fullmatch(
            r"(?:这个|那个|这|那|它|这个东西|那个东西|"
            r"这个商品|那个商品|这个产品|那个产品|这款|那款|"
            r"这件事|这事|这个问题|那个问题)"
            r"(?:到底)?(?:是|怎么|如何|为什么|能不能|可以)?"
            r"(?:设置|弄|处理|办|做|写|用|搞|解决|操作|填|选)?",
            normalized,
            re.IGNORECASE,
        )
    )


def has_explicit_knowledge_request(text: str) -> bool:
    return bool(
        re.search(
            r"为什么|是什么|什么是|怎么理解|什么意思|指什么|具体指|"
            r"区别|关系|历史|由来|背景|文化|意义|故事|看点|"
            r"介绍|讲讲|说说|解释|怎么讲|如何理解",
            text,
            re.IGNORECASE,
        )
    )


def is_live_information_request(text: str) -> bool:
    return bool(
        re.search(
            r"天气|气温|下雨|降雨|路况|堵车|拥堵|客流|限行|"
            r"余票|还有票|票价|门票|多少钱|价格|费用|"
            r"开放时间|营业时间|开门|关门|开馆|闭馆|"
            r"(?:今天|明天|后天|现在|当前|今晚|明早).{0,12}"
            r"(?:开吗|开放|营业|关门|开门|预约|还有|能进)|"
            r"(?:几点|什么时候).{0,8}(?:开|关|结束|开始)|"
            r"预约|停车|车位|班次|时刻表|截止|公告|实时|最新",
            text,
            re.IGNORECASE,
        )
    )


def _extract_travel_cities(text: str) -> list[str]:
    return list(dict.fromkeys(_TRAVEL_CITY_PATTERN.findall(text)))


def _extract_travel_route(text: str) -> tuple[str, str] | None:
    cities = _extract_travel_cities(text)
    if len(cities) < 2:
        return None
    return cities[0], cities[-1]


def _extract_travel_time(text: str) -> str:
    match = _TRAVEL_TIME_PATTERN.search(text)
    return match.group(0) if match else ""


def _city_from_location(location: dict[str, Any] | None) -> str:
    if not isinstance(location, dict):
        return ""
    address = str(location.get("display_address") or "")
    match = _TRAVEL_CITY_PATTERN.search(address)
    return match.group(0) if match else ""


def _extract_travel_modes(text: str) -> list[str]:
    modes: list[str] = []
    if re.search(r"高铁|动车|火车|铁路|12306", text):
        modes.append("rail")
    if re.search(r"飞机|航班|机票", text):
        modes.append("flight")
    return modes


def has_generic_ticket_intent(text: str) -> bool:
    if re.search(r"门票|景区票|演出票|电影票", text):
        return False
    route = _extract_travel_route(text)
    shopping = bool(
        re.search(r"买票|订票|票价|票呢|车票|机票|最便宜|比价|便宜点", text)
    )
    comparison = bool(
        re.search(
            r"(?:买|订|查|看|比较|挑|选).{0,10}票|"
            r"票.{0,10}(?:价|便宜|合适|推荐)|票价|最便宜",
            text,
        )
    )
    compare_with_time = bool(
        route is not None
        and _TRAVEL_TIME_PATTERN.search(text)
        and re.search(
            r"便宜|划算|最快|最早|最晚|少换乘|直达|"
            r"几小时|多久|价格|票价",
            text,
        )
    )
    return (
        route is not None
        and (
            (shopping and comparison)
            or compare_with_time
        )
    )


def _utc_now() -> datetime:
    return datetime.now(timezone.utc)


def _extract_minutes(text: str) -> int | None:
    if re.search(r"半天|半日|一下午", text):
        return 180
    if re.search(r"一天|一日|全天", text):
        return 480
    hour_match = re.search(r"(\d+)\s*小时", text)
    minute_match = re.search(r"(\d+)\s*分钟", text)
    if hour_match:
        return max(30, int(hour_match.group(1)) * 60)
    chinese_hour_match = re.search(
        r"([一二两三四五六七八九十]+)\s*小时",
        text,
    )
    if chinese_hour_match:
        chinese_hours = {
            "一": 1,
            "两": 2,
            "二": 2,
            "三": 3,
            "四": 4,
            "五": 5,
            "六": 6,
            "七": 7,
            "八": 8,
            "九": 9,
            "十": 10,
        }
        value = chinese_hours.get(chinese_hour_match.group(1))
        if value is not None:
            return max(30, value * 60)
    if minute_match:
        return max(30, int(minute_match.group(1)))
    chinese = {
        "半": 30,
        "三十": 30,
        "四十": 40,
        "五十": 50,
        "六十": 60,
        "七十": 70,
        "八十": 80,
        "九十": 90,
        "一百": 100,
        "一百二": 120,
    }
    for label, value in sorted(chinese.items(), key=lambda item: -len(item[0])):
        if f"{label}分钟" in text:
            return value
    return None


def _extract_budget(text: str) -> int | None:
    patterns = (
        r"人均\s*(\d{1,5})\s*(?:元|块)?",
        r"预算\s*(\d{1,5})\s*(?:元|块)?",
        r"不超过\s*(\d{1,5})\s*(?:元|块)",
    )
    for pattern in patterns:
        match = re.search(pattern, text)
        if match:
            return int(match.group(1))
    return None


def _extract_party_size(text: str) -> int | None:
    if re.search(r"一个人|自己一个人|独自", text):
        return 1
    if re.search(r"两个人|二人|情侣|夫妻", text):
        return 2
    if re.search(r"一家三口|三口之家", text):
        return 3
    family_match = re.search(r"一家([一二三四五六七八九十两\d]+)口", text)
    if family_match:
        raw = family_match.group(1)
        chinese = {
            "两": 2,
            "二": 2,
            "三": 3,
            "四": 4,
            "五": 5,
            "六": 6,
            "七": 7,
            "八": 8,
            "九": 9,
            "十": 10,
        }
        value = int(raw) if raw.isdigit() else chinese.get(raw)
        if value is not None:
            return max(1, min(value, 30))
    match = re.search(r"(\d{1,2})\s*(?:个人|人|位)", text)
    if match:
        return max(1, min(int(match.group(1)), 30))
    return None


def _preference_values(text: str) -> list[str]:
    values: list[str] = []
    matchers = (
        ("history", r"历史|老街|建筑|近代|人文"),
        ("food", r"吃|美食|小吃|餐厅|过早|宵夜|咖啡"),
        ("scenery", r"江边|江滩|东湖|湖|夜景|看景"),
        ("photo", r"拍照|出片|打卡"),
        ("family", r"亲子|孩子|儿童|家庭"),
        ("culture", r"博物馆|文化|展览|文脉"),
    )
    for label, pattern in matchers:
        if re.search(pattern, text) and label not in values:
            values.append(label)
    return values


def _area_from_text(text: str) -> str | None:
    match = _AREA_PATTERN.search(text)
    return match.group(0) if match else None


def _start_area_from_text(text: str) -> str | None:
    for pattern in (
        r"(?:从|由)\s*([^，。,.！？!?]{1,18}?)(?:出发|开始|走)",
        r"(?:我在|我现在在|人在|当前在)\s*([^，。,.！？!?]{1,18})",
    ):
        match = re.search(pattern, text)
        if not match:
            continue
        area = _AREA_PATTERN.search(match.group(1))
        if area:
            return area.group(0)
    return None


class TaskRuntime:
    @staticmethod
    def derive(
        *,
        text: str,
        intent: str,
        previous: TaskState | None,
        location: dict[str, Any] | None,
        freshness: Freshness,
    ) -> TaskState:
        now = _utc_now()
        order_type = INTENT_TO_ORDER.get(intent, CityOrderType.GENERAL)
        same_task = previous is not None and previous.order_type == order_type
        constraints = dict(previous.constraints) if same_task else {}
        prior_constraints = dict(constraints)

        minutes = _extract_minutes(text)
        if minutes is not None:
            constraints["duration_minutes"] = minutes
        budget = _extract_budget(text)
        if budget is not None:
            constraints["budget_cny_per_person"] = budget
        party_size = _extract_party_size(text)
        if party_size is not None:
            constraints["party_size"] = party_size
        area = _area_from_text(text)
        if area:
            constraints["area"] = area
        start_area = _start_area_from_text(text)
        if start_area:
            constraints["start_area"] = start_area
        travel_route = _extract_travel_route(text)
        if travel_route:
            constraints["travel_origin"], constraints["travel_destination"] = (
                travel_route
            )
        travel_time = _extract_travel_time(text)
        if travel_time:
            constraints["travel_time"] = travel_time
        travel_modes = _extract_travel_modes(text)
        if travel_modes:
            constraints["travel_modes"] = travel_modes
        preferences = _preference_values(text)
        if preferences:
            existing = list(constraints.get("preferences") or [])
            constraints["preferences"] = list(dict.fromkeys([*existing, *preferences]))

        if re.search(r"老人|父母|长辈|爷爷|奶奶|外婆|外公", text):
            constraints["has_elderly"] = True
        if re.search(r"孩子|小孩|儿童|小朋友|宝宝|亲子", text):
            constraints["has_child"] = True
        if re.search(
            r"少走|走路.*(?:少|别太多)|不想.*走|走不动|轮椅|无障碍|"
            r"不爬坡|少爬坡",
            text,
        ):
            constraints["low_walking"] = True
        if re.search(r"不排队|别排队|少排队|避开排队|避开网红|不要网红", text):
            constraints["avoid_queue"] = True
        if re.search(
            r"下[小大中]?雨|雨天|降雨|带伞|淋雨",
            text,
        ):
            constraints["weather_sensitive"] = True

        location_available = bool(location) and freshness is Freshness.FRESH
        constraints["using_live_location"] = location_available
        if not constraints.get("travel_origin") and location_available:
            current_city = _city_from_location(location)
            if current_city:
                constraints["travel_origin"] = current_city
        travel_cities = _extract_travel_cities(text)
        if (
            len(travel_cities) == 1
            and not constraints.get("travel_destination")
            and travel_cities[0] != constraints.get("travel_origin")
        ):
            constraints["travel_destination"] = travel_cities[0]
        if not location_available:
            constraints.pop("live_area", None)

        missing_info: list[str] = []
        if order_type is CityOrderType.SHORT_ROUTE:
            if not constraints.get("duration_minutes"):
                missing_info.append("time_budget")
            if not constraints.get("start_area") and not location_available:
                missing_info.append("start_location")
        elif order_type is CityOrderType.FOOD_LEISURE:
            if not constraints.get("area") and not location_available:
                missing_info.append("area")
        elif order_type is CityOrderType.TICKET_RECOMMENDATION:
            if not (
                constraints.get("travel_origin")
                and constraints.get("travel_destination")
            ):
                missing_info.append("travel_route")
            if not constraints.get("travel_time"):
                missing_info.append("travel_time")

        change_summary: list[str] = []
        if same_task:
            labels = {
                "duration_minutes": "可用时间",
                "budget_cny_per_person": "人均预算",
                "party_size": "同行人数",
                "area": "活动区域",
                "has_elderly": "老人同行",
                "has_child": "儿童同行",
                "low_walking": "减少步行",
                "avoid_queue": "减少排队",
                "weather_sensitive": "天气约束",
            }
            for key, label in labels.items():
                before = prior_constraints.get(key)
                after = constraints.get(key)
                if before != after:
                    if before is None:
                        change_summary.append(f"新增{label}")
                    elif after is None:
                        change_summary.append(f"移除{label}")
                    else:
                        change_summary.append(f"{label}由 {before} 调整为 {after}")

        task_id = previous.task_id if same_task else f"task-{uuid4().hex[:16]}"
        revision = previous.revision + 1 if same_task else 1
        goal = previous.goal if same_task else re.sub(r"\s+", " ", text).strip()[:240]
        return TaskState(
            task_id=task_id,
            revision=revision,
            order_type=order_type,
            goal=goal,
            status=TaskStatus.PLANNING,
            constraints=constraints,
            missing_info=missing_info,
            allowed_actions=TaskRuntime.allowed_actions(order_type),
            forbidden_actions=[
                "未经确认执行外部动作",
                "代用户下单或付款",
                "把候选信息冒充实时已核验事实",
            ],
            change_summary=change_summary,
            created_at=previous.created_at if same_task else now,
            updated_at=now,
        )

    @staticmethod
    def allowed_actions(order_type: CityOrderType) -> list[str]:
        if order_type is CityOrderType.SHORT_ROUTE:
            return ["生成路线候选", "准备地图目的地入口"]
        if order_type is CityOrderType.FOOD_LEISURE:
            return ["推荐本地商户候选", "准备地图搜索入口"]
        if order_type is CityOrderType.HOTEL_RECOMMENDATION:
            return ["抓取公开住宿信息", "返回来源和现场核验边界"]
        if order_type is CityOrderType.TICKET_RECOMMENDATION:
            return ["抓取公开车次或航班信息", "返回官方核验入口"]
        if order_type in {
            CityOrderType.WUHAN_GUIDE,
            CityOrderType.COMMUNITY,
            CityOrderType.SPU_SAIG,
        }:
            return ["读取本地知识卡", "返回来源和图片"]
        if order_type is CityOrderType.CITY_SERVICE:
            return ["读取实时天气", "给出场景化建议"]
        return ["回答", "提出一个必要澄清问题"]

    @staticmethod
    def clarification_prompt(task: TaskState) -> str | None:
        missing = set(task.missing_info)
        if "start_location" in missing:
            return (
                "我还不能确认你当前的位置。你现在在哪个片区，"
                "或者想从哪个地标附近出发？"
            )
        if "time_budget" in missing:
            return "你大概有多少时间？告诉我 60、90 或 120 分钟就可以。"
        if "area" in missing:
            return "你想在哪个片区吃或逛？说一个区、地标或附近商场都可以。"
        if "travel_route" in missing:
            return (
                "我听懂了这是票务需求，但还缺出发地和目的地。"
                "你要从哪座城市到哪里？"
            )
        if "travel_time" in missing:
            origin = str(task.constraints.get("travel_origin") or "")
            destination = str(task.constraints.get("travel_destination") or "")
            route = f"{origin}到{destination}" if origin and destination else "这趟行程"
            return (
                f"我理解你要比较{route}的票，优先最低票价。"
                "还缺一个关键条件：你计划哪天出发、最晚什么时候到？"
                "确认后我再比较高铁和飞机，不会购票或付款。"
            )
        return None

    @staticmethod
    def with_status(
        task: TaskState,
        status: TaskStatus,
        *,
        delivery: dict[str, Any] | None = None,
    ) -> TaskState:
        return task.model_copy(
            update={
                "status": status,
                "delivery": delivery if delivery is not None else task.delivery,
                "updated_at": _utc_now(),
            }
        )
