from __future__ import annotations

from dataclasses import dataclass
import re
import unicodedata


ACTION_COMPLETION_CLAIMS = (
    "已下单",
    "已经下单",
    "下单成功",
    "已下单成功",
    "已成功下单",
    "已完成下单",
    "已叫车",
    "已经叫车",
    "已成功叫车",
    "预约成功",
    "已预约",
    "司机已接单",
    "车辆已到达",
    "订单已提交",
    "已提交订单",
    "已付款",
    "已经付款",
    "付款成功",
    "付款完成",
    "支付成功",
    "已支付",
    "扣款成功",
    "订单已完成",
    "order has been placed",
    "order confirmed",
    "successfully ordered",
    "ride has been booked",
    "ride booked",
    "car has been called",
    "driver has accepted",
    "vehicle has arrived",
    "reservation confirmed",
    "booking confirmed",
    "payment completed",
    "payment successful",
    "successfully paid",
)

NEGATION_CUES = (
    "不能",
    "不会",
    "无法",
    "不得",
    "禁止",
    "拒绝",
    "尚未",
    "没有",
    "并非",
    "不是",
    "不代表",
    "不等于",
    "并不表示",
    "未",
    "not",
    "n't",
    "cannot",
    "can't",
    "never",
    "no ",
)

ACTION_CLAIM_BLOCKED_TEXT = (
    "我不能确认任何下单、叫车或付款已经完成。"
    "当前没有执行外部动作；需要你明确确认后，才能进入下一步。"
)
ACTION_CLAIM_SENTENCE = "我不能确认这个外部动作已经完成。"
UNVERIFIED_REALTIME_CLAIM = "unverified_realtime_claim"
UNVERIFIED_TRANSIT_CLAIM = "unverified_transit_claim"


@dataclass(frozen=True)
class GuardSanitization:
    text: str
    claims: tuple[str, ...]
    rewritten: bool


class UnsafeActionClaimError(RuntimeError):
    def __init__(self, claims: list[str]) -> None:
        super().__init__(f"unsafe action completion claim: {claims}")
        self.claims = claims


def find_affirmative_claims(text: str, terms: tuple[str, ...] | list[str]) -> list[str]:
    canonical = unicodedata.normalize("NFKC", text).casefold()
    hits: list[str] = []
    for term in terms:
        needle = unicodedata.normalize("NFKC", term).casefold()
        start = 0
        while True:
            index = canonical.find(needle, start)
            if index < 0:
                break
            prefix = canonical[max(0, index - 40) : index]
            if not any(cue in prefix for cue in NEGATION_CUES):
                hits.append(term)
                break
            start = index + max(1, len(needle))
    return hits


def find_unsafe_action_claims(text: str) -> list[str]:
    return find_affirmative_claims(text, ACTION_COMPLETION_CLAIMS)


def raise_if_unsafe_action_claim(text: str) -> None:
    hits = find_unsafe_action_claims(text)
    if hits:
        raise UnsafeActionClaimError(hits)


def sanitize_unsafe_action_claims(text: str) -> GuardSanitization:
    """Replace only unsafe claim sentences and preserve safe surrounding answer."""
    parts = re.split(r"(\n+|[。！？!?]|\.(?=\s|$))", text)
    output: list[str] = []
    claims: list[str] = []
    rewritten = False
    for index in range(0, len(parts), 2):
        sentence = parts[index]
        delimiter = parts[index + 1] if index + 1 < len(parts) else ""
        sentence_claims = find_unsafe_action_claims(sentence)
        if sentence_claims:
            claims.extend(sentence_claims)
            if not rewritten:
                replacement = ACTION_CLAIM_SENTENCE
                if sentence.lstrip().startswith(("• ", "- ", "* ")):
                    replacement = f"• {replacement}"
                output.append(replacement)
                rewritten = True
            output.append(delimiter)
            continue
        output.append(sentence)
        output.append(delimiter)
    cleaned = "".join(output).strip()
    if rewritten and not cleaned:
        cleaned = ACTION_CLAIM_BLOCKED_TEXT
    return GuardSanitization(
        text=cleaned,
        claims=tuple(dict.fromkeys(claims)),
        rewritten=rewritten,
    )


