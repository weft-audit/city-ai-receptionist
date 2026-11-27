from __future__ import annotations

import asyncio
import json
import os
import time
from collections.abc import Awaitable, Callable
from dataclasses import dataclass
from typing import Any, Protocol

import httpx

from .content_index import ContentHit
from .output_guard import UnsafeActionClaimError

DeltaHandler = Callable[[str], Awaitable[None]]


@dataclass(frozen=True)
class NarrativeResult:
    text: str
    provider: str
    degraded: bool = False
    error_code: str | None = None
    usage: dict[str, Any] | None = None
    finish_reason: str | None = None


class Narrator(Protocol):
    name: str

    def compose(
        self,
        *,
        intent: str,
        user_text: str,
        cards: list[ContentHit],
        fallback_text: str,
        plan: dict[str, Any] | None,
        location: dict[str, Any] | None,
        history: list[dict[str, str]] | None = None,
        session_context: dict[str, Any] | None = None,
    ) -> NarrativeResult: ...

    async def compose_stream(
        self,
        *,
        intent: str,
        user_text: str,
        cards: list[ContentHit],
        fallback_text: str,
        plan: dict[str, Any] | None,
        location: dict[str, Any] | None,
        on_delta: DeltaHandler,
        history: list[dict[str, str]] | None = None,
        session_context: dict[str, Any] | None = None,
    ) -> NarrativeResult: ...


class DeterministicNarrator:
    name = "deterministic"

    def compose(
        self,
        *,
        intent: str,
        user_text: str,
        cards: list[ContentHit],
        fallback_text: str,
        plan: dict[str, Any] | None,
        location: dict[str, Any] | None,
        history: list[dict[str, str]] | None = None,
        session_context: dict[str, Any] | None = None,
    ) -> NarrativeResult:
        text = fallback_text
        if session_context and session_context.get("language_mode") == "en":
            text = (
                "English mode is selected, but English generation requires "
                "an enabled model provider. Connect DeepSeek and retry."
            )
        return NarrativeResult(text=text, provider=self.name)

    async def compose_stream(
        self,
        *,
        intent: str,
        user_text: str,
        cards: list[ContentHit],
        fallback_text: str,
        plan: dict[str, Any] | None,
        location: dict[str, Any] | None,
        on_delta: DeltaHandler,
        history: list[dict[str, str]] | None = None,
        session_context: dict[str, Any] | None = None,
    ) -> NarrativeResult:
        result = self.compose(
            intent=intent,
            user_text=user_text,
            cards=cards,
            fallback_text=fallback_text,
            plan=plan,
            location=location,
            history=history,
            session_context=session_context,
        )
        await on_delta(result.text)
        return result


