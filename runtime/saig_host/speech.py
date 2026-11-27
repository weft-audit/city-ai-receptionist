from __future__ import annotations

import re
from typing import Any


MAX_SPEECH_CHARS = 72
MAX_ENGLISH_SPEECH_CHARS = 120
MAX_SPEECH_SENTENCES = 2
SAFE_SPEECH_FALLBACK = "这个我得先确认一下。"


def _clean_display_text(text: str) -> str:
    value = re.sub(
        r"(?:详见|详情见|来源[:：]?)\s*"
        r"https?://[^\s。！？，；）】]+[。.]?",
        "",
        text,
    )
    value = re.sub(r"https?://[^\s。！？，；）】]+", "", value)
    value = re.sub(r"`([^`]*)`", r"\1", value)
    value = value.replace("**", "").replace("__", "")
    lines: list[str] = []
    for raw_line in value.splitlines():
        line = raw_line.strip()
        if not line:
            continue
        if line.startswith(("- ", "* ", "> ", "#")):
            line = line.lstrip("-* >#").strip()
        lines.append(line)
    return " ".join(lines).strip()


def _first_sentence(text: str) -> str:
    parts = [
        part.strip()
        for part in re.split(r"(?<=[。！？!?])", text)
        if part.strip()
    ]
    return parts[0] if parts else text.strip()


def _complete_sentences(
    text: str,
    limit: int,
    *,
    english: bool = False,
) -> str:
    pattern = r"[^.!?]+[.!?]?" if english else r"[^。！？!?]+[。！？!?]?"
    sentences: list[str] = []
    for raw in re.findall(pattern, text):
        sentence = raw.strip()
        if not sentence:
            continue
        ending = r"[.!?]$" if english else r"[。！？!?]$"
        if not re.search(ending, sentence):
            sentence = f"{sentence}." if english else f"{sentence}。"
        separator = " " if english else ""
        projected = separator.join((*sentences, sentence))
        if len(projected) > limit and sentences:
            break
        if len(projected) > limit and not sentences:
            clauses = re.split(r"[,;]" if english else r"[，；]", sentence)
            first = ""
            for clause in clauses:
                clean = clause.strip()
                if not clean:
                    continue
                candidate = (
                    clean
                    if not first
                    else f"{first}{', ' if english else '，'}{clean}"
                )
                if len(candidate) > limit and first:
                    break
                first = candidate
            if not first:
                first = sentence[: max(1, limit - 1)].rstrip()
            if not re.search(ending, first):
                first = f"{first}." if english else f"{first}。"
            return first
        sentences.append(sentence)
        if len(sentences) >= MAX_SPEECH_SENTENCES:
            break
    return (" " if english else "").join(sentences).strip()


def project_speech_text(
    intent: str,
    display_text: str,
    plan: dict[str, Any] | None = None,
    *,
    language_mode: str = "zh-CN",
) -> str:
    if language_mode == "en":
        if intent == "route":
            if plan is None:
                return "Turn on location first. I will plan the route."
            minutes = int(plan.get("estimated_total_minutes", 0) or 0)
            stops = plan.get("stops") or []
            first_stop = str(stops[0].get("name", "the first stop")) if stops else "the first stop"
            return f"About {minutes} minutes. Start with {first_stop}."
        if intent == "identity":
            return "I am your city AI receptionist."
        if intent == "community":
            return "The Shuming community focuses on real orders and delivery."
        if intent == "spu_saig":
            return "SPU is about judgment, AI and taking responsibility."
        if intent == "wuhan":
            return "Wuhan is shaped by its rivers and three historic towns."
        cleaned_en = _clean_display_text(display_text)
        if not cleaned_en:
            return "Let me verify that first."
        return _complete_sentences(
            cleaned_en,
            MAX_ENGLISH_SPEECH_CHARS,
            english=True,
        )
    if intent == "route":
        if plan is None:
            return "先开定位，我马上排路线。"
        minutes = int(plan.get("estimated_total_minutes", 0) or 0)
        available = int(plan.get("available_minutes", minutes) or minutes)
        stops = plan.get("stops") or []
        first_stop = str(stops[0].get("name", "第一站")) if stops else "第一站"
        if available == minutes:
            return f"约{minutes}分钟，先走{first_stop}。"
        return f"按{available}分钟排，预计约{minutes}分钟，先走{first_stop}。"

    if intent == "identity":
        return "我是你的城市 AI 接待员。"

    if intent == "community":
        return "数命社区在智民里和光谷，重点是订单和交付。"

    if intent == "spu_saig":
        return "SPU 重在判断、AI 和承担结果。"

    if intent == "wuhan":
        return "武汉先看两江三镇和汉口老街。"

    cleaned = _clean_display_text(display_text)
    if not cleaned:
        return SAFE_SPEECH_FALLBACK

    if intent == "plan_followup":
        followup = re.search(
            r"第\s*([一二三四五六七八九十0-9]+)\s*站是"
            r"[“\"']?([^”\"'，。！？；]+)",
            cleaned,
        )
        if followup:
            return f"第{followup.group(1)}站是{followup.group(2).strip()}。"

    return _complete_sentences(cleaned, MAX_SPEECH_CHARS)