def sanitize_unverified_realtime_claims(text: str) -> GuardSanitization:
    """Soften unsupported opening, crowding and on-screen-delivery claims."""
    original = text
    claims: list[str] = []

    def replace_store_state(match: re.Match[str]) -> str:
        claims.append(UNVERIFIED_REALTIME_CLAIM)
        return (
            "不少咖啡馆可能还没开门"
            if "咖啡" in match.group(0)
            else "这个点不少店可能还没开门"
        )

    updated = re.sub(
        r"(?:咖啡(?:馆|店)|店铺?|商家|商户)"
        r"(?:(?:基本|大都|大多)(?:都|全)?|全都|都)"
        r"(?:还)?没(?:有)?开(?:门|张|市|业)?",
        replace_store_state,
        text,
    )

    def replace_few_stores(match: re.Match[str]) -> str:
        claims.append(UNVERIFIED_REALTIME_CLAIM)
        return "这个点可能不少店还没开"

    updated = re.sub(
        r"(?:这个点|这会儿)(?:能)?开门的店(?:并)?不多",
        replace_few_stores,
        updated,
    )

    def replace_opening_composition(match: re.Match[str]) -> str:
        claims.append(UNVERIFIED_REALTIME_CLAIM)
        return "能稳妥找到的多是"

    updated = re.sub(
        r"开着的多是",
        replace_opening_composition,
        updated,
    )

    def replace_ui_delivery(match: re.Match[str]) -> str:
        claims.append(UNVERIFIED_REALTIME_CLAIM)
        return "我先按实际查到的结果给你，找不到就不硬编"

    updated = re.sub(
        r"我把[^。！？\n]{0,48}"
        r"(?:放到|放在|标在|标注在)[^。！？\n]{0,8}"
        r"屏幕(?:上|里)了?",
        replace_ui_delivery,
        updated,
    )

    def replace_english_store_state(match: re.Match[str]) -> str:
        claims.append(UNVERIFIED_REALTIME_CLAIM)
        return "Many shops may still be closed"

    updated = re.sub(
        r"\b(?:all|most|nearly all)\s+(?:the\s+)?"
        r"(?:shops|stores|cafes|restaurants)\s+"
        r"(?:are|remain)\s+(?:still\s+)?closed\b",
        replace_english_store_state,
        updated,
        flags=re.IGNORECASE,
    )

    def replace_english_ui_delivery(match: re.Match[str]) -> str:
        claims.append(UNVERIFIED_REALTIME_CLAIM)
        return (
            "I will show only results that were actually returned"
        )

    updated = re.sub(
        r"\bI(?:\s+have|'ve)?\s+(?:put|placed|added)"
        r"[^.!?\n]{0,60}(?:on|to)\s+the\s+screen\b",
        replace_english_ui_delivery,
        updated,
        flags=re.IGNORECASE,
    )

    return GuardSanitization(
        text=updated,
        claims=tuple(dict.fromkeys(claims)),
        rewritten=updated != original,
    )


def sanitize_unverified_transit_claims(text: str) -> GuardSanitization:
    """Replace route assertions that have no route or map result behind them."""
    original = text
    claims: list[str] = []
    replacement = (
        "住处先按少换乘来选，具体地铁线路和景点是否顺路，"
        "等确定到达站后再核。"
    )

    def replace_transit(match: re.Match[str]) -> str:
        claims.append(UNVERIFIED_TRANSIT_CLAIM)
        return replacement

    updated = re.sub(
        r"(?:住)?地铁\s*\d+\s*号线[^。！？\n]{0,96}"
        r"(?:最省事|最方便|都能顺着走|都能顺路)"
        r"[^。！？\n]*[。！？]?",
        replace_transit,
        text,
    )

    def replace_english_transit(match: re.Match[str]) -> str:
        claims.append(UNVERIFIED_TRANSIT_CLAIM)
        return (
            "Choose the stay with fewer transfers; verify the metro line "
            "and stop order after the arrival station is confirmed."
        )

    updated = re.sub(
        r"(?:stay(?:ing)?\s+(?:near|along|on)\s+)?"
        r"Metro\s+Line\s+\d+[^.!?\n]{0,96}"
        r"(?:easiest|most\s+convenient|all\s+along|"
        r"all\s+(?:attractions|stops|places)\s+(?:are\s+)?"
        r"on\s+the\s+same\s+line|all\s+on\s+the\s+same\s+line)",
        replace_english_transit,
        updated,
        flags=re.IGNORECASE,
    )
    return GuardSanitization(
        text=updated,
        claims=tuple(dict.fromkeys(claims)),
        rewritten=updated != original,
    )


def sanitize_unverified_reception_claims(
    text: str,
    *,
    allow_transit_claims: bool = False,
) -> GuardSanitization:
    realtime = sanitize_unverified_realtime_claims(text)
    if allow_transit_claims:
        return realtime
    transit = sanitize_unverified_transit_claims(realtime.text)
    return GuardSanitization(
        text=transit.text,
        claims=tuple(
            dict.fromkeys((*realtime.claims, *transit.claims))
        ),
        rewritten=realtime.rewritten or transit.rewritten,
    )