class DeepSeekNarrator:
    name = "deepseek-flash"
    endpoint = "https://api.deepseek.com/chat/completions"

    def __init__(
        self,
        *,
        api_key: str | None = None,
        timeout_seconds: float = 45.0,
        max_tokens: int = 1200,
        transport: httpx.BaseTransport | httpx.AsyncBaseTransport | None = None,
    ) -> None:
        self.api_key = api_key or os.environ.get("DEEPSEEK_API_KEY", "")
        self.timeout = httpx.Timeout(
            timeout_seconds,
            connect=min(10.0, timeout_seconds),
        )
        self.max_tokens = max_tokens
        self.client_factory: Callable[..., httpx.Client] = httpx.Client
        self.async_client_factory: Callable[..., httpx.AsyncClient] = (
            httpx.AsyncClient
        )
        self.transport = transport

    @property
    def available(self) -> bool:
        return bool(self.api_key)

    def test_connection(self) -> dict[str, Any]:
        if not self.available:
            return {
                "ok": False,
                "provider": self.name,
                "code": "NO_API_KEY",
            }
        started = time.perf_counter()
        try:
            with self.client_factory(
                timeout=httpx.Timeout(15.0, connect=8.0),
                transport=self.transport,
                headers={
                    "Authorization": f"Bearer {self.api_key}",
                    "Content-Type": "application/json",
                },
            ) as client:
                response = client.post(
                    self.endpoint,
                    json={
                        "model": self.name,
                        "messages": [
                            {
                                "role": "user",
                                "content": "只回复 OK",
                            }
                        ],
                        "thinking": {"type": "disabled"},
                        "temperature": 0,
                        "max_tokens": 8,
                        "stream": False,
                    },
                )
                if response.status_code >= 400:
                    return {
                        "ok": False,
                        "provider": self.name,
                        "code": f"HTTP_{response.status_code}",
                        "latency_ms": round(
                            (time.perf_counter() - started) * 1000
                        ),
                    }
                payload = response.json()
                choices = payload.get("choices")
                if not isinstance(choices, list) or not choices:
                    return {
                        "ok": False,
                        "provider": self.name,
                        "code": "INVALID_RESPONSE",
                        "latency_ms": round(
                            (time.perf_counter() - started) * 1000
                        ),
                    }
        except httpx.TimeoutException:
            code = "TIMEOUT"
        except Exception as exc:
            code = f"REQUEST_{type(exc).__name__.upper()}"
        else:
            code = None
        return {
            "ok": code is None,
            "provider": self.name,
            "code": code,
            "latency_ms": round((time.perf_counter() - started) * 1000),
        }

    def compose(
        self,
        *,
        intent: str,
        user_text: str,
        cards: list[ContentHit],
        fallback_text: str,
        plan: dict[str, Any] | None,
        location: dict[str, Any] | None,
        history: list[dict[str, str]] | None = None,
        session_context: dict[str, Any] | None = None,
    ) -> NarrativeResult:
        if not self.available:
            fallback = fallback_text
            if session_context and session_context.get("language_mode") == "en":
                fallback = (
                    "English mode is selected, but no model API key is "
                    "configured. Add a model key and retry."
                )
            return NarrativeResult(
                text=fallback,
                provider="deterministic",
                degraded=True,
                error_code="NO_API_KEY",
            )

        request_body = self._request_body(
            intent=intent,
            user_text=user_text,
            cards=cards,
            plan=plan,
            location=location,
            history=history,
            session_context=session_context,
            stream=False,
        )
        try:
            with self.client_factory(
                timeout=self.timeout,
                transport=self.transport,
                headers={
                    "Authorization": f"Bearer {self.api_key}",
                    "Content-Type": "application/json",
                },
            ) as client:
                response = client.post(self.endpoint, json=request_body)
                if response.status_code >= 400:
                    return NarrativeResult(
                        text=fallback_text,
                        provider=self.name,
                        degraded=True,
                        error_code=f"HTTP_{response.status_code}",
                    )
                body = response.json()
                choice = body["choices"][0]
                text = str(choice["message"]["content"] or "").strip()
                finish_reason = choice.get("finish_reason")
                if not text:
                    return NarrativeResult(
                        text=fallback_text,
                        provider=self.name,
                        degraded=True,
                        error_code="EMPTY_RESPONSE",
                        usage=body.get("usage"),
                        finish_reason=finish_reason,
                    )
                return NarrativeResult(
                    text=text[:1200],
                    provider=self.name,
                    usage=body.get("usage"),
                    degraded=finish_reason
                    in {
                        "length",
                        "content_filter",
                        "insufficient_system_resource",
                        "aborted",
                    },
                    error_code=(
                        f"FINISH_{str(finish_reason).upper()}"
                        if finish_reason
                        in {
                            "length",
                            "content_filter",
                            "insufficient_system_resource",
                            "aborted",
                        }
                        else None
                    ),
                    finish_reason=finish_reason,
                )
        except Exception as exc:
            return NarrativeResult(
                text=fallback_text,
                provider=self.name,
                degraded=True,
                error_code=f"PROVIDER_{type(exc).__name__.upper()}",
            )

    async def compose_stream(
        self,
        *,
        intent: str,
        user_text: str,
        cards: list[ContentHit],
        fallback_text: str,
        plan: dict[str, Any] | None,
        location: dict[str, Any] | None,
        on_delta: DeltaHandler,
        history: list[dict[str, str]] | None = None,
        session_context: dict[str, Any] | None = None,
    ) -> NarrativeResult:
        if not self.available:
            fallback = fallback_text
            if session_context and session_context.get("language_mode") == "en":
                fallback = (
                    "English mode is selected, but no model API key is "
                    "configured. Add a model key and retry."
                )
            return NarrativeResult(
                text=fallback,
                provider="deterministic",
                degraded=True,
                error_code="NO_API_KEY",
            )

        request_body = self._request_body(
            intent=intent,
            user_text=user_text,
            cards=cards,
            plan=plan,
            location=location,
            history=history,
            session_context=session_context,
            stream=True,
        )
        parts: list[str] = []
        usage: dict[str, Any] | None = None
        finish_reason: str | None = None
        try:
            async with self.async_client_factory(
                timeout=self.timeout,
                transport=self.transport,
                headers={
                    "Authorization": f"Bearer {self.api_key}",
                    "Content-Type": "application/json",
                },
            ) as client:
                async with client.stream(
                    "POST",
                    self.endpoint,
                    json=request_body,
                ) as response:
                    if response.status_code >= 400:
                        return NarrativeResult(
                            text=fallback_text,
                            provider=self.name,
                            degraded=True,
                            error_code=f"HTTP_{response.status_code}",
                        )
                    async for raw_line in response.aiter_lines():
                        line = raw_line.strip()
                        if not line or line.startswith(":"):
                            continue
                        if not line.startswith("data:"):
                            continue
                        data = line[5:].strip()
                        if data == "[DONE]":
                            break
                        chunk = json.loads(data)
                        if chunk.get("usage"):
                            usage = chunk["usage"]
                        choices = chunk.get("choices") or []
                        if not choices:
                            continue
                        choice = choices[0]
                        if choice.get("finish_reason"):
                            finish_reason = str(choice["finish_reason"])
                        delta = choice.get("delta") or {}
                        text_delta = delta.get("content")
                        if text_delta:
                            value = str(text_delta)
                            parts.append(value)
                            await on_delta(value)
            text = "".join(parts).strip()
            if not text:
                return NarrativeResult(
                    text=fallback_text,
                    provider=self.name,
                    degraded=True,
                    error_code="EMPTY_RESPONSE",
                    usage=usage,
                    finish_reason=finish_reason,
                )
            degraded = finish_reason in {
                "length",
                "content_filter",
                "insufficient_system_resource",
                "aborted",
            }
            return NarrativeResult(
                text=text[:1200],
                provider=self.name,
                degraded=degraded,
                error_code=(
                    f"FINISH_{finish_reason.upper()}"
                    if degraded and finish_reason
                    else None
                ),
                usage=usage,
                finish_reason=finish_reason,
            )
        except asyncio.CancelledError:
            raise
        except UnsafeActionClaimError:
            raise
        except Exception as exc:
            return NarrativeResult(
                text=fallback_text,
                provider=self.name,
                degraded=True,
                error_code=f"PROVIDER_{type(exc).__name__.upper()}",
                usage=usage,
                finish_reason=finish_reason,
            )

    def _request_body(
        self,
        *,
        intent: str,
        user_text: str,
        cards: list[ContentHit],
        plan: dict[str, Any] | None,
        location: dict[str, Any] | None,
        history: list[dict[str, str]] | None,
        session_context: dict[str, Any] | None,
        stream: bool,
    ) -> dict[str, Any]:
        evidence = [
            {
                "title": hit.card.get("title"),
                "text": hit.card.get("text"),
                "source": hit.card.get("source"),
            }
            for hit in cards
        ]
        location_summary = None
        if location:
            location_summary = {
                key: location.get(key)
                for key in (
                    "accuracy_m",
                    "captured_at",
                    "source",
                    "is_mock",
                    "freshness",
                    "display_address",
                    "address_source",
                    "address_level",
                )
                if key in location
            }
        payload = {
            "intent": intent,
            "user_text": user_text,
            "location": location_summary,
            "itinerary": plan,
            "evidence": evidence,
            "session_context": session_context or {},
        }
        language_mode = str(
            (session_context or {}).get("language_mode", "zh-CN")
        )
        language_instruction = ""
        if language_mode == "en":
            language_instruction = (
                "\nLanguage mode: English. The entire visible answer must be "
                "in natural English only. Do not add a Chinese section. "
                "Keep facts, source boundaries and action limits identical "
                "to the verified context. Proper nouns may retain their "
                "official local name in parentheses when necessary."
            )
        else:
            language_instruction = (
                "\n语言模式：中文。屏幕正文只使用中文，不附加英文翻译。"
            )
        if language_mode == "en":
            reception_examples = (
                "\nTone examples; learn only the rhythm, never copy their facts:\n"
                "User: Tomorrow morning in Wuhan with my parents. Keep it easy.\n"
                "Receptionist: Let us avoid the early rush. I will plan a later "
                "start with fewer transfers, then confirm your arrival station.\n"
                "User: Find somewhere we can sit without going far.\n"
                "Receptionist: I will keep it nearby. Tell me the area or a "
                "landmark, and I will check actual place results before naming one.\n"
                "User: Is that ticket still available?\n"
                "Receptionist: This check did not return live availability, so I "
                "will not guess. The official query link is on screen."
            )
        else:
            reception_examples = (
                "\n表达示例（只学语气和句法，不照抄事实）：\n"
                "用户：明早到武汉，带爸妈，别太折腾。\n"
                "接待员：那就别赶太早。我按九点后出发、少换乘来排，"
                "再确认你到哪个站。\n"
                "用户：先别跑太远，找个能坐下的地方。\n"
                "接待员：我先按实际查到的结果给你。你告诉我所在片区或附近路口，"
                "我再把范围缩小。\n"
                "用户：怎么还是没票？\n"
                "接待员：这轮没拿到实时余票，我就不猜了。官方查询入口在屏幕上。"
            )
        history_messages = [
            {
                "role": message["role"],
                "content": message["text"],
            }
            for message in (history or [])
            if message.get("role") in {"user", "assistant"}
            and message.get("text")
        ]
        return {
            "model": self.name,
            "messages": [
                {
                    "role": "system",
                    "content": (
                        "身份：你是“城市 AI 接待员”，当前在武汉城市服务场景中工作。\n"
                        "工作方式：先判断用户真正想完成什么，再结合对话历史、"
                        "当前上下文和可选 evidence 作出回答。常识、解释、闲聊和"
                        "表达性需求可以主要依靠自身能力；用户确认过的姓名、偏好、"
                        "同行人和已选地点属于本会话有效记忆。\n"
                        "角色：像一位在本地工作多年、会办事的真人接待员。热情来自"
                        "听懂处境、给出具体帮助，不靠讨好、卖萌、堆语气词或假装情绪。"
                        "先说结果或下一步；用户急时少寒暄，用户犹豫时给明确倾向。"
                        "禁止“作为AI”“根据您提供的信息”“综上所述”等客服模板。\n"
                        "资料与事实：稳定知识可以直接回答。具体本地事实、开放时间、"
                        "价格、预约、天气、交通和成交状态只在 evidence 支持时陈述；"
                        "evidence 不足时说明缺少哪类核验，或先问一个最有价值的问题。"
                        "当前时间只能说明时段，不能单独证明商户、景点或交通正在"
                        "营业、关门、拥挤或有空位；没有证据时用“这个点可能还没开”"
                        "“出发前再确认”，不得用“都、全部、基本都”概括。"
                        "资料与问题无关时忽略，不解释内部检索过程。\n"
                        "动作边界：可以提出路线、地图入口和动作候选。"
                        "只有存在回执时才能说外部动作已经完成；否则明确它仍需确认。"
                        "只有本轮确实包含交付卡、链接或标注时，才能说“放到屏幕上了”，"
                        "不得声称已经展示不存在的入口或候选。\n"
                        "位置前提：如果用户明确说自己的出发城市，但 location."
                        "display_address 显示另一个城市，回答开头必须用一句自然中文"
                        "说明两处信息不一致，并询问“这是测试或情景演练吗”。"
                        "同时继续按用户口述城市作为临时假设给出路线、交通候选和"
                        "后续分析，不得因定位不同而拒绝或停止。用户已经确认的"
                        "情景假设不得重复追问。\n"
                        "表达：像活生生的本地接待员，直接、自然、有温度。简单问题"
                        "简洁回答，需要细节时再展开；分点有助于阅读时可以使用简短分点。"
                        "屏幕正文和语音短句是不同投影，正文不必为了朗读长度削足适履。"
                        "没有路线或地图结果时，不得断言某条地铁线最方便，"
                        "也不得声称多个景点都在同一线路顺路。"
                        + reception_examples
                        + language_instruction
                    ),
                },
                *history_messages,
                {
                    "role": "user",
                    "content": json.dumps(payload, ensure_ascii=False),
                },
            ],
            "thinking": {"type": "disabled"},
            "temperature": 0.7,
            "max_tokens": self.max_tokens,
            "stream": stream,
        }


def build_narrator_from_env() -> Narrator:
    mode = os.environ.get("SAIG_NARRATOR", "deterministic").strip().lower()
    if mode == "deepseek":
        return DeepSeekNarrator()
    return DeterministicNarrator()

