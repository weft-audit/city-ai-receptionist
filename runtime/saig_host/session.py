from __future__ import annotations

import asyncio
import json
import re
from contextlib import suppress
from collections.abc import Awaitable, Callable
from dataclasses import dataclass, replace
from hashlib import sha256
from datetime import datetime, timezone
from pathlib import Path
from threading import RLock
from typing import Any
from uuid import uuid4
from zoneinfo import ZoneInfo

from .action_gateway import ActionGateway
from .audit_runtime import AuditRunContext, AuditRuntime, AuditRuntimeError
from .city_services import CityServiceClient, CityServiceError
from .content_index import ContentIndex, ContentHit, normalize
from .contracts import (
    AffectSignal,
    CityOrderType,
    ClientEvent,
    ClientEventType,
    Freshness,
    LocationSnapshot,
    ExecutionProcess,
    ProcessStep,
    ProcessStepStatus,
    ServerEvent,
    ServerEventType,
    SessionState,
    SessionView,
    TaskState,
    TaskStatus,
)
from .conversation import ConversationMemory
from .domestic_images import DomesticImageError, DomesticImageRetriever
from .hybrid_retrieval import retrieve_hybrid, should_retrieve_knowledge
from .ledger import Ledger
from .location_premise import (
    LocationPremiseAssessment,
    assess_location_premise,
    extract_stated_destination_city,
    is_location_assumption_confirmation,
)
from .narrator import DeterministicNarrator, NarrativeResult, Narrator
from .output_guard import (
    ACTION_CLAIM_BLOCKED_TEXT,
    UnsafeActionClaimError,
    find_unsafe_action_claims,
    raise_if_unsafe_action_claim,
    sanitize_unverified_reception_claims,
    sanitize_unsafe_action_claims,
)
from .planner import RoutePlanner
from .presentation import normalize_display_text
from .rail_fares import RailFareClient, RailFareError
from .semantic_retrieval import SemanticKnowledgeIndex
from .session_store import SessionStore
from .speech import SAFE_SPEECH_FALLBACK, project_speech_text
from .state_lock import StateDirectoryLock
from .task_runtime import (
    ORDER_LABELS,
    TaskRuntime,
    has_generic_ticket_intent,
    has_explicit_knowledge_request,
    is_action_request,
    is_incomplete_utterance,
    is_generic_product_spu_query,
    is_live_information_request,
    is_low_information_knowledge_query,
)
from .web_search import (
    WebSearchController,
    WebSearchTrace,
    requires_web_result,
    should_use_web_search,
    web_search_card,
    web_search_query,
)

MAX_WEB_CARDS = 2
_EXACT_KNOWLEDGE_ENTITIES = (
    "黄鹤楼",
    "东湖",
    "湖北省博物馆",
    "江汉关",
    "江汉路",
    "黎黄陂路",
    "巴公房子",
    "智民里",
    "光谷创新天地",
    "汉口老街",
    "昙华林",
    "长江大桥",
    "晴川阁",
    "龟山",
    "蛇山",
    "汉口水塔",
)


def asks_for_knowledge_context(text: str) -> bool:
    return bool(
        re.search(
            r"是什么|为什么|怎么|如何|哪|哪些|多少|多久|"
            r"介绍|讲讲|说说|聊聊|解释|了解|推荐|看看|告诉我|带我|"
            r"值得|好玩|好吃|景点|旅游|攻略|怎么样|有什么|有啥",
            text,
        )
    )


def _is_web_freshness_goal(text: str) -> bool:
    return bool(
        re.search(
            r"最新|新闻|实时|刚刚|公告|当前价格|"
            r"今天.*(?:新闻|发生|活动)",
            text,
        )
    )


def _display_order_label(task: TaskState) -> str:
    label = ORDER_LABELS[task.order_type]
    if (
        task.order_type
        not in {
            CityOrderType.HOTEL_RECOMMENDATION,
            CityOrderType.TICKET_RECOMMENDATION,
        }
        and _is_web_freshness_goal(task.goal)
    ):
        return "联网检索"
    return label


def _has_exact_knowledge_entity(content: ContentIndex, text: str) -> bool:
    normalized = normalize(text)
    if not normalized:
        return False
    if any(
        normalize(str(value)) == normalized
        for card in content.cards
        for value in [
            *card.get("keywords", []),
            *card.get("aliases", []),
        ]
    ):
        return True
    return any(
        normalize(value) in normalized
        for value in _EXACT_KNOWLEDGE_ENTITIES
    )


def _now() -> datetime:
    return datetime.now(timezone.utc)


def _current_time_context(now: datetime | None = None) -> dict[str, Any]:
    current = now or _now()
    if current.tzinfo is None:
        current = current.replace(tzinfo=timezone.utc)
    shanghai = current.astimezone(ZoneInfo("Asia/Shanghai"))
    weekdays_zh = [
        "星期一", "星期二", "星期三", "星期四",
        "星期五", "星期六", "星期日",
    ]
    weekdays_en = [
        "Monday", "Tuesday", "Wednesday", "Thursday",
        "Friday", "Saturday", "Sunday",
    ]
    months_en = [
        "January", "February", "March", "April", "May", "June",
        "July", "August", "September", "October", "November", "December",
    ]
    weekday_index = shanghai.weekday()
    local_date = shanghai.strftime("%Y-%m-%d")
    local_time = shanghai.strftime("%H:%M:%S")
    weekday_zh = weekdays_zh[weekday_index]
    weekday_en = weekdays_en[weekday_index]
    return {
        "epoch_ms": int(current.timestamp() * 1000),
        "iso_utc": current.astimezone(timezone.utc)
        .isoformat(timespec="seconds")
        .replace("+00:00", "Z"),
        "timezone": "Asia/Shanghai",
        "local_date": local_date,
        "local_time": local_time,
        "weekday_zh": weekday_zh,
        "weekday_en": weekday_en,
        "display_zh": (
            f"{shanghai.year}年{shanghai.month}月{shanghai.day}日 "
            f"{weekday_zh} {local_time}（Asia/Shanghai）"
        ),
        "display_en": (
            f"{months_en[shanghai.month - 1]} {shanghai.day}, "
            f"{shanghai.year}, {weekday_en}, {local_time} "
            "(Asia/Shanghai)"
        ),
    }


def _time_answer(context: dict[str, Any], language_mode: str) -> str:
    if language_mode == "en":
        return (
            f"It is {context['display_en']}. "
            "This value comes from the Host device clock."
        )
    return (
        f"现在是 {context['display_zh']}。"
        "时间来自当前设备时钟。"
    )


@dataclass(frozen=True)
class GenerationContext:
    generation_id: str
    intent: str
    user_text: str
    cards: list[ContentHit]
    fallback_text: str
    plan: dict[str, Any] | None
    proposal: dict[str, Any] | None
    location: dict[str, Any] | None
    history: list[dict[str, str]]
    session_context: dict[str, Any]
    completion_suffix: str = ""
    skip_model: bool = False
    service_result: dict[str, Any] | None = None
    task: TaskState | None = None
    audit_context: AuditRunContext | None = None
    language_mode: str = "zh-CN"
    bilingual_enabled: bool = False
    location_confirmation: str = ""


class Session:
    def __init__(
        self,
        session_id: str,
        content: ContentIndex,
        planner: RoutePlanner,
        actions: ActionGateway,
        ledger: Ledger,
        narrator: Narrator,
        state_store: SessionStore,
        services: CityServiceClient,
        image_retriever: DomesticImageRetriever | None = None,
        restored_notice: str | None = None,
        max_media: int = 2,
        web_search: WebSearchController | None = None,
        rail_fares: RailFareClient | None = None,
    ) -> None:
        self.session_id = session_id
        self.content = content
        self.planner = planner
        self.actions = actions
        self.ledger = ledger
        self.audit = AuditRuntime(ledger, session_id)
        self.narrator = narrator
        self.state_store = state_store
        self.services = services
        self.web_search = web_search
        self.rail_fares = rail_fares
        self.image_retriever = image_retriever
        self.max_media = max(1, min(int(max_media), 3))
        self.restored_notice = restored_notice
        self.language_mode = "zh-CN"
        self.bilingual_enabled = False
        self.state = SessionState.IDLE
        self.created_at = _now()
        self.updated_at = self.created_at
        self.location: LocationSnapshot | None = None
        self.freshness = Freshness.UNKNOWN
        self.pending_action: dict[str, Any] | None = None
        self.pending_location_assumption_city = ""
        self.confirmed_location_assumption_city = ""
        self.receipts: dict[str, dict[str, Any]] = {}
        self.last_checkpoint_id: str | None = None
        self.last_plan: dict[str, Any] | None = None
        self.last_places: list[dict[str, Any]] = []
        self.task: TaskState | None = None
        self.last_audit_summary: dict[str, Any] | None = None
        self.active_generation_id: str | None = None
        self._active_generation_chars = 0
        self._active_audit_context: AuditRunContext | None = None
        self.last_client_seq = 0
        self.conversation = ConversationMemory()
        self.semantic_index = SemanticKnowledgeIndex(content)
        self._event_sequence = ledger.last_sequence()
        self._lock = RLock()

    def view(self) -> SessionView:
        return SessionView(
            session_id=self.session_id,
            state=self.state,
            created_at=self.created_at,
            updated_at=self.updated_at,
            location=self.location.model_dump(mode="json") if self.location else None,
            last_checkpoint_id=self.last_checkpoint_id,
            pending_action=self.pending_action,
            last_plan=self.last_plan,
            task=self.task,
            audit=self.last_audit_summary,
            restored_notice=self.restored_notice,
            bilingual_enabled=self.bilingual_enabled,
            language_mode=self.language_mode,
        )

    def _prepare_location_premise(
        self,
        text: str,
    ) -> LocationPremiseAssessment:
        if is_location_assumption_confirmation(
            text,
            self.pending_location_assumption_city,
        ):
            self.confirmed_location_assumption_city = (
                self.pending_location_assumption_city
            )
            self.pending_location_assumption_city = ""
        address = (
            str(self.location.display_address or "")
            if self.location is not None
            else ""
        )
        assessment = assess_location_premise(
            text,
            address,
            self.confirmed_location_assumption_city,
            self.language_mode,
        )
        if assessment.status == "CONFLICT":
            self.pending_location_assumption_city = assessment.stated_city
        return assessment

    def begin_stream_user_message(self, event: ClientEvent) -> GenerationContext:
        with self._lock:
            if self.pending_action is not None:
                self.audit.cancel_permission(
                    self.pending_action,
                    reason_code="TASK_MESSAGE_SUPERSEDED",
                )
            self._record_inbound(event)
            text = str(event.payload.get("text", "")).strip()
            if not text:
                raise ValueError("用户消息为空。")
            self.language_mode = self._language_mode_from_payload(
                event.payload, self.language_mode
            )
            self.bilingual_enabled = self.language_mode == "bilingual"
            location_premise = self._prepare_location_premise(text)

            conversation_history = self.conversation.snapshot()
            session_context = self._narrator_session_context()
            session_context["location_premise"] = {
                "status": location_premise.status,
                "stated_city": location_premise.stated_city,
                "current_city": location_premise.current_city,
                "current_region": location_premise.current_region,
            }
            self.pending_action = None
            self.state = SessionState.THINKING
            previous_task = self.task
            intent = self._classify_intent(text)
            task = TaskRuntime.derive(
                text=text,
                intent=intent,
                previous=previous_task,
                location=self._narrator_location_summary(),
                freshness=self.freshness,
            )
            self.task = task
            cards = self._knowledge_hits_for_turn(text, intent)
            if intent in {"time", "ticket_followup"}:
                cards = []
            web_result_required = requires_web_result(text, intent)
            if web_result_required:
                cards = []
            plan: dict[str, Any] | None = None
            proposal: dict[str, Any] | None = None
            completion_suffix = ""
            skip_model = False
            service_result: dict[str, Any] | None = None
            rail_turn_handled = False
            clarification = self._clarification_prompt(text, intent, task)

            if clarification is not None:
                fallback_text = clarification
                skip_model = True
                self.task = TaskRuntime.with_status(
                    task,
                    TaskStatus.COLLECTING,
                )
            elif intent == "time":
                fallback_text = _time_answer(
                    session_context["current_time"],
                    self.language_mode,
                )
                skip_model = True
            elif intent == "route":
                minutes = int(task.constraints.get("duration_minutes") or 90)
                previous_route_id = None
                if (
                    previous_task is not None
                    and previous_task.task_id == task.task_id
                    and self.last_plan is not None
                    and plan is None
                    and not (
                        task.constraints.get("area")
                        and task.constraints.get("area")
                        != previous_task.constraints.get("area")
                    )
                ):
                    previous_route_id = str(
                        self.last_plan.get("route_id") or ""
                    ) or None
                plan = self.planner.build(
                    minutes,
                    text,
                    route_id=previous_route_id,
                    origin=str(task.constraints.get("start_area") or "") or None,
                    constraints=task.constraints,
                )
                if task.change_summary:
                    plan["change_summary"] = list(task.change_summary)
                    plan["previous_route_id"] = previous_route_id
                if task.constraints:
                    plan["constraints"] = dict(task.constraints)
                proposal = self.actions.propose_ride(
                    self._route_destination(plan)
                )
                fallback_text = self._route_answer(plan, cards, proposal)
                if self.location is not None and self.freshness is Freshness.FRESH:
                    care = self.services.care_hint(
                        location=self._narrator_location_summary(),
                        weather=self.services.cached_weather(),
                        intent="route",
                    )
                    if care["text"]:
                        service_result = {
                            "kind": "care",
                            "care_text": care["text"],
                            "care_trigger": care["trigger"],
                        }
                        fallback_text = f"{fallback_text} {care['text']}"
                if proposal is not None:
                    completion_suffix = (
                        "\n\n如果你同意，我可以准备地图目的地入口；"
                        "第三方打车、价格和支付仍由你确认。"
                        f"\n\n待确认动作：{proposal['preview']}"
                    )
                    self.task = TaskRuntime.with_status(
                        task,
                        TaskStatus.WAITING_CONFIRMATION,
                    )
                else:
                    self.task = TaskRuntime.with_status(
                        task,
                        TaskStatus.COMPLETE,
                    )
            elif intent == "plan_followup" and self.last_plan:
                fallback_text = self._followup_plan_answer(text, self.last_plan)
            elif intent == "place_followup" and self.last_places:
                fallback_text = self._places_followup_answer(text, self.last_places)
                skip_model = True
            elif intent == "weather":
                try:
                    service_result = self.services.weather(
                        text=text,
                        location=self._narrator_location_summary(),
                    )
                    care_text = self._attach_care(
                        service_result,
                        "weather",
                        service_result,
                    )
                    fallback_text = f"{self._weather_answer(service_result)}{care_text}"
                except CityServiceError:
                    fallback_text = "天气插件暂时没有拿到实时数据，稍后再试一次。"
                skip_model = True
            elif intent == "local_places":
                try:
                    service_result = self.services.local_places(
                        text=text,
                        location=self._narrator_location_summary(),
                    )
                    self.last_places = list(service_result.get("items") or [])
                    care_text = self._attach_care(
                        service_result,
                        "local_places",
                        self.services.cached_weather(service_result["scope"]),
                        lead_speech=project_speech_text(
                            "local_places",
                            self._places_answer(service_result),
                        ),
                    )
                    fallback_text = f"{self._places_answer(service_result)}{care_text}"
                except CityServiceError:
                    fallback_text = "商户目录暂时没有可用的匹配结果，换个区域或品类再试试。"
                skip_model = True
            elif intent == "tickets":
                rail_outcome = self._rail_fare_turn(task, text)
                if rail_outcome is not None:
                    (
                        rail_turn_handled,
                        service_result,
                        fallback_text,
                        rail_success,
                    ) = rail_outcome
                    skip_model = True
                    self.task = TaskRuntime.with_status(
                        task,
                        (
                            TaskStatus.COMPLETE
                            if rail_success
                            else TaskStatus.NEEDS_EVIDENCE
                        ),
                    )
                else:
                    fallback_text = self._travel_recommendation_pending(intent)
            elif intent == "hotel":
                fallback_text = self._travel_recommendation_pending(intent)
            elif intent == "ticket_followup":
                fallback_text = self._ticket_followup_answer(
                    text,
                    self.language_mode,
                )
            elif intent in {"community", "spu_saig", "identity", "wuhan"}:
                fallback_text = self._facts_answer(intent, cards, text)
            else:
                fallback_text = self._general_answer(cards)

            web_trace: WebSearchTrace | None = None
            local_card_count = len(cards)
            if (
                self.web_search is not None
                and intent != "time"
                and not rail_turn_handled
                and clarification is None
                and should_use_web_search(
                    text,
                    intent,
                    local_card_count,
                )
            ):
                web_trace = self.web_search.search(
                    web_search_query(
                        text,
                        intent,
                        str(task.constraints.get("travel_origin") or "")
                        or location_premise.stated_city
                        or location_premise.current_city,
                        str(task.constraints.get("travel_destination") or "")
                        or extract_stated_destination_city(text),
                    )
                )
                if web_trace.status == "PASS":
                    cards.extend(
                        web_search_card(source, index)
                        for index, source in enumerate(
                            web_trace.sources[:MAX_WEB_CARDS],
                            start=1,
                        )
                    )
                    service_result = dict(service_result or {})
                    existing_boundary = str(
                        service_result.get("truth_boundary") or ""
                    ).strip()
                    service_result["truth_boundary"] = "；".join(
                        item
                        for item in (
                            existing_boundary,
                            web_trace.truth_boundary,
                        )
                        if item
                    )
                    service_result["web_search"] = web_trace.to_dict()
                    if intent in {"hotel", "tickets"}:
                        service_result["truth_boundary"] = (
                            f"{service_result['truth_boundary']}；"
                            "仅抓取公开信息，不连接库存、不代订、不付款；"
                            "价格、余票和时刻以官方页面为准。"
                        )
                    if local_card_count == 0:
                        fallback_text = self._web_search_fallback(
                            web_trace
                        )
                elif (
                    local_card_count == 0
                    and re.search(
                        r"搜索|搜一下|查一下|网上|联网|最新|实时",
                        text,
                    )
                ):
                    fallback_text = self._web_search_unavailable(
                        web_trace
                    )
            if rail_turn_handled:
                web_result_required = False
            if clarification is None and web_result_required and (
                web_trace is None
                or web_trace.status != "PASS"
            ):
                cards = []
                fallback_text = (
                    self._travel_recommendation_pending(intent)
                    if intent in {"hotel", "tickets"}
                    else self._web_search_unavailable(web_trace)
                )
                skip_model = True
                self.task = TaskRuntime.with_status(
                    self.task or task,
                    TaskStatus.NEEDS_EVIDENCE,
                )

            if self.task is not None and self.task.status is TaskStatus.PLANNING:
                self.task = TaskRuntime.with_status(
                    self.task,
                    TaskStatus.COMPLETE,
                )

            external_media = self._external_media_for_cards(text, cards)
            if external_media:
                service_result = dict(service_result or {})
                service_result["external_media"] = external_media
            location_summary = self._narrator_location_summary()
            provider_name = str(
                getattr(self.narrator, "name", "deterministic")
            )
            audit_context = self.audit.start_run(
                task=self.task or task,
                intent=intent,
                input_text=text,
                cards=cards,
                plan=plan,
                service_result=service_result,
                proposal=proposal,
                provider=provider_name,
                model=(
                    "deepseek-flash"
                    if provider_name == "deepseek-flash"
                    else "deterministic"
                ),
                skip_model=skip_model,
            )
            proposal = audit_context.proposal
            if not audit_context.audit_available:
                skip_model = True
                proposal = None
                audit_context.proposal = None
                completion_suffix = ""
                self.state = SessionState.IDLE
                fallback_text = (
                    f"{fallback_text} "
                    "审计链当前不可用，本次只提供本地只读回答；"
                    "联网模型和外部动作已关闭。"
                )
                self.task = TaskRuntime.with_status(
                    self.task,
                    TaskStatus.COMPLETE,
                )
            elif (
                clarification is None
                and audit_context.evidence["decision"] == "NEEDS_EVIDENCE"
            ):
                skip_model = True
                proposal = None
                audit_context.proposal = None
                completion_suffix = ""
                self.state = SessionState.IDLE
                fallback_text = (
                    "我暂时没有足够证据完成这项回答，"
                    "不能把未核验信息当成事实。"
                )
                self.task = TaskRuntime.with_status(
                    self.task,
                    TaskStatus.COMPLETE,
                )
            elif (
                clarification is None
                and audit_context.evidence["decision"] == "ASK"
            ):
                skip_model = True
                proposal = None
                audit_context.proposal = None
                completion_suffix = ""
                self.state = SessionState.IDLE
                fallback_text = (
                    "现有资料存在冲突，我先不替你裁决；"
                    "请确认要采用哪一项依据。"
                )
                self.task = TaskRuntime.with_status(
                    self.task,
                    TaskStatus.COMPLETE,
                )
            self._active_audit_context = audit_context

            generation_id = f"gen-{uuid4().hex[:16]}"
            self.active_generation_id = generation_id
            self._active_generation_chars = 0
            self.updated_at = _now()
            self._persist()
            return GenerationContext(
                generation_id=generation_id,
                intent=intent,
                user_text=text,
                cards=cards,
                fallback_text=fallback_text,
                plan=plan,
                proposal=proposal,
                location=location_summary,
                history=conversation_history,
                session_context=session_context,
                completion_suffix=completion_suffix,
                skip_model=skip_model,
                service_result=service_result,
                task=self.task,
                audit_context=audit_context,
                language_mode=self.language_mode,
                bilingual_enabled=self.bilingual_enabled,
                location_confirmation=location_premise.confirmation,
            )

    def is_generation_active(self, generation_id: str) -> bool:
        with self._lock:
            return self.active_generation_id == generation_id

    def has_active_generation(self) -> bool:
        with self._lock:
            return self.active_generation_id is not None

    def note_generation_delta(self, generation_id: str, length: int) -> bool:
        with self._lock:
            if self.active_generation_id != generation_id:
                return False
            self._active_generation_chars += max(0, length)
            if self.state is SessionState.THINKING:
                self.state = SessionState.SPEAKING
                self.updated_at = _now()
                self._persist()
            return True

    async def compose_stream_generation(
        self,
        context: GenerationContext,
        on_delta: Callable[[str], Awaitable[None]],
    ) -> NarrativeResult:
        if context.skip_model:
            text = f"{context.location_confirmation}{context.fallback_text}"
            if not self.note_generation_delta(
                context.generation_id,
                len(text),
            ):
                raise asyncio.CancelledError
            await on_delta(text)
            return NarrativeResult(
                text=text,
                provider=DeterministicNarrator.name,
            )

        if context.location_confirmation:
            if not self.note_generation_delta(
                context.generation_id,
                len(context.location_confirmation),
            ):
                raise asyncio.CancelledError
            await on_delta(context.location_confirmation)

        def with_location_confirmation(text: str) -> str:
            return f"{context.location_confirmation}{text}"

        pending = ""
        seen_text = ""
        safe_tail_chars = 24
        flush_threshold_chars = 32
        short_delta_flush_seconds = 0.25
        flush_lock = asyncio.Lock()
        flush_timer: asyncio.Task[None] | None = None

        async def flush_short_delta() -> None:
            nonlocal pending, flush_timer
            await asyncio.sleep(short_delta_flush_seconds)
            async with flush_lock:
                if not pending:
                    flush_timer = None
                    return
                emit = pending
                pending = ""
                flush_timer = None
            await on_delta(emit)

        async def guarded_delta(delta: str) -> None:
            nonlocal pending, seen_text, flush_timer
            if not self.note_generation_delta(context.generation_id, len(delta)):
                raise asyncio.CancelledError
            seen_text += delta
            raise_if_unsafe_action_claim(seen_text)
            emit = ""
            async with flush_lock:
                pending += delta
                if len(pending) > flush_threshold_chars:
                    emit = pending[:-safe_tail_chars]
                    pending = pending[-safe_tail_chars:]
                if pending and (flush_timer is None or flush_timer.done()):
                    flush_timer = asyncio.create_task(flush_short_delta())
            if emit:
                await on_delta(emit)

        async def stop_flush_timer() -> None:
            nonlocal flush_timer
            task = flush_timer
            if task is None:
                return
            flush_timer = None
            if not task.done():
                task.cancel()
            with suppress(asyncio.CancelledError, Exception):
                await task

        if context.audit_context is not None:
            try:
                self.audit.note_model_started(
                    context.audit_context,
                    (
                        f"{context.intent}\n{context.user_text}\n"
                        f"{context.fallback_text}"
                    ),
                )
            except AuditRuntimeError:
                context.audit_context.audit_available = False
                fallback_text = with_location_confirmation(
                    context.fallback_text
                )
                if not self.note_generation_delta(
                    context.generation_id,
                    len(context.fallback_text),
                ):
                    raise asyncio.CancelledError
                await on_delta(context.fallback_text)
                return NarrativeResult(
                    text=fallback_text,
                    provider=DeterministicNarrator.name,
                    degraded=True,
                    error_code="AUDIT_CHAIN_BLOCKED",
                )

        try:
            result = await self.narrator.compose_stream(
                intent=context.intent,
                user_text=context.user_text,
                cards=context.cards,
                fallback_text=context.fallback_text,
                plan=context.plan,
                location=context.location,
                history=context.history,
                session_context=context.session_context,
                on_delta=guarded_delta,
            )
        except UnsafeActionClaimError:
            await stop_flush_timer()
            return NarrativeResult(
                text=with_location_confirmation(ACTION_CLAIM_BLOCKED_TEXT),
                provider=getattr(self.narrator, "name", "model"),
                degraded=True,
                error_code="ACTION_CLAIM_BLOCKED",
            )
        await stop_flush_timer()
        if context.location_confirmation:
            result = replace(
                result,
                text=with_location_confirmation(result.text),
            )
        if context.completion_suffix:
            result = replace(
                result,
                text=f"{result.text.rstrip()}{context.completion_suffix}",
            )
        action_guarded = sanitize_unsafe_action_claims(result.text)
        reception_guarded = sanitize_unverified_reception_claims(
            action_guarded.text,
            allow_transit_claims=bool(
                context.plan or context.service_result
            ),
        )
        if action_guarded.rewritten or reception_guarded.rewritten:
            if action_guarded.rewritten and reception_guarded.rewritten:
                error_code = "ACTION_AND_RECEPTION_CLAIM_REWRITTEN"
            elif action_guarded.rewritten:
                error_code = "ACTION_CLAIM_REWRITTEN"
            else:
                error_code = "RECEPTION_CLAIM_REWRITTEN"
            return replace(
                result,
                text=reception_guarded.text,
                degraded=True,
                error_code=error_code,
            )
        if not result.degraded:
            await on_delta(pending + context.completion_suffix)
        return result

    def complete_stream_generation(
        self,
        context: GenerationContext,
        narrative: NarrativeResult,
    ) -> list[ServerEvent]:
        with self._lock:
            if self.active_generation_id != context.generation_id:
                return []
            narrative = replace(
                narrative,
                text=normalize_display_text(narrative.text),
            )

            self.active_generation_id = None
            self._active_generation_chars = 0
            self.conversation.append_exchange(context.user_text, narrative.text)
            history_stats = self.conversation.stats()
            self.last_checkpoint_id = f"cp-{uuid4().hex[:12]}"
            if context.plan is not None:
                self.last_plan = context.plan
            self.pending_action = context.proposal
            self.state = (
                SessionState.WAITING_CONFIRMATION
                if context.proposal is not None
                else SessionState.IDLE
            )
            if self.task is not None:
                if self.task.status not in {
                    TaskStatus.COLLECTING,
                    TaskStatus.NEEDS_EVIDENCE,
                    TaskStatus.REFUSED,
                    TaskStatus.STOPPED,
                }:
                    task_status = (
                        TaskStatus.ERROR
                        if narrative.degraded
                        else (
                            TaskStatus.WAITING_CONFIRMATION
                            if context.proposal is not None
                            else TaskStatus.COMPLETE
                        )
                    )
                    self.task = TaskRuntime.with_status(self.task, task_status)
            audit_summary = None
            if context.audit_context is not None and self.task is not None:
                try:
                    audit_summary = self.audit.complete_run(
                        context.audit_context,
                        narrative=narrative,
                        task=self.task,
                    )
                except AuditRuntimeError:
                    audit_summary = self.audit.baseline_summary(
                        self.task,
                        action=context.proposal,
                    )
            self.last_audit_summary = audit_summary
            self._active_audit_context = None
            self.updated_at = _now()
            self._persist()

            projected_speech = project_speech_text(
                context.intent,
                narrative.text,
                context.plan,
                language_mode=context.language_mode,
            )
            if context.service_result is not None:
                care_speech = str(
                    context.service_result.get("care_speech") or ""
                ).strip()
                if care_speech:
                    projected_speech = care_speech
            events = [
                self._server_event(
                    ServerEventType.ASSISTANT_COMPLETED,
                    {
                        "generation_id": context.generation_id,
                        "text_length": len(narrative.text),
                        "speech_length": len(projected_speech),
                        "provider": narrative.provider,
                        "degraded": narrative.degraded,
                        "error_code": narrative.error_code,
                        "usage": narrative.usage,
                        "finish_reason": narrative.finish_reason,
                        "history_messages": history_stats["message_count"],
                        "history_chars": history_stats["char_count"],
                    },
                    persist=False,
                ),
                self._assistant_event(
                    narrative.text,
                    context.cards,
                    self.freshness.value,
                    intent=context.intent,
                    checkpoint_id=self.last_checkpoint_id,
                    service=context.service_result,
                    generation={
                        "generation_id": context.generation_id,
                        "provider": narrative.provider,
                        "degraded": narrative.degraded,
                        "error_code": narrative.error_code,
                        "usage": narrative.usage,
                        "finish_reason": narrative.finish_reason,
                        "history_messages": history_stats["message_count"],
                        "history_chars": history_stats["char_count"],
                    },
                    plan=context.plan,
                    audit=audit_summary,
                ),
            ]
            if context.plan is not None:
                events.append(
                    self._server_event(
                        ServerEventType.PLAN_CANDIDATE,
                        {"plan": context.plan},
                    )
                )
            if context.proposal is not None:
                events.append(
                    self._server_event(
                        ServerEventType.ACTION_PROPOSAL,
                        {"action": context.proposal},
                    )
                )
            events.append(self._server_event(ServerEventType.SESSION_STATE))
            return events

    def abort_active_generation(self, reason: str) -> str | None:
        with self._lock:
            generation_id = self.active_generation_id
            if not generation_id:
                return None
            partial_chars = self._active_generation_chars
            self.active_generation_id = None
            self._active_generation_chars = 0
            audit_context = self._active_audit_context
            proposal = audit_context.proposal if audit_context else self.pending_action
            self.audit.cancel_permission(
                proposal,
                reason_code=reason,
            )
            self.audit.record_interrupted(
                task=self.task,
                proposal=proposal,
                reason=reason,
            )
            self._active_audit_context = None
            self.pending_action = None
            self.state = SessionState.INTERRUPTED
            if self.task is not None:
                self.task = TaskRuntime.with_status(
                    self.task,
                    TaskStatus.INTERRUPTED,
                )
            self.last_audit_summary = (
                self.audit.baseline_summary(self.task)
                if self.task is not None
                else self.last_audit_summary
            )
            self.updated_at = _now()
            self._persist()
            self.ledger.append(
                ServerEventType.ASSISTANT_CANCELLED.value,
                self.session_id,
                self.state.value,
                {
                    "generation_id": generation_id,
                    "reason": reason,
                    "partial_chars": partial_chars,
                },
            )
            return generation_id

    def transient_event(
        self,
        event_type: ServerEventType,
        payload: dict[str, Any] | None = None,
    ) -> ServerEvent:
        with self._lock:
            return self._server_event(event_type, payload, persist=False)

    def process(self, event: ClientEvent) -> list[ServerEvent]:
        with self._lock:
            if event.type is not ClientEventType.HELLO:
                if event.seq is None:
                    return [
                        self._server_event(
                            ServerEventType.ERROR,
                            {
                                "code": "CLIENT_SEQ_REQUIRED",
                                "message": "非 HELLO 事件必须提供 client seq。",
                                "last_client_seq": self.last_client_seq,
                            },
                        )
                    ]
                if event.seq <= self.last_client_seq:
                    return [
                        self._server_event(
                            ServerEventType.ERROR,
                            {
                                "code": "STALE_OR_DUPLICATE_SEQ",
                                "message": "client seq 必须严格递增。",
                                "last_client_seq": self.last_client_seq,
                            },
                        )
                    ]
                self.last_client_seq = event.seq
            self._record_inbound(event)
            if event.type is ClientEventType.HELLO:
                payload: dict[str, Any] = {}
                if self.pending_action:
                    payload["pending_action"] = self.pending_action
                if self.last_plan:
                    payload["last_plan"] = self.last_plan
                if self.task is not None:
                    payload["task"] = self.task.model_dump(mode="json")
                if self.last_audit_summary:
                    payload["audit"] = self.last_audit_summary
                if self.restored_notice:
                    payload["restored_notice"] = self.restored_notice
                payload["bilingual_enabled"] = self.bilingual_enabled
                payload["language_mode"] = self.language_mode
                payload["last_client_seq"] = self.last_client_seq
                self.restored_notice = None
                self._persist()
                return [self._server_event(ServerEventType.SESSION_STATE, payload)]
            events: list[ServerEvent]
            if event.type is ClientEventType.CONTEXT_UPDATE:
                events = self._handle_context_update(event)
            elif event.type is ClientEventType.USER_MESSAGE:
                events = self._handle_user_message(event)
            elif event.type is ClientEventType.INTERRUPT:
                events = self._handle_interrupt(event)
            elif event.type is ClientEventType.RESUME:
                events = self._handle_resume(event)
            elif event.type is ClientEventType.ACTION_CONFIRM:
                events = self._handle_action_confirm(event)
            elif event.type is ClientEventType.ACTION_CANCEL:
                events = self._handle_action_cancel(event)
            else:
                self.state = SessionState.ERROR
                events = [
                    self._server_event(
                        ServerEventType.ERROR,
                        {
                            "code": "UNSUPPORTED_EVENT",
                            "message": f"不支持的事件：{event.type}",
                        },
                    )
                ]
            self.updated_at = _now()
            self._persist()
            return events

    def _persist(self) -> None:
        task_snapshot = self._persisted_task_payload()
        self.state_store.save(
            {
                "session_id": self.session_id,
                "state": self.state.value,
                "created_at": self.created_at.isoformat(),
                "updated_at": self.updated_at.isoformat(),
                "had_location": self.location is not None,
                "pending_action": self.pending_action,
                "last_plan": self.last_plan,
                "last_places": self.last_places,
                "task": task_snapshot,
                "audit_summary": self.last_audit_summary,
                "receipts": self.receipts,
                "last_checkpoint_id": self.last_checkpoint_id,
                "restored_notice": self.restored_notice,
                "bilingual_enabled": self.bilingual_enabled,
                "language_mode": self.language_mode,
                "last_client_seq": self.last_client_seq,
            }
        )

    def _persisted_task_payload(self) -> dict[str, Any] | None:
        if self.task is None:
            return None
        payload = self.task.model_dump(mode="json")
        goal = str(payload.get("goal") or "")
        payload["goal"] = "已恢复任务"
        payload["goal_length"] = len(goal)
        payload["goal_sha256"] = sha256(goal.encode("utf-8")).hexdigest()
        delivery = payload.get("delivery")
        if isinstance(delivery, dict):
            action = delivery.get("action")
            if not isinstance(action, dict):
                payload["delivery"] = None
            else:
                payload["delivery"] = {
                    key: delivery.get(key)
                    for key in (
                        "delivery_id",
                        "task_id",
                        "revision",
                        "order_type",
                        "title",
                        "status",
                        "media_count",
                        "updated_at",
                        "action",
                    )
                }
        return payload

    @classmethod
    def restore(
        cls,
        snapshot: dict[str, Any],
        *,
        content: ContentIndex,
        planner: RoutePlanner,
        actions: ActionGateway,
        ledger: Ledger,
        narrator: Narrator,
        state_store: SessionStore,
        services: CityServiceClient,
        image_retriever: DomesticImageRetriever | None = None,
        max_media: int = 2,
        web_search: WebSearchController | None = None,
        rail_fares: RailFareClient | None = None,
    ) -> "Session":
        state = SessionState(str(snapshot.get("state", SessionState.INTERRUPTED)))
        restored_notice: str | None = "会话已从本地快照恢复；精确位置需重新获取。"
        pending_action = snapshot.get("pending_action")
        if isinstance(pending_action, dict):
            permission = pending_action.get("audit_permission")
            if isinstance(permission, dict) and permission.get("status") in {
                "CONSUMED",
                "CANCELLED",
                "EXPIRED",
                "FAILED",
            }:
                pending_action = None
        if state in {
            SessionState.LISTENING,
            SessionState.THINKING,
            SessionState.SPEAKING,
        }:
            state = SessionState.INTERRUPTED
            restored_notice = "Host 在任务进行中重启，已安全转为中断状态。"
            pending_action = None
        elif state is SessionState.EXECUTING:
            state = SessionState.ERROR
            restored_notice = (
                "Host 在动作执行中重启，外部结果无法确认；该动作不会自动重试。"
            )
            pending_action = None
        elif state is SessionState.WAITING_CONFIRMATION and not pending_action:
            state = SessionState.IDLE
            restored_notice = "会话已恢复，但原待确认动作不完整，已取消。"

        session = cls(
            session_id=str(snapshot["session_id"]),
            content=content,
            planner=planner,
            actions=actions,
            ledger=ledger,
            narrator=narrator,
            state_store=state_store,
            services=services,
            web_search=web_search,
            rail_fares=rail_fares,
            image_retriever=image_retriever,
            restored_notice=restored_notice,
            max_media=max_media,
        )
        session.state = state
        session.created_at = datetime.fromisoformat(str(snapshot["created_at"]))
        session.updated_at = datetime.fromisoformat(str(snapshot["updated_at"]))
        session.bilingual_enabled = bool(
            snapshot.get("bilingual_enabled", False)
        )
        session.language_mode = str(
            snapshot.get("language_mode", "zh-CN")
        )
        session.pending_action = pending_action
        session.last_plan = snapshot.get("last_plan")
        session.last_places = list(snapshot.get("last_places") or [])
        task_snapshot = snapshot.get("task")
        if isinstance(task_snapshot, dict):
            restored_task = dict(task_snapshot)
            restored_task["goal"] = "已恢复任务，请重新确认目标"
            session.task = TaskState.model_validate(restored_task)
        else:
            session.task = None
        session.receipts = dict(snapshot.get("receipts") or {})
        saved_audit = snapshot.get("audit_summary")
        if isinstance(saved_audit, dict):
            session.last_audit_summary = saved_audit
        session.last_checkpoint_id = snapshot.get("last_checkpoint_id")
        session.last_client_seq = int(snapshot.get("last_client_seq", 0))
        session.location = None
        session.freshness = Freshness.UNKNOWN
        session.conversation.reset()
        session.audit.record_resumed(
            task=session.task,
            has_pending_action=bool(session.pending_action),
            permission_status=str(
                ((session.pending_action or {}).get("audit_permission") or {}).get(
                    "status",
                    "NONE",
                )
            ),
        )
        session.last_audit_summary = (
            session.audit.baseline_summary(
                session.task,
                action=session.pending_action,
            )
            if session.task is not None
            else session.last_audit_summary
        )
        return session

    def _handle_context_update(self, event: ClientEvent) -> list[ServerEvent]:
        try:
            location = LocationSnapshot.model_validate(event.payload["location"])
        except Exception as exc:
            return [
                self._server_event(
                    ServerEventType.ERROR,
                    {"code": "INVALID_LOCATION", "message": str(exc)},
                )
            ]
        self.location = location
        self.freshness = location.freshness()
        self.updated_at = _now()
        location_summary = self._narrator_location_summary()
        care = self.services.care_hint(
            location=location_summary,
            weather=self.services.cached_weather(),
            intent="arrival",
        )
        return [
            self._server_event(
                ServerEventType.SESSION_STATE,
                {
                    "location": {
                        **location.model_dump(mode="json"),
                        "freshness": self.freshness.value,
                    },
                    "care_text": care["text"],
                    "care_trigger": care["trigger"],
                },
            )
        ]

    def _handle_user_message(self, event: ClientEvent) -> list[ServerEvent]:
        text = str(event.payload.get("text", "")).strip()
        if not text:
            return [
                self._server_event(
                    ServerEventType.ERROR,
                    {"code": "EMPTY_MESSAGE", "message": "用户消息为空。"},
                )
            ]
        self.language_mode = self._language_mode_from_payload(
            event.payload, self.language_mode
        )
        self.bilingual_enabled = self.language_mode == "bilingual"
        location_premise = self._prepare_location_premise(text)
        conversation_history = self.conversation.snapshot()
        session_context = self._narrator_session_context()
        session_context["location_premise"] = {
            "status": location_premise.status,
            "stated_city": location_premise.stated_city,
            "current_city": location_premise.current_city,
            "current_region": location_premise.current_region,
        }
        if self.pending_action is not None:
            self.audit.cancel_permission(
                self.pending_action,
                reason_code="TASK_MESSAGE_SUPERSEDED",
            )
        self.pending_action = None
        self.state = SessionState.THINKING
        previous_task = self.task
        intent = self._classify_intent(text)
        task = TaskRuntime.derive(
            text=text,
            intent=intent,
            previous=previous_task,
            location=self._narrator_location_summary(),
            freshness=self.freshness,
        )
        self.task = task
        cards = self._knowledge_hits_for_turn(text, intent)
        if intent in {"time", "ticket_followup"}:
            cards = []
        web_result_required = requires_web_result(text, intent)
        if web_result_required:
            cards = []
        plan: dict[str, Any] | None = None
        proposal: dict[str, Any] | None = None
        fallback_text = ""
        narrative = None
        service_result: dict[str, Any] | None = None
        skip_model = False
        rail_turn_handled = False
        clarification = self._clarification_prompt(text, intent, task)

        if clarification is not None:
            self.state = SessionState.IDLE
            self.task = TaskRuntime.with_status(
                task,
                TaskStatus.COLLECTING,
            )
            fallback_text = clarification
            skip_model = True
        elif intent == "time":
            fallback_text = _time_answer(
                session_context["current_time"],
                self.language_mode,
            )
            skip_model = True
        elif intent == "route":
            minutes = int(task.constraints.get("duration_minutes") or 90)
            previous_route_id = None
            if (
                previous_task is not None
                and previous_task.task_id == task.task_id
                and self.last_plan is not None
                and not (
                    task.constraints.get("area")
                    and task.constraints.get("area")
                    != previous_task.constraints.get("area")
                )
            ):
                previous_route_id = str(
                    self.last_plan.get("route_id") or ""
                ) or None
            plan = self.planner.build(
                minutes,
                text,
                route_id=previous_route_id,
                origin=str(task.constraints.get("start_area") or "") or None,
                constraints=task.constraints,
            )
            if task.change_summary:
                plan["change_summary"] = list(task.change_summary)
                plan["previous_route_id"] = previous_route_id
            if task.constraints:
                plan["constraints"] = dict(task.constraints)
            proposal = self.actions.propose_ride(self._route_destination(plan))
            self.pending_action = proposal
            fallback_text = self._route_answer(plan, cards, proposal)
            if self.location is not None and self.freshness is Freshness.FRESH:
                care = self.services.care_hint(
                    location=self._narrator_location_summary(),
                    weather=self.services.cached_weather(),
                    intent="route",
                )
                if care["text"]:
                    service_result = {
                        "kind": "care",
                        "care_text": care["text"],
                        "care_trigger": care["trigger"],
                    }
                    fallback_text = f"{fallback_text} {care['text']}"
            self.state = SessionState.WAITING_CONFIRMATION
            self.task = TaskRuntime.with_status(
                task,
                TaskStatus.WAITING_CONFIRMATION,
            )
        elif intent == "plan_followup" and self.last_plan:
            fallback_text = self._followup_plan_answer(text, self.last_plan)
            self.state = SessionState.IDLE
        elif intent == "place_followup" and self.last_places:
            fallback_text = self._places_followup_answer(text, self.last_places)
            self.state = SessionState.IDLE
            skip_model = True
        elif intent == "weather":
            try:
                service_result = self.services.weather(
                    text=text,
                    location=self._narrator_location_summary(),
                )
                care_text = self._attach_care(
                    service_result,
                    "weather",
                    service_result,
                )
                fallback_text = f"{self._weather_answer(service_result)}{care_text}"
            except CityServiceError:
                fallback_text = "天气插件暂时没有拿到实时数据，稍后再试一次。"
            self.state = SessionState.IDLE
            skip_model = True
        elif intent == "local_places":
            try:
                service_result = self.services.local_places(
                    text=text,
                    location=self._narrator_location_summary(),
                )
                self.last_places = list(service_result.get("items") or [])
                care_text = self._attach_care(
                    service_result,
                    "local_places",
                    self.services.cached_weather(service_result["scope"]),
                    lead_speech=project_speech_text(
                        "local_places",
                        self._places_answer(service_result),
                    ),
                )
                fallback_text = f"{self._places_answer(service_result)}{care_text}"
            except CityServiceError:
                fallback_text = "商户目录暂时没有可用的匹配结果，换个区域或品类再试试。"
            self.state = SessionState.IDLE
            skip_model = True
        elif intent == "tickets":
            rail_outcome = self._rail_fare_turn(task, text)
            if rail_outcome is not None:
                (
                    rail_turn_handled,
                    service_result,
                    fallback_text,
                    rail_success,
                ) = rail_outcome
                self.task = TaskRuntime.with_status(
                    task,
                    (
                        TaskStatus.COMPLETE
                        if rail_success
                        else TaskStatus.NEEDS_EVIDENCE
                    ),
                )
            else:
                fallback_text = self._travel_recommendation_pending(intent)
            self.state = SessionState.IDLE
            skip_model = True
        elif intent == "hotel":
            fallback_text = self._travel_recommendation_pending(intent)
            self.state = SessionState.IDLE
        elif intent == "ticket_followup":
            fallback_text = self._ticket_followup_answer(
                text,
                self.language_mode,
            )
            self.state = SessionState.IDLE
        elif intent in {"community", "spu_saig", "identity", "wuhan"}:
            fallback_text = self._facts_answer(intent, cards, text)
            self.state = SessionState.IDLE
        else:
            fallback_text = self._general_answer(cards)
            self.state = SessionState.IDLE

        local_card_count = len(cards)
        web_trace: WebSearchTrace | None = None
        if (
            self.web_search is not None
            and intent != "time"
                and not rail_turn_handled
            and clarification is None
            and should_use_web_search(
                text,
                intent,
                local_card_count,
            )
        ):
            web_trace = self.web_search.search(
                web_search_query(
                    text,
                    intent,
                    str(task.constraints.get("travel_origin") or "")
                    or location_premise.stated_city
                    or location_premise.current_city,
                    str(task.constraints.get("travel_destination") or "")
                    or extract_stated_destination_city(text),
                )
            )
            if web_trace.status == "PASS":
                cards.extend(
                    web_search_card(source, index)
                    for index, source in enumerate(
                        web_trace.sources[:MAX_WEB_CARDS],
                        start=1,
                    )
                )
                service_result = dict(service_result or {})
                existing_boundary = str(
                    service_result.get("truth_boundary") or ""
                ).strip()
                service_result["truth_boundary"] = "；".join(
                    item
                    for item in (
                        existing_boundary,
                        web_trace.truth_boundary,
                    )
                    if item
                )
                service_result["web_search"] = web_trace.to_dict()
                if intent in {"hotel", "tickets"}:
                    service_result["truth_boundary"] = (
                        f"{service_result['truth_boundary']}；"
                        "仅抓取公开信息，不连接库存、不代订、不付款；"
                        "价格、余票和时刻以官方页面为准。"
                    )
                if local_card_count == 0:
                    fallback_text = self._web_search_fallback(web_trace)
            elif (
                local_card_count == 0
                and re.search(
                    r"搜索|搜一下|查一下|网上|联网|最新|实时",
                    text,
                )
            ):
                fallback_text = self._web_search_unavailable(web_trace)
            if rail_turn_handled:
                web_result_required = False
            if clarification is None and web_result_required and (
                web_trace is None
                or web_trace.status != "PASS"
            ):
                cards = []
                fallback_text = (
                    self._travel_recommendation_pending(intent)
                    if intent in {"hotel", "tickets"}
                    else self._web_search_unavailable(web_trace)
                )
                skip_model = True
                self.task = TaskRuntime.with_status(
                    self.task or task,
                    TaskStatus.NEEDS_EVIDENCE,
                )

        if self.task is not None and self.task.status is TaskStatus.PLANNING:
            self.task = TaskRuntime.with_status(
                self.task,
                TaskStatus.COMPLETE,
            )
        external_media = self._external_media_for_cards(text, cards)
        if external_media:
            service_result = dict(service_result or {})
            service_result["external_media"] = external_media
        provider_name = str(getattr(self.narrator, "name", "deterministic"))
        audit_context = self.audit.start_run(
            task=self.task or task,
            intent=intent,
            input_text=text,
            cards=cards,
            plan=plan,
            service_result=service_result,
            proposal=proposal,
            provider=provider_name,
            model=(
                "deepseek-flash"
                if provider_name == "deepseek-flash"
                else "deterministic"
            ),
            skip_model=skip_model,
        )
        proposal = audit_context.proposal
        if not audit_context.audit_available:
            skip_model = True
            proposal = None
            audit_context.proposal = None
            self.pending_action = None
            self.state = SessionState.IDLE
            fallback_text = (
                f"{fallback_text} "
                "审计链当前不可用，本次只提供本地只读回答；"
                "联网模型和外部动作已关闭。"
            )
            if self.task is not None:
                self.task = TaskRuntime.with_status(
                    self.task,
                    TaskStatus.COMPLETE,
                )
        elif (
            clarification is None
            and audit_context.evidence["decision"] == "NEEDS_EVIDENCE"
        ):
            skip_model = True
            proposal = None
            audit_context.proposal = None
            self.pending_action = None
            self.state = SessionState.IDLE
            fallback_text = (
                "我暂时没有足够证据完成这项回答，"
                "不能把未核验信息当成事实。"
            )
            if self.task is not None:
                self.task = TaskRuntime.with_status(
                    self.task,
                    TaskStatus.COMPLETE,
                )
        elif (
            clarification is None
            and audit_context.evidence["decision"] == "ASK"
        ):
            skip_model = True
            proposal = None
            audit_context.proposal = None
            self.pending_action = None
            self.state = SessionState.IDLE
            fallback_text = (
                "现有资料存在冲突，我先不替你裁决；"
                "请确认要采用哪一项依据。"
            )
            if self.task is not None:
                self.task = TaskRuntime.with_status(
                    self.task,
                    TaskStatus.COMPLETE,
                )
        self._active_audit_context = audit_context
        if skip_model:
            narrative = NarrativeResult(text=fallback_text, provider="city-service")
        else:
            try:
                self.audit.note_model_started(
                    audit_context,
                    f"{intent}\n{text}\n{fallback_text}",
                )
            except AuditRuntimeError:
                audit_context.audit_available = False
                skip_model = True
                narrative = NarrativeResult(
                    text=fallback_text,
                    provider="city-service",
                    degraded=True,
                    error_code="AUDIT_CHAIN_BLOCKED",
                )
            else:
                narrative = self.narrator.compose(
                    intent=intent,
                    user_text=text,
                    cards=cards,
                    fallback_text=fallback_text,
                    plan=plan,
                    location=self._narrator_location_summary(),
                    history=conversation_history,
                    session_context=session_context,
                )
        action_guarded = sanitize_unsafe_action_claims(narrative.text)
        reception_guarded = sanitize_unverified_reception_claims(
            action_guarded.text,
            allow_transit_claims=bool(plan or service_result),
        )
        if action_guarded.rewritten or reception_guarded.rewritten:
            if action_guarded.rewritten and reception_guarded.rewritten:
                error_code = "ACTION_AND_RECEPTION_CLAIM_REWRITTEN"
            elif action_guarded.rewritten:
                error_code = "ACTION_CLAIM_REWRITTEN"
            else:
                error_code = "RECEPTION_CLAIM_REWRITTEN"
            narrative = replace(
                narrative,
                text=reception_guarded.text,
                degraded=True,
                error_code=error_code,
            )
            if self.task is not None:
                self.task = TaskRuntime.with_status(
                    self.task,
                    TaskStatus.COMPLETE,
                )
        audit_summary = None
        try:
            audit_summary = self.audit.complete_run(
                audit_context,
                narrative=narrative,
                task=self.task or task,
            )
        except AuditRuntimeError:
            audit_summary = self.audit.baseline_summary(
                self.task or task,
                action=proposal,
            )
        self.last_audit_summary = audit_summary
        self._active_audit_context = None
        answer = normalize_display_text(narrative.text)
        if location_premise.confirmation:
            answer = f"{location_premise.confirmation}{answer}"
        if intent == "route" and proposal is not None:
            answer = (
                f"{answer}\n\n如果你同意，我可以准备地图目的地入口；"
                "第三方打车、价格和支付仍由你确认。"
                f"\n\n待确认动作：{proposal['preview']}"
            )

        self.updated_at = _now()
        self.conversation.append_exchange(text, answer)
        history_stats = self.conversation.stats()
        self.last_checkpoint_id = f"cp-{uuid4().hex[:12]}"
        if plan is not None:
            self.last_plan = plan
        events = [
            self._assistant_event(
                answer,
                cards,
                self.freshness.value,
                intent=intent,
                service=service_result,
                plan=plan,
                generation={
                    "provider": narrative.provider,
                    "degraded": narrative.degraded,
                    "error_code": narrative.error_code,
                    "usage": narrative.usage,
                    "finish_reason": narrative.finish_reason,
                    "history_messages": history_stats["message_count"],
                    "history_chars": history_stats["char_count"],
                },
                audit=audit_summary,
            )
        ]
        if plan is not None:
            events.append(
                self._server_event(ServerEventType.PLAN_CANDIDATE, {"plan": plan})
            )
        if proposal is not None:
            events.append(
                self._server_event(
                    ServerEventType.ACTION_PROPOSAL, {"action": proposal}
                )
            )
        events.append(self._server_event(ServerEventType.SESSION_STATE))
        return events

    def _handle_interrupt(self, event: ClientEvent) -> list[ServerEvent]:
        reason = str(event.payload.get("reason", "user_stop"))
        generation_id = self.active_generation_id
        partial_chars = self._active_generation_chars
        already_stopped = generation_id is None and self.state is SessionState.INTERRUPTED
        self.active_generation_id = None
        self._active_generation_chars = 0
        proposal = self.pending_action
        self.audit.cancel_permission(
            proposal,
            reason_code=reason,
        )
        self.audit.record_interrupted(
            task=self.task,
            proposal=proposal,
            reason=reason,
        )
        self.pending_action = None
        self.state = SessionState.INTERRUPTED
        if self.task is not None:
            self.task = TaskRuntime.with_status(
                self.task,
                TaskStatus.INTERRUPTED,
            )
            self.last_audit_summary = self.audit.baseline_summary(self.task)
        self._active_audit_context = None
        self.updated_at = _now()
        return [
            self._server_event(
                ServerEventType.ASSISTANT_CANCELLED,
                {
                    "generation_id": generation_id,
                    "reason": reason,
                    "partial_chars": partial_chars,
                    "already_stopped": already_stopped,
                    "affect": AffectSignal(
                        emoji="✋",
                        label="收到，先停",
                        tone="boundary",
                    ).model_dump(mode="json"),
                },
            ),
            self._server_event(ServerEventType.SESSION_STATE, {"reason": reason}),
        ]

    def _handle_resume(self, event: ClientEvent) -> list[ServerEvent]:
        self.state = SessionState.IDLE
        if self.task is not None:
            self.task = TaskRuntime.with_status(
                self.task,
                TaskStatus.PLANNING,
            )
        self.audit.record_resumed(
            task=self.task,
            has_pending_action=bool(self.pending_action),
            permission_status=str(
                ((self.pending_action or {}).get("audit_permission") or {}).get(
                    "status",
                    "NONE",
                )
            ),
        )
        self.last_audit_summary = (
            self.audit.baseline_summary(
                self.task,
                action=self.pending_action,
            )
            if self.task is not None
            else self.last_audit_summary
        )
        self.updated_at = _now()
        return [
            self._assistant_event(
                "已回到原检查点。你可以说“重讲”“改计划”或“取消”。",
                [],
                self.freshness.value,
                checkpoint_id=self.last_checkpoint_id,
                _include_task=False,
                _affect_override=AffectSignal(
                    emoji="👂",
                    label="回到检查点",
                    tone="attentive",
                ).model_dump(mode="json"),
            ),
            self._server_event(ServerEventType.SESSION_STATE),
        ]

    def _handle_action_confirm(self, event: ClientEvent) -> list[ServerEvent]:
        if self.state is not SessionState.WAITING_CONFIRMATION:
            return [
                self._server_event(
                    ServerEventType.ERROR,
                    {"code": "NO_PENDING_ACTION", "message": "当前没有待确认动作。"},
                )
            ]
        if not self.pending_action:
            self.state = SessionState.IDLE
            return [
                self._server_event(
                    ServerEventType.ERROR,
                    {"code": "NO_PENDING_ACTION", "message": "当前没有待确认动作。"},
                )
            ]
        raw_action_id = event.payload.get("action_id")
        if raw_action_id is None or str(raw_action_id).strip() == "":
            return [
                self._server_event(
                    ServerEventType.ERROR,
                    {
                        "code": "MISSING_ACTION_ID",
                        "message": "确认动作必须提供 action_id。",
                    },
                )
            ]
        action_id = str(raw_action_id)
        if action_id != self.pending_action["action_id"]:
            return [
                self._server_event(
                    ServerEventType.ERROR,
                    {"code": "ACTION_MISMATCH", "message": "确认的动作与当前动作不一致。"},
                )
            ]
        proposal = dict(self.pending_action)
        if self.task is None:
            return [
                self._server_event(
                    ServerEventType.ERROR,
                    {"code": "TASK_MISSING", "message": "动作缺少任务上下文。"},
                )
            ]
        try:
            permission = self.audit.confirm_and_consume(
                proposal,
                self.task,
            )
        except AuditRuntimeError as exc:
            return [
                self._server_event(
                    ServerEventType.ERROR,
                    {
                        "code": str(exc),
                        "message": "动作授权校验失败，未执行外部动作。",
                    },
                )
            ]
        receipt = self.receipts.get(action_id)
        if receipt is None:
            self.state = SessionState.EXECUTING
            self.pending_action = proposal
            self.updated_at = _now()
            self._persist()
            receipt = self.actions.execute(proposal, confirmed=True)
            receipt["permission_id"] = permission["request_id"]
            receipt["audit_status"] = "AUDITED"
            self.receipts[action_id] = receipt
        self.state = SessionState.COMPLETE
        self.pending_action = None
        if self.task is not None:
            delivery = (
                dict(self.task.delivery)
                if isinstance(self.task.delivery, dict)
                else None
            )
            if delivery is not None:
                delivery["action"] = {
                    "action_id": receipt.get("action_id"),
                    "status": receipt.get("status"),
                    "order_started": bool(receipt.get("order_started", False)),
                }
                delivery["status"] = "ACTION_PREPARED"
            self.task = TaskRuntime.with_status(
                self.task,
                TaskStatus.COMPLETE,
                delivery=delivery,
            )
        audit_summary = self.audit.record_receipt(
            proposal=proposal,
            receipt=receipt,
            task=self.task,
            provider="local-deterministic",
            degraded=False,
        )
        self.last_audit_summary = audit_summary
        self.updated_at = _now()
        return [
            self._server_event(
                ServerEventType.RECEIPT,
                {"receipt": receipt, "audit": audit_summary},
            ),
            self._server_event(ServerEventType.SESSION_STATE),
        ]

    def _handle_action_cancel(self, event: ClientEvent) -> list[ServerEvent]:
        if (
            self.state is not SessionState.WAITING_CONFIRMATION
            or self.pending_action is None
        ):
            return [
                self._server_event(
                    ServerEventType.ERROR,
                    {"code": "NO_PENDING_ACTION", "message": "当前没有待确认动作。"},
                )
            ]
        action_id = str(event.payload.get("action_id", ""))
        current_id = self.pending_action["action_id"] if self.pending_action else ""
        if action_id and action_id != current_id:
            return [
                self._server_event(
                    ServerEventType.ERROR,
                    {"code": "ACTION_MISMATCH", "message": "取消的动作与当前动作不一致。"},
                )
            ]
        proposal = dict(self.pending_action) if self.pending_action else None
        self.audit.cancel_permission(
            proposal,
            reason_code="USER_CANCELLED_ACTION",
        )
        self.pending_action = None
        self.state = SessionState.IDLE
        if self.task is not None:
            delivery = (
                dict(self.task.delivery)
                if isinstance(self.task.delivery, dict)
                else None
            )
            if delivery is not None:
                delivery["action"] = {
                    "action_id": action_id or current_id or None,
                    "status": "CANCELLED",
                    "order_started": False,
                }
                delivery["status"] = "ACTION_CANCELLED"
            self.task = TaskRuntime.with_status(
                self.task,
                TaskStatus.CANCELLED,
                delivery=delivery,
            )
        audit_summary = (
            self.audit.record_cancelled_action(
                proposal=proposal,
                task=self.task,
                provider="local-deterministic",
                degraded=False,
            )
            if self.task is not None
            else self.last_audit_summary
        )
        self.last_audit_summary = audit_summary
        self.updated_at = _now()
        return [
            self._server_event(
                ServerEventType.RECEIPT,
                {
                    "receipt": {
                        "action_id": action_id or current_id or None,
                        "status": "CANCELLED",
                        "message": "动作已取消，未执行任何外部操作。",
                    },
                    "audit": audit_summary,
                },
            ),
            self._server_event(ServerEventType.SESSION_STATE),
        ]

    def _record_inbound(self, event: ClientEvent) -> None:
        payload = self._ledger_safe_payload(event)
        self.ledger.append(
            event.type.value,
            self.session_id,
            self.state.value,
            {"client_seq": event.seq, "payload": payload},
        )

    def _ledger_safe_payload(self, event: ClientEvent) -> dict[str, Any]:
        if event.type is ClientEventType.CONTEXT_UPDATE:
            location = event.payload.get("location", {})
            return {
                "location": {
                    "accuracy_m": location.get("accuracy_m"),
                    "captured_at": location.get("captured_at"),
                    "source": location.get("source"),
                    "is_mock": location.get("is_mock"),
                }
            }
        if event.type is ClientEventType.USER_MESSAGE:
            text = str(event.payload.get("text", ""))
            return {
                "text_length": len(text),
                "text_sha256": sha256(text.encode("utf-8")).hexdigest(),
            }
        if event.type in {
            ClientEventType.ACTION_CONFIRM,
            ClientEventType.ACTION_CANCEL,
        }:
            return {"action_id": event.payload.get("action_id")}
        if event.type is ClientEventType.INTERRUPT:
            return {"reason": event.payload.get("reason", "user_stop")}
        return dict(event.payload)

    def _server_event(
        self,
        event_type: ServerEventType,
        payload: dict[str, Any] | None = None,
        *,
        persist: bool = True,
    ) -> ServerEvent:
        public_payload = dict(payload or {})
        if (
            event_type is ServerEventType.SESSION_STATE
            and self.task is not None
            and "task" not in public_payload
        ):
            public_payload["task"] = self.task.model_dump(mode="json")
        self._event_sequence = max(
            self._event_sequence,
            self.ledger.last_sequence(),
        ) + 1
        record = None
        event_id = str(uuid4())
        if persist:
            record = self.ledger.append(
                event_type.value,
                self.session_id,
                self.state.value,
                self._ledger_safe_server_payload(event_type, public_payload)
                | {
                    "server_event_id": event_id,
                    "server_sequence": self._event_sequence,
                },
                event_id=event_id,
            )
        return ServerEvent(
            event_id=event_id,
            type=event_type,
            session_id=self.session_id,
            seq=self._event_sequence,
            occurred_at=record["occurred_at"] if record is not None else _now(),
            state=self.state,
            payload=public_payload,
        )

    def _ledger_safe_server_payload(
        self,
        event_type: ServerEventType,
        payload: dict[str, Any],
    ) -> dict[str, Any]:
        payload = self._sanitize_task_delivery_payload(payload)
        if event_type is ServerEventType.SESSION_STATE and "location" in payload:
            location = payload.get("location") or {}
            return {
                **payload,
                "location": {
                    "accuracy_m": location.get("accuracy_m"),
                    "captured_at": location.get("captured_at"),
                    "source": location.get("source"),
                    "is_mock": location.get("is_mock"),
                    "freshness": location.get("freshness"),
                },
            }
        if event_type is ServerEventType.ASSISTANT_MESSAGE:
            text = str(payload.get("text", ""))
            speech_text = str(payload.get("speech_text", ""))
            sanitized = {
                key: value
                for key, value in payload.items()
                if key not in {
                    "text",
                    "display_text",
                    "speech_text",
                    "task",
                    "delivery",
                    "plan",
                }
            } | {
                "text_length": len(text),
                "text_sha256": sha256(text.encode("utf-8")).hexdigest(),
                "speech_length": len(speech_text),
                "speech_sha256": sha256(
                    speech_text.encode("utf-8")
                ).hexdigest(),
            }
            if "task" in payload:
                sanitized["task"] = payload["task"]
            if "delivery" in payload:
                sanitized["delivery"] = payload["delivery"]
            plan = payload.get("plan")
            if isinstance(plan, dict):
                sanitized["plan"] = {
                    "route_id": plan.get("route_id"),
                    "status": plan.get("status"),
                    "estimated_total_minutes": plan.get("estimated_total_minutes"),
                    "stop_count": len(plan.get("stops") or []),
                    "source_file": plan.get("source_file"),
                }
            return sanitized
        return payload

    def _sanitize_task_delivery_payload(
        self,
        payload: dict[str, Any],
    ) -> dict[str, Any]:
        sanitized = dict(payload)
        task = sanitized.get("task")
        if isinstance(task, dict):
            goal = str(task.get("goal") or "")
            sanitized["task"] = {
                "task_id": task.get("task_id"),
                "revision": task.get("revision"),
                "order_type": task.get("order_type"),
                "status": task.get("status"),
                "missing_info": task.get("missing_info", []),
                "constraint_keys": sorted(
                    str(key) for key in (task.get("constraints") or {})
                ),
                "change_count": len(task.get("change_summary") or []),
                "goal_length": len(goal),
                "goal_sha256": sha256(goal.encode("utf-8")).hexdigest(),
            }
        delivery = sanitized.get("delivery")
        if isinstance(delivery, dict):
            summary = str(delivery.get("summary") or "")
            sources = delivery.get("sources")
            sanitized["delivery"] = {
                "delivery_id": delivery.get("delivery_id"),
                "task_id": delivery.get("task_id"),
                "order_type": delivery.get("order_type"),
                "status": delivery.get("status"),
                "step_count": len(delivery.get("steps") or []),
                "source_count": len(sources or []),
                "media_count": delivery.get("media_count", 0),
                "summary_length": len(summary),
                "summary_sha256": sha256(summary.encode("utf-8")).hexdigest(),
            }
        process = sanitized.get("process")
        if isinstance(process, dict):
            sanitized["process"] = {
                "summary_count": len(process.get("summary") or []),
                "steps": [
                    {
                        "kind": item.get("kind"),
                        "status": item.get("status"),
                    }
                    for item in (process.get("steps") or [])
                    if isinstance(item, dict)
                ],
                "truth_boundary": process.get("truth_boundary"),
            }
        return sanitized

    def _assistant_event(
        self,
        text: str,
        hits: list[ContentHit],
        freshness: str,
        **extra: Any,
    ) -> ServerEvent:
        include_task = bool(extra.pop("_include_task", True))
        affect_override = extra.pop("_affect_override", None)
        citations = []
        media: list[dict[str, Any]] = []
        seen_media: set[str] = set()
        local_media_limit = 2 if self.max_media >= 3 else 1
        for hit in hits:
            source = hit.card.get("source", {})
            citation = {
                "title": hit.card.get("title"),
                "file": source.get("file"),
                "pages": source.get("pages", []),
            }
            if source.get("kind"):
                citation["kind"] = source.get("kind")
                citation["url"] = source.get("file")
                citation["site_name"] = source.get("site_name")
                citation["published_at"] = source.get("published_at")
                citation["accessed_at"] = source.get("accessed_at")
            citations.append(citation)
            if len(media) >= local_media_limit:
                continue
            for item in hit.card.get("media_refs", []):
                if not isinstance(item, dict):
                    continue
                asset_id = str(item.get("asset_id", "")).strip()
                if not asset_id or asset_id in seen_media:
                    continue
                media.append(
                    {
                        "kind": "local",
                        "asset_id": asset_id,
                        "thumbnail_url": "",
                        "preview_url": "",
                        "page_url": "",
                        "caption": str(item.get("caption", "")).strip(),
                        "source": str(item.get("source", "")).strip(),
                        "origin": "knowledge_base",
                    }
                )
                seen_media.add(asset_id)
                if len(media) >= local_media_limit:
                    break
        intent = str(extra.get("intent", "general"))
        speech_text = project_speech_text(
            intent,
            text,
            self.last_plan if intent in {"route", "plan_followup"} else None,
            language_mode=self.language_mode,
        )
        service_result = extra.get("service")
        if isinstance(service_result, dict):
            external_media = service_result.get("external_media", [])
            if isinstance(external_media, list):
                for item in external_media:
                    if not isinstance(item, dict):
                        continue
                    media_key = str(
                        item.get("page_url")
                        or item.get("thumbnail_url")
                        or item.get("asset_id")
                        or ""
                    ).strip()
                    if not media_key or media_key in seen_media:
                        continue
                    media.append(
                        {
                            "kind": "internet",
                            "asset_id": "",
                            "thumbnail_url": str(
                                item.get("thumbnail_url") or ""
                            ).strip(),
                            "preview_url": str(
                                item.get("preview_url")
                                or item.get("thumbnail_url")
                                or ""
                            ).strip(),
                            "page_url": str(item.get("page_url") or "").strip(),
                            "caption": str(item.get("caption") or "").strip(),
                            "source": str(item.get("source") or "").strip(),
                            "source_domain": str(
                                item.get("source_domain")
                                or item.get("site")
                                or ""
                            ).strip(),
                            "origin": "internet",
                        }
                    )
                    seen_media.add(media_key)
                    if len(media) >= self.max_media:
                        break
            care_speech = str(service_result.get("care_speech") or "").strip()
            if care_speech:
                speech_text = care_speech
        if find_unsafe_action_claims(speech_text):
            speech_text = SAFE_SPEECH_FALLBACK
        plan = extra.get("plan")
        if not isinstance(plan, dict):
            plan = None
        delivery = (
            self._build_delivery(
                text=text,
                citations=citations,
                media=media,
                plan=plan,
                service_result=service_result,
            )
            if include_task
            else None
        )
        audit_reconciled = False
        if delivery is not None and isinstance(extra.get("audit"), dict):
            corrected_audit = dict(extra["audit"])
            corrected_audit["sources_count"] = len(
                delivery.get("sources") or []
            )
            extra["audit"] = corrected_audit
            self.last_audit_summary = corrected_audit
            audit_reconciled = True
        task_payload = None
        if self.task is not None:
            status = self.task.status
            if status is TaskStatus.PLANNING and delivery is not None:
                status = (
                    TaskStatus.WAITING_CONFIRMATION
                    if self.pending_action
                    else TaskStatus.COMPLETE
                )
            self.task = TaskRuntime.with_status(
                self.task,
                status,
                delivery=delivery,
            )
            task_payload = self.task.model_dump(mode="json")
        process = (
            self._build_process(
                delivery=delivery,
                plan=plan,
                service_result=service_result,
                generation=extra.get("generation"),
            )
            if delivery is not None
            else None
        )
        affect = (
            AffectSignal.model_validate(affect_override)
            if isinstance(affect_override, dict)
            else self._build_affect(
                intent=intent,
                degraded=bool(
                    isinstance(extra.get("generation"), dict)
                    and extra["generation"].get("degraded")
                ),
                pending=bool(self.pending_action),
            )
        )
        if audit_reconciled:
            self._persist()
        return self._server_event(
            ServerEventType.ASSISTANT_MESSAGE,
            {
                "text": text,
                "display_text": text,
                "speech_text": speech_text,
                "citations": citations,
                "media": media,
                "freshness": freshness,
                "task": task_payload,
                "delivery": delivery,
                "process": process.model_dump(mode="json") if process else None,
                "affect": affect.model_dump(mode="json"),
                "bilingual_enabled": self.bilingual_enabled,
                "language_mode": self.language_mode,
                **extra,
            },
        )

    def _build_process(
        self,
        *,
        delivery: dict[str, Any] | None,
        plan: dict[str, Any] | None,
        service_result: dict[str, Any] | None,
        generation: Any,
    ) -> ExecutionProcess:
        if self.task is None:
            return ExecutionProcess(
                summary=["整理回答"],
                steps=[
                    ProcessStep(
                        kind="answer",
                        label="整理回答",
                        detail="已生成可读答复",
                    )
                ],
            )
        constraints = self.task.constraints
        constraint_parts: list[str] = []
        if constraints.get("duration_minutes"):
            constraint_parts.append(f"{constraints['duration_minutes']}分钟")
        if constraints.get("party_size"):
            constraint_parts.append(f"{constraints['party_size']}人")
        if constraints.get("area"):
            constraint_parts.append(f"区域：{constraints['area']}")
        if constraints.get("has_elderly"):
            constraint_parts.append("老人同行")
        if constraints.get("has_child"):
            constraint_parts.append("儿童同行")
        if constraints.get("low_walking"):
            constraint_parts.append("少走路")
        if constraints.get("avoid_queue"):
            constraint_parts.append("少排队")
        if constraints.get("weather_sensitive"):
            constraint_parts.append("天气约束")
        constraint_detail = " · ".join(constraint_parts) or "使用当前对话与位置状态"

        source_count = len((delivery or {}).get("sources") or [])
        if plan is not None:
            judgement = (
                f"生成{len(plan.get('stops') or [])}个候选步骤，"
                f"预计{plan.get('estimated_total_minutes')}分钟"
            )
        elif isinstance(service_result, dict) and service_result.get("kind") == "places":
            judgement = f"筛出{len(service_result.get('items') or [])}个地点候选"
        elif isinstance(service_result, dict) and service_result.get("kind") == "weather":
            judgement = "读取实时天气并转换为场景建议"
        elif (
            isinstance(service_result, dict)
            and service_result.get("kind") == "rail_fares"
        ):
            judgement = (
                f"筛出{len(service_result.get('items') or [])}个车次报价"
            )
        elif (
            self.task is not None
            and self.task.order_type
            in {
                CityOrderType.HOTEL_RECOMMENDATION,
                CityOrderType.TICKET_RECOMMENDATION,
            }
            and isinstance(service_result, dict)
            and service_result.get("web_search")
        ):
            judgement = "整理联网住宿或票务公开信息"
        else:
            judgement = "从本地知识库组织回答"

        steps = [
            ProcessStep(
                kind="understand",
                label="理解需求",
                detail=_display_order_label(self.task),
            ),
            ProcessStep(
                kind="constraints",
                label="整理约束",
                detail=constraint_detail,
            ),
            ProcessStep(
                kind="evidence",
                label="核对资料",
                detail=(
                    "联网网页来源未取得"
                    if (
                        self.task is not None
                        and self.task.order_type
                        in {
                            CityOrderType.HOTEL_RECOMMENDATION,
                            CityOrderType.TICKET_RECOMMENDATION,
                        }
                        and source_count == 0
                    )
                    else (
                        f"使用{source_count}个来源"
                        if source_count
                        else "当前问题无需外部来源"
                    )
                ),
            ),
            ProcessStep(
                kind="result",
                label="生成结果",
                detail=judgement,
            ),
        ]
        if self.pending_action is not None:
            steps.append(
                ProcessStep(
                    kind="action",
                    label="动作边界",
                    detail="等待用户确认；尚未下单、付款或执行外部动作",
                    status=ProcessStepStatus.WAITING,
                )
            )
        else:
            steps.append(
                ProcessStep(
                    kind="delivery",
                    label="形成交付",
                    detail="正文、来源、图片和真值边界已整理",
                )
            )
        if isinstance(generation, dict) and generation.get("degraded"):
            steps.append(
                ProcessStep(
                    kind="fallback",
                    label="降级处理",
                    detail=f"使用确定性兜底：{generation.get('error_code') or '模型不可用'}",
                    status=ProcessStepStatus.FAILED,
                )
            )
        summary = [
            step.detail if step.detail else step.label
            for step in steps[:4]
        ]
        return ExecutionProcess(summary=summary, steps=steps)

    def _build_affect(
        self,
        *,
        intent: str,
        degraded: bool = False,
        pending: bool = False,
    ) -> AffectSignal:
        if degraded:
            return AffectSignal(
                emoji="🛠️",
                label="需要补充或核验",
                tone="resilient",
            )
        if intent == "clarify":
            return AffectSignal(
                emoji="❓",
                label="等你补充",
                tone="attentive",
            )
        if pending:
            return AffectSignal(
                emoji="👀",
                label="等你确认",
                tone="attentive",
            )
        mapping = {
            "route": ("🧭", "认真排路线", "focused"),
            "plan_followup": ("🧭", "重新顺一顺", "focused"),
            "local_places": ("🍜", "找顺路的", "warm"),
            "place_followup": ("📍", "接着看这里", "curious"),
            "hotel": ("🏨", "挑落脚点", "attentive"),
            "tickets": ("🚄", "核对班次", "focused"),
            "community": ("🏙️", "梳理社区脉络", "curious"),
            "spu_saig": ("📚", "核对规则", "focused"),
            "weather": ("🌦️", "留意天气", "attentive"),
            "identity": ("👋", "在这儿", "friendly"),
        }
        emoji, label, tone = mapping.get(
            intent,
            ("✨", "整理好的", "friendly"),
        )
        return AffectSignal(emoji=emoji, label=label, tone=tone)

    def _build_delivery(
        self,
        *,
        text: str,
        citations: list[dict[str, Any]],
        media: list[dict[str, Any]],
        plan: dict[str, Any] | None,
        service_result: dict[str, Any] | None,
    ) -> dict[str, Any] | None:
        if self.task is None:
            return None
        if self.task.status in {
            TaskStatus.COLLECTING,
            TaskStatus.NEEDS_EVIDENCE,
            TaskStatus.REFUSED,
            TaskStatus.STOPPED,
        }:
            return None
        steps: list[str] = []
        if plan is not None:
            steps = [
                f"{index}. {stop.get('name')}（约 {stop.get('duration_minutes')} 分钟）"
                for index, stop in enumerate(plan.get("stops") or [], start=1)
                if isinstance(stop, dict) and stop.get("name")
            ]
        elif isinstance(service_result, dict):
            items = service_result.get("items")
            if isinstance(items, list):
                steps = [
                    str(item.get("name"))
                    for item in items[:4]
                    if isinstance(item, dict) and item.get("name")
                ]
        if not steps:
            steps = [
                str(item.get("title"))
                for item in citations[:4]
                if item.get("title")
            ]

        boundaries: list[str] = []
        if plan is not None and plan.get("truth_boundary"):
            boundaries.append(str(plan["truth_boundary"]))
        if isinstance(service_result, dict):
            boundary = str(service_result.get("truth_boundary") or "").strip()
            if boundary:
                boundaries.append(boundary)
        travel_order = self.task.order_type in {
            CityOrderType.HOTEL_RECOMMENDATION,
            CityOrderType.TICKET_RECOMMENDATION,
        }
        if not boundaries:
            boundaries.append(
                "当前没有取得联网网页来源；"
                if travel_order
                else "知识来自本地已归档资料；动态信息需在使用前重新核验。"
            )
        if travel_order and not any(
            (
                "不连接库存" in boundary
                or (
                    "不代订" in boundary
                    and "不付款" in boundary
                )
            )
            for boundary in boundaries
        ):
            boundaries.append(
                "仅抓取公开信息，不连接库存、不代订、不付款；"
                "价格、余票和时刻以官方页面为准。"
            )

        action_payload = None
        if self.pending_action is not None:
            action_payload = {
                "action_id": self.pending_action.get("action_id"),
                "action": self.pending_action.get("action"),
                "status": self.pending_action.get("status"),
                "preview": self.pending_action.get("preview"),
                "order_started": False,
            }
        delivery_sources = list(citations[:6])
        if isinstance(service_result, dict):
            service_source = str(service_result.get("source") or "").strip()
            if service_source and not any(
                str(item.get("file") or "") == service_source
                for item in delivery_sources
            ):
                service_entry = {
                    "title": str(
                        service_result.get("source_label")
                        or service_result.get("kind")
                        or "城市服务"
                    ),
                    "file": service_source,
                    "pages": [],
                }
                if service_result.get("kind") == "rail_fares":
                    service_entry.update(
                        {
                            "kind": "web",
                            "site_name": "中国铁路12306",
                        }
                    )
                delivery_sources.append(service_entry)
        if isinstance(plan, dict):
            plan_source = str(plan.get("source_file") or "").strip()
            if plan_source and not any(
                str(item.get("file") or "") == plan_source
                for item in delivery_sources
            ):
                delivery_sources.append(
                    {
                        "title": str(plan.get("title") or "路线候选"),
                        "file": plan_source,
                        "pages": list(plan.get("source_pages") or []),
                    }
                )
        if travel_order and not delivery_sources:
            return None
        return {
            "delivery_id": f"delivery-{uuid4().hex[:16]}",
            "task_id": self.task.task_id,
            "revision": self.task.revision,
            "order_type": self.task.order_type.value,
            "title": (
                "高铁查询结果"
                if (
                    isinstance(service_result, dict)
                    and service_result.get("kind") == "rail_fares"
                )
                else f"{_display_order_label(self.task)}交付"
            ),
            "summary": re.sub(r"\s+", " ", text).strip()[:240],
            "steps": steps,
            "constraints": dict(self.task.constraints),
            "sources": delivery_sources[:6],
            "media_count": len(media),
            "action": action_payload,
            "status": "READY",
            "truth_boundary": "；".join(dict.fromkeys(boundaries)),
            "updated_at": _now().isoformat(),
        }

    def _knowledge_hits_for_turn(
        self,
        text: str,
        intent: str,
    ) -> list[ContentHit]:
        if is_low_information_knowledge_query(text):
            return []
        if is_action_request(text) and not has_explicit_knowledge_request(text):
            return []
        if is_live_information_request(text):
            return []
        exact_entity = _has_exact_knowledge_entity(self.content, text)
        if not should_retrieve_knowledge(
            intent,
            exact_entity=exact_entity,
        ):
            return []
        allow_general = intent == "general" and exact_entity
        semantic_scores = (
            self.semantic_index.search(text).scores
            if intent != "general" or allow_general
            else {}
        )
        decision = retrieve_hybrid(
            self.content,
            query=text,
            intent=intent,
            allow_general=allow_general,
            semantic_scores=semantic_scores,
            top_k=4,
        )
        accepted = (
            decision.status == "READY"
            if intent == "general"
            else decision.status in {"READY", "PARTIAL"}
        )
        return list(decision.hits) if accepted else []

    def _clarification_prompt(
        self,
        text: str,
        intent: str,
        task: TaskState,
    ) -> str | None:
        del text
        if intent == "clarify":
            if self.language_mode == "en":
                return (
                    "That message looks incomplete. Would you like a route, "
                    "a transport comparison, Wuhan information, or something else?"
                )
            return (
                "你这句话好像没说完。你是想查路线、买票、了解武汉，"
                "还是办别的事？"
            )
        if task.order_type in {
            CityOrderType.SHORT_ROUTE,
            CityOrderType.HOTEL_RECOMMENDATION,
            CityOrderType.TICKET_RECOMMENDATION,
        }:
            return TaskRuntime.clarification_prompt(task)
        return None

    def _classify_intent(self, text: str) -> str:
        if re.search(
            r"现在(?:是)?(?:几点|什么时间|什么时候)|"
            r"当前(?:时间|时刻|日期)|现在时间|"
            r"今天(?:是)?(?:几号|什么日期|几月几号|星期几|周几)|"
            r"(?:今天|现在)是星期几|当地(?:时间|日期)|系统时间|"
            r"中央标准时间|"
            r"\b(?:what time is it|what's the time|current time|"
            r"today's date|what day is it|date today|local time)\b",
            text,
            re.IGNORECASE,
        ):
            return "time"
        if is_incomplete_utterance(text):
            return "clarify"
        if is_low_information_knowledge_query(text):
            return "clarify"
        if (
            self.last_plan
            and re.search(r"改成|调整为|重新规划", text)
            and re.search(r"分钟|小时", text)
        ):
            return "route"
        if (
            self.task is not None
            and self.task.order_type is CityOrderType.TICKET_RECOMMENDATION
            and re.search(
                r"^(?:是|对|是的|确认|可以|继续)[。！!]?$|"
                r"(?:这是|按).{0,8}(?:测试|情景|演练|假设)",
                text,
            )
        ):
            return "ticket_followup"
        if (
            self.task is not None
            and self.task.order_type is CityOrderType.TICKET_RECOMMENDATION
            and re.search(
                r"今天|明天|后天|今晚|明早|上午|下午|晚上|早上|最晚|到达|"
                r"\d{1,2}\s*(?:点|时)",
                text,
            )
            and not re.search(
                r"天气|气温|下雨|路线|吃饭|社区|武汉|酒店|宾馆|"
                r"先别买|不要买|哪些.*(?:查到|查|估|过期|执行)|"
                r"查到.*(?:估|过期)|未执行|会过期|失效",
                text,
            )
        ):
            return "tickets"
        if (
            self.task is not None
            and self.task.order_type is CityOrderType.TICKET_RECOMMENDATION
            and re.search(
                r"先别买|不要买|别买|别下单|别付款|"
                r"哪些.*(?:查到|查|估|过期|执行)|"
                r"查到.*(?:估|过期)|未执行|会过期|失效",
                text,
            )
        ):
            return "ticket_followup"
        if (
            self.last_plan
            and not re.search(r"\d+\s*(?:分钟|小时)", text)
            and re.search(
                r"带.{0,4}(?:老人|孩子|小孩)|少走|不.*折返|"
                r"避免.*折返|雨大|下雨|雨天|室内|给我一版|换一版|"
                r"调整|缩短|延长",
                text,
            )
        ):
            return "route"
        if (
            self.last_plan
            and not re.search(r"\d+\s*分钟|\d+\s*小时|改成|调整为|重新规划", text)
            and re.search(
                r"第[一二三四五六七八九十0-9]+个|"
                r"第[一二三四五六七八九十0-9]+站|下一站|上一站|"
                r"这条路线|刚才.*路线",
                text,
            )
        ):
            return "plan_followup"
        if self.last_places and re.search(
            r"刚才.*(地方|哪里|推荐|地点)|第[一二三四五]个|第一个|第二个",
            text,
        ):
            return "place_followup"
        if re.search(
            r"你(?:到底|究竟)?是谁|你叫什么|你是什么|介绍.*你自己|"
            r"你能做什么|你是干嘛",
            text,
        ):
            return "identity"
        if is_generic_product_spu_query(text):
            return "general"
        if has_generic_ticket_intent(text):
            return "tickets"
        if re.search(
            r"火车票|高铁票|动车票|飞机票|机票|航班|车次|班次|"
            r"12306|余票|时刻表|铁路|高铁和飞机|飞机和|高铁还是|"
            r"(?:查|看|订|买|坐|乘).{0,10}(?:高铁|动车|火车|飞机)|"
            r"(?:高铁|动车|火车|飞机|航班).{0,12}"
            r"(?:票|时刻|班次|怎么去|去|到|走|查|看|订|买)|"
            r"\b(?:train|rail|flight|airfare|plane).{0,16}"
            r"(?:ticket|timetable|schedule|booking|look|check)",
            text,
            re.IGNORECASE,
        ):
            return "tickets"
        if re.search(
            r"酒店|宾馆|住宿|住哪|民宿|旅馆|客房|房间|落脚",
            text,
        ):
            return "hotel"
        if re.search(
            r"智民里|光谷创新天地|AI\s*工坊|FDE|OPC|BIWEN|"
            r"AI\s*智能体体验区|智能体体验区|"
            r"数命\s*SPU\s*社区|数命社区|社区.*(?:参与|入驻|订单|工坊|关系)|"
            r"(?:参与|入驻).*社区",
            text,
            re.IGNORECASE,
        ) and not re.search(
            r"(?:\d+|[一二两三四五六七八九十百]+)\s*(?:分钟|小时)|"
            r"路线|规划|怎么走|从.+到",
            text,
        ):
            return "community"
        if (
            re.search(
                r"SPU|SAIG|U\s*=\s*P\s*\^?\s*S|超级个体单元|"
                r"(?:一个|个体|单人).{0,4}(?:人)?\s*[\+加和]\s*AI.{0,12}"
                r"(?:生产单元|生产力)|"
                r"(?:比赛|赛事).{0,16}(?:比.*模型|模型多|城市接待员|接待员)|"
                r"(?:比.*模型|模型多).{0,16}(?:比赛|赛事)|"
                r"知识产权|参赛作品|比赛期间|比赛成果|108\s*(?:个)?席位|"
                r"四项比赛能力|线下入围|"
                r"(?:判断|决策|责任).{0,20}(?:错|失误|不可靠).{0,30}"
                r"(?:AI|人工智能).{0,20}(?:放大|扩大)|"
                r"(?:AI|人工智能).{0,20}(?:放大|扩大).{0,20}"
                r"(?:判断|错误|偏差)",
                text,
                re.IGNORECASE,
            )
            and not re.search(
                r"\d+\s*(?:分钟|小时)|半天|半日|"
                r"怎么走|从.+到|规划.*路线|路线.*规划",
                text,
            )
        ):
            return "spu_saig"
        if re.search(
            r"票价|预约|闭馆|船班|客流|临时关闭|动态信息|"
            r"出发前.*(?:查|核验|复核)|行前.*(?:查|核验|复核)",
            text,
        ) and not re.search(r"天气(?:预报|怎么样|如何|多少度)", text):
            return "wuhan"
        if re.search(r"分钟|小时", text) and re.search(
            r"路线|行程|规划|安排|怎么走|停留|散步|逛",
            text,
        ):
            return "route"
        if re.search(r"路线|规划|安排.*行程|行程.*安排", text):
            return "route"
        if re.search(r"怎么走", text) and not re.search(
            r"流程|订单|任务|交付|方案|步骤",
            text,
        ):
            return "route"
        if re.search(r"分钟|小时", text) and re.search(
            r"从.+到|起点|终点|折返|走走|走一|走到|走段|步行|骑行|逛|"
            r"溜达|散步|停留|出发|到达|东湖|黄鹤楼|长江大桥|江汉路|"
            r"江汉关|黎黄陂路|老汉口|智民里",
            text,
        ):
            return "route"
        if re.search(r"天气|气温|下雨|带伞|冷不冷|热不热", text):
            return "weather"
        if re.search(
            r"过早.*(?:是什么|为什么|怎么体验|第一次)|"
            r"(?:是什么|为什么|怎么体验).*过早",
            text,
        ):
            return "wuhan"
        if re.search(
            r"智民里|光谷创新天地|AI\s*工坊|FDE|OPC|BIWEN|"
            r"AI\s*智能体体验区|智能体体验区|"
            r"数命\s*SPU\s*社区|数命社区|社区.*(?:参与|入驻|订单|工坊|关系)|"
            r"(?:参与|入驻).*社区",
            text,
            re.IGNORECASE,
        ):
            return "community"
        if re.search(
            r"武汉|江城|两江三镇|两江交汇|汉口|汉阳|武昌|黄鹤楼|东湖|"
            r"长江|汉水|两江|长江大桥|湖北省博物馆|江汉关|黎黄陂路|"
            r"巴公房子|老汉口",
            text,
        ) and re.search(
            r"为什么|是什么|怎么理解|介绍|看点|半日线|串成|"
            r"带.{0,6}(?:老人|孩子|小孩|亲子)|"
            r"(?:老人|孩子|小孩).{0,8}(?:逛|游|参观|骑行)|"
            r"适合.*(?:游|逛|慢游|骑行|亲子|孩子|老人|参观|玩)|"
            r"怎么体验|怎么组成|文脉线|"
            r"在哪里|形成什么|城市格局|怎么讲|讲解|怎么串|如何串|"
            r"指什么|具体指|怎么组织|如何组织|哪些层次|哪些方面|"
            r"说明.*(?:层次|特点)|代表什么|有什么特点",
            text,
        ):
            return "wuhan"
        if re.search(
            r"SPU|SAIG|U\s*=\s*P\s*\^?\s*S|超级个体单元|"
            r"(?:一个|个体|单人).{0,4}(?:人)?\s*[\+加和]\s*AI.{0,12}"
            r"(?:生产单元|生产力)|"
            r"(?:比赛|赛事).{0,16}(?:比.*模型|模型多|城市接待员|接待员)|"
            r"(?:比.*模型|模型多).{0,16}(?:比赛|赛事)|"
            r"知识产权|参赛作品|比赛期间|比赛成果|108\s*(?:个)?席位|"
            r"四项比赛能力|线下入围|"
            r"(?:判断|决策|责任).{0,20}(?:错|失误|不可靠).{0,30}"
            r"(?:AI|人工智能).{0,20}(?:放大|扩大)|"
            r"(?:AI|人工智能).{0,20}(?:放大|扩大).{0,20}"
            r"(?:判断|错误|偏差)",
            text,
            re.IGNORECASE,
        ):
            return "spu_saig"
        if re.search(
            r"饿|馋|想吃|吃点|好吃|吃饭|吃什么|餐厅|饭店|馆子|小吃|"
            r"美食|过早|宵夜|烧烤|火锅|咖啡|奶茶|甜品|热乎|汤|面|"
            r"附近.*店|找个.*店|早饭|午饭|晚饭|夜宵|宵夜|"
            r"烟火气|坐坐|聚一聚|聚餐|饭局|湖北菜|本地菜|坐得舒服",
            text,
        ):
            return "local_places"
        if "去哪" in text:
            return "route"
        if re.search(
            r"江边|江滩|东湖|绿道|昙华林|黎黄陂路|汉口老街|"
            r"散步|走走|逛逛|遛弯|看夜景|逛街|商场|购物",
            text,
        ):
            return "local_places"
        if "社区" in text:
            return "community"
        if re.search(r"数命", text, re.IGNORECASE):
            return "spu_saig"
        if (
            re.search(r"武汉|江城|汉口|黄鹤楼|东湖", text)
            and asks_for_knowledge_context(text)
        ):
            return "wuhan"
        return "general"

    def _extract_minutes(self, text: str, default: int) -> int:
        hours = re.search(r"(\d+)\s*小时", text)
        minutes = re.search(r"(\d+)\s*分钟", text)
        if hours:
            return max(30, int(hours.group(1)) * 60)
        if minutes:
            return max(30, int(minutes.group(1)))
        chinese_numbers = {
            "三十": 30,
            "四十": 40,
            "五十": 50,
            "六十": 60,
            "九十": 90,
            "一百": 100,
        }
        for word, value in chinese_numbers.items():
            if f"{word}分钟" in text:
                return value
        return default

    def _narrator_session_context(self) -> dict[str, Any]:
        pending_summary = None
        if self.pending_action:
            pending_summary = {
                key: self.pending_action.get(key)
                for key in (
                    "action",
                    "destination",
                    "adapter",
                    "requires_confirmation",
                    "status",
                )
                if key in self.pending_action
            }
        return {
            "current_time": _current_time_context(),
            "last_plan": self.last_plan,
            "last_places": self.last_places,
            "pending_action": pending_summary,
            "task": self.task.model_dump(mode="json") if self.task else None,
            "restored_notice": self.restored_notice,
            "language_mode": self.language_mode,
            "bilingual_enabled": self.bilingual_enabled,
        }

    @staticmethod
    def _language_mode_from_payload(
        payload: dict[str, Any],
        current: str,
    ) -> str:
        raw = str(payload.get("language_mode", "")).strip().lower()
        if raw in {"en", "en-us", "english"}:
            return "en"
        if raw in {"zh", "zh-cn", "chinese", "中文"}:
            return "zh-CN"
        if payload.get("bilingual"):
            return "en"
        return current if current in {"zh-CN", "en"} else "zh-CN"

    def _narrator_location_summary(self) -> dict[str, Any] | None:
        if self.location is None:
            return None
        summary: dict[str, Any] = {
            "accuracy_m": self.location.accuracy_m,
            "captured_at": self.location.captured_at.isoformat(),
            "source": self.location.source,
            "is_mock": self.location.is_mock,
            "freshness": self.freshness.value,
        }
        for key in ("display_address", "address_source", "address_level"):
            value = getattr(self.location, key)
            if value:
                summary[key] = value
        return summary

    def _followup_plan_answer(
        self,
        text: str,
        plan: dict[str, Any],
    ) -> str:
        stops = plan.get("stops") or []
        ordinal_map = {
            "一": 1,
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
        match = re.search(
            r"第([一二三四五六七八九十0-9]+)(?:个|站)",
            text,
        )
        index = None
        if match:
            raw = match.group(1)
            index = int(raw) if raw.isdigit() else ordinal_map.get(raw)
        if index is not None and 1 <= index <= len(stops):
            stop = stops[index - 1]
            return (
                f"刚才候选路线的第 {index} 站是“{stop['name']}”，"
                f"建议停留约 {stop['duration_minutes']} 分钟。"
                f"{stop['note']}。这仍是候选方案，开放状态和现场情况需重新核验。"
            )
        names = " → ".join(str(stop["name"]) for stop in stops)
        return (
            f"刚才的候选路线是：{names}。"
            "你可以继续问具体第几站、缩短时间或调整终点。"
        )

    def _facts_answer(
        self,
        intent: str,
        hits: list[ContentHit],
        text: str = "",
    ) -> str:
        if intent == "identity":
            return (
                "我是你的城市 AI 接待员，当前在武汉做演示。能陪你逛街区、"
                "查天气、找吃饭和逛街的地方、排路线，也能帮你准备地图入口。"
                "你可以直接说想做什么。"
            )
        if intent == "community":
            knowledge = self._knowledge_answer(hits, max_chars=560)
            comparison = ""
            if re.search(r"共享办公|普通共享|工位|有什么区别|区别", text):
                comparison = (
                    " 它不是只提供工位的普通共享办公，而是把共享工坊、"
                    "真实订单、项目交付和人才培养连在一起。"
                )
            if knowledge:
                return (
                    f"数命社区就是数命 SPU 社区。{knowledge}{comparison} "
                    "你想继续了解智民里、光谷，"
                    "还是订单、FDE 和 OPC 怎么参与？"
                )
            return (
                "数命社区现在在江岸智民里和光谷。这里把真实订单、AI 工坊和"
                "交付人才放在一起，不是只供参观的展厅。"
                "你是想看社区环境，还是了解怎么参与？"
            )
        if intent == "spu_saig":
            supplement = self.content.search(
                "独立判断 调用AI 组织任务 完成交付 承担责任",
                tags={"spu"},
                top_k=2,
            )
            merged = list(hits)
            seen_ids = {str(hit.card.get("id")) for hit in hits}
            targeted_queries: list[tuple[str, str]] = [
                (
                    r"赛程|几天|几点|多长时间|12月|16小时|签到|彩排",
                    "SAIG 当前赛程 签到彩排 12月17 12月18 12月19 10:00 18:00 16小时",
                ),
                (
                    r"入围|108|席位|名额|赛区|人气榜",
                    "SAIG 线下入围 108 席位 人气榜 三个赛区 15",
                ),
                (
                    r"报名|视频|组队|收费|提交|产品体验",
                    "SAIG 报名与作品提交 免费 个人赛 视频 可访问",
                ),
                (
                    r"评分|市场验证|40%|60%|最终成绩|公开",
                    "SAIG 最终评分 市场验证 现场40% 市场验证60% 2027",
                ),
                (
                    r"知识产权|版权|成果|转让",
                    "SAIG 知识产权 参赛前成果 参赛期间成果",
                ),
            ]
            for pattern, query in targeted_queries:
                if not re.search(pattern, text):
                    continue
                for hit in self.content.search(query, tags={"saig"}, top_k=2):
                    hit_id = str(hit.card.get("id"))
                    if hit_id not in seen_ids:
                        merged.append(hit)
                        seen_ids.add(hit_id)
            for hit in supplement:
                hit_id = str(hit.card.get("id"))
                if hit_id not in seen_ids:
                    merged.append(hit)
                    seen_ids.add(hit_id)
            if any(
                str(hit.card.get("id", "")).startswith("spu-")
                for hit in hits
            ) and supplement:
                five_abilities = [
                    hit for hit in supplement
                    if hit.card.get("id") == "spu-five-abilities"
                ]
                if five_abilities:
                    merged = [hits[0], five_abilities[0], *hits[1:]]
            knowledge = self._knowledge_answer(
                merged,
                max_chars=1100,
                max_cards=6,
            )
            if knowledge:
                return (
                    f"{knowledge} 你想先看 SPU 的五项能力，"
                    "还是 SAIG 的具体比赛方式？"
                )
            return (
                "SPU 不是“会几个 AI 工具”的人，而是能独立判断、组织 AI "
                "完成任务并承担结果的人。数命用 U = P^S 表示：P 是人的判断"
                "和责任，S 是 AI 放大的能力。你想先听一个具体例子，还是看"
                "SAIG 怎么考这项能力？"
            )
        if intent == "wuhan":
            targeted: list[ContentHit] = []
            search_groups = (
                (
                    r"交通|地铁|轮渡|跨江|跨区|折返|末班",
                    "武汉地铁 轮渡 跨江 跨区 移动 折返 末班",
                ),
                (
                    r"博物馆|东湖|武汉大学|楚河汉街|文脉|听涛|凌波门",
                    "湖北省博物馆 东湖 听涛 凌波门 武汉大学 楚河汉街",
                ),
                (
                    r"三镇|武昌|汉口|汉阳|两江|江城",
                    "武汉 两江三镇 武昌 汉口 汉阳 城市空间",
                ),
                (
                    r"开埠|江汉关|黎黄陂路|巴公房子|里份|老建筑",
                    "老汉口建筑 江汉关 江汉路 黎黄陂路 巴公房子 里份",
                ),
                (
                    r"动态信息|开放时间|票价|预约|闭馆|船班|天气|交通|"
                    r"客流|临时关闭|复核|核验|行前|离线资料|不能凭",
                    "武汉信息何时必须重新核验 开放时间 票价 预约 "
                    "天气 交通 客流 临时关闭",
                ),
            )
            for pattern, query in search_groups:
                if not re.search(pattern, text):
                    continue
                targeted.extend(self.content.search(query, tags={"wuhan"}, top_k=3))
            merged: list[ContentHit] = []
            seen_ids: set[str] = set()
            for hit in [*targeted, *hits]:
                hit_id = str(hit.card.get("id"))
                if hit_id in seen_ids:
                    continue
                merged.append(hit)
                seen_ids.add(hit_id)
            complex_question = bool(
                targeted
                or re.search(
                    r"为什么|怎么理解|怎么组成|文脉线|交通|动态|复核|核验",
                    text,
                )
            )
            knowledge = self._knowledge_answer(
                merged,
                max_chars=520 if complex_question else 110,
                max_cards=4 if complex_question else 1,
            )
        else:
            knowledge = self._knowledge_answer(hits)
        if knowledge:
            return knowledge
        return (
            "我可以继续介绍武汉、说明数命 SPU 社区、制定短时行程，"
            "或者解释 SPU 与 SAIG。你准备先了解哪一项？"
        )

    @staticmethod
    def _web_search_fallback(trace: WebSearchTrace) -> str:
        lines: list[str] = []
        for index, source in enumerate(trace.sources[:MAX_WEB_CARDS], start=1):
            body = (
                source.summary
                if len(source.summary) > len(source.snippet)
                else (source.page_excerpt or source.snippet)
            )
            body = re.sub(r"\s+", " ", body).strip()[:240]
            lines.append(
                f"[W{index}] {source.title}：{body}"
                f"（{source.site_name}）"
            )
        accessed_at = (
            trace.sources[0].accessed_at if trace.sources else ""
        )
        return (
            "我联网查到这些近期来源：\n"
            + "\n".join(lines)
            + f"\n访问时间 {accessed_at}。"
            "这是联网检索摘要，请点来源核验；网页内容可能过期。"
        )

    @staticmethod
    def _travel_recommendation_pending(intent: str) -> str:
        subject = "住宿" if intent == "hotel" else "车次或航班"
        return (
            f"我可以查询公开的{subject}候选，但当前没有拿到可核验的实时报价。"
            "不会把普通网页摘要冒充票价，也不会代订或付款。"
        )

    def _rail_fare_turn(
        self,
        task: TaskState,
        text: str,
    ) -> tuple[bool, dict[str, Any] | None, str, bool] | None:
        if self.rail_fares is None:
            return None
        modes = list(task.constraints.get("travel_modes") or [])
        if modes and "rail" not in modes:
            return None
        origin = str(task.constraints.get("travel_origin") or "").strip()
        destination = str(
            task.constraints.get("travel_destination") or ""
        ).strip()
        travel_time = str(task.constraints.get("travel_time") or "").strip()
        if not origin or not destination or not travel_time:
            return None
        try:
            result = self.rail_fares.search(
                origin=origin,
                destination=destination,
                departure_text=f"{travel_time} {text}",
            )
        except RailFareError as exc:
            return (
                True,
                None,
                self._rail_fares_unavailable(origin, destination, exc),
                False,
            )
        answer = self._rail_fares_answer(result)
        if "flight" in modes:
            answer += (
                "\n\n这轮先把高铁结果做实；航班实时报价接口还没有接通，"
                "我不拿网页摘要冒充航班票价。"
            )
        return True, result, answer, True

    @staticmethod
    def _rail_fares_answer(result: dict[str, Any]) -> str:
        items = list(result.get("items") or [])
        lines = [
            f"{result.get('origin')}到{result.get('destination')}，"
            f"{result.get('departure_date')}，"
            f"我在 12306 查到 {len(items)} 个有报价的车次："
        ]
        for item in items[:6]:
            seat = item.get("best_seat") or {}
            lines.append(
                f"{item.get('code')} {item.get('start_time')}→"
                f"{item.get('arrive_time')}，{item.get('duration')}，"
                f"{seat.get('name') or '最低价席别'} "
                f"¥{seat.get('price_cny')}，"
                f"{seat.get('remaining') or '余票状态未知'}"
            )
        lines.append(
            f"查询时间 {result.get('observed_at')}。"
            "这是 12306 当前页面报价和余票，支付时可能变化；"
            "我没有登录、抢票、代购或付款。"
        )
        return "\n".join(lines)

    @staticmethod
    def _rail_fares_unavailable(
        origin: str,
        destination: str,
        error: RailFareError,
    ) -> str:
        if error.code == "RAIL_STATION_NOT_FOUND":
            return (
                f"我没在 12306 车站表里找到“{error.detail}”。"
                "请说具体城市或车站，例如武汉、上海虹桥。"
            )
        if error.code in {"RAIL_NO_TRAINS", "RAIL_NO_PRICES"}:
            return (
                f"12306 这轮没有返回 {origin}到{destination} 的可核验票价。"
                "可能是日期超出预售期、已售罄或页面变化；"
                "我不编造价格，也不会转用普通网页摘要冒充实时票价。"
            )
        return (
            f"这轮暂时没拿到 12306 的 {origin}到{destination} 报价"
            f"（{error.code}）。我不会猜票价；稍后可以再查一次。"
        )

    @staticmethod
    def _ticket_followup_answer(text: str, language_mode: str) -> str:
        scenario = bool(
            re.search(r"这是测试|测试|情景演练|情景|演练|假设", text)
        )
        if language_mode == "en":
            if scenario:
                return (
                    "Understood. I will continue the same transport task as a "
                    "test or scenario, using your stated departure city as a "
                    "temporary assumption. I will not buy, reserve or pay for "
                    "any ticket, or place a third-party order."
                )
            return (
                "For this review I keep four layers separate: checked facts, "
                "estimates, information that will expire, and actions not "
                "executed. No verifiable train or flight source is available "
                "in this turn, so I will not present timetable, fare or "
                "availability as checked. No ticket was bought, reserved or "
                "paid for."
            )
        if scenario:
            return (
                "明白，按测试/情景演练继续处理这张票务任务；"
                "仍按你口述的武汉出发作为临时假设，"
                "不会购票、付款、占座或调用第三方下单。"
            )
        return (
            "这次复核分四层说明："
            "查到的是——本轮没有拿到可核验的车次、航班、余票或票价来源，"
            "所以不把具体班次写成事实；当前设备时间和定位冲突属于系统状态。"
            "估算的是——只能按会议时间和市内接驳留出一般性缓冲，"
            "具体车次仍要用官方页面核验。"
            "会过期的是——车次/航班计划、余票、票价、天气和运行图。"
            "未执行的是——没有购票、付款、占座或第三方下单。"
        )

    @staticmethod
    def _web_search_unavailable(trace: WebSearchTrace) -> str:
        if trace.reason_code == "SEARCH_KEY_MISSING":
            return (
                "联网搜索还没有配置搜索 Key，我先不使用未核验网页。"
                "你可以在设置里配置博查或 Tavily。"
            )
        if trace.reason_code == "SEARCH_DISABLED":
            return "联网搜索当前是关闭状态，我先使用本地资料回答。"
        return "联网搜索暂时没有拿到可靠结果，我先不把未核验网页当成事实。"

    def _general_answer(self, hits: list[ContentHit]) -> str:
        knowledge = self._knowledge_answer(
            hits,
            max_chars=760,
            max_cards=4,
        )
        if knowledge:
            return knowledge
        return (
            "我在。刚才这句我没判断出具体需求。"
            "你想问武汉、路线、天气、吃饭，还是数命 SPU/SAIG？"
        )

    def _knowledge_answer(
        self,
        hits: list[ContentHit],
        *,
        max_chars: int = 520,
        max_cards: int = 3,
    ) -> str:
        parts: list[str] = []
        seen: set[str] = set()
        total = 0
        for hit in hits[:max_cards]:
            text = str(hit.card.get("text", "")).strip()
            if not text or text in seen:
                continue
            if parts and total + len(text) > max_chars:
                break
            parts.append(text)
            seen.add(text)
            total += len(text)
        return " ".join(parts)

    def _external_media_for_cards(
        self,
        text: str,
        hits: list[ContentHit],
    ) -> list[dict[str, Any]]:
        if self.image_retriever is None:
            return []
        if not any(hit.card.get("media_refs") for hit in hits[:3]):
            return []
        query = ""
        for hit in hits[:3]:
            for media in hit.card.get("media_refs", []):
                if isinstance(media, dict):
                    query = str(media.get("external_query", "")).strip()
                    if query:
                        break
            if query:
                break
        if not query:
            query = text.strip()
            if (
                len(query) > 50
                or re.search(r"分钟|小时|路线|行程|规划|怎么走", query)
            ) and hits:
                query = str(hits[0].card.get("title", query))
        try:
            return self.image_retriever.search(query, limit=1)
        except DomesticImageError:
            return []

    def _weather_answer(self, weather: dict[str, Any]) -> str:
        return (
            f"预报说{weather['city']}{weather['day_label']}是{weather['condition']}，"
            f"{weather['low_c']:.0f}到{weather['high_c']:.0f}度，"
            f"降雨概率{weather['precipitation_probability']}%。"
        )

    def _attach_care(
        self,
        service_result: dict[str, Any],
        intent: str,
        weather: dict[str, Any] | None,
        lead_speech: str = "",
    ) -> str:
        care_intent = intent
        if intent == "local_places":
            query = str(service_result.get("query") or "")
            if re.search(r"江边|江滩|散步|走走|逛逛|夜景", query):
                care_intent = "walk"
            elif re.search(
                r"饿|馋|想吃|吃点|好吃|吃饭|餐厅|饭店|馆子|小吃|"
                r"美食|过早|宵夜|烧烤|火锅|热乎|汤|面",
                query,
            ):
                care_intent = "food_places"
        care = self.services.care_hint(
            location=self._narrator_location_summary(),
            weather=weather,
            intent=care_intent,
        )
        care_text = care["text"]
        if not care_text:
            return ""
        service_result["care_text"] = care_text
        if lead_speech:
            service_result["care_speech"] = f"{lead_speech}{care['speech_text']}"
        elif intent == "weather" and weather is not None:
            service_result["care_speech"] = (
                f"{weather['city']}{weather['day_label']}{weather['condition']}，"
                f"{weather['low_c']:.0f}到{weather['high_c']:.0f}度。"
                f"{care['speech_text']}"
            )
        else:
            service_result["care_speech"] = care["speech_text"]
        service_result["care_trigger"] = care["trigger"]
        return care_text

    def _places_answer(self, places: dict[str, Any]) -> str:
        items = places.get("items") or []
        query = str(places.get("query") or "")
        names = "、".join(str(item["name"]) for item in items[:3])
        quiet_note = (
            "目录无法保证安静程度，建议错峰并先电话确认。"
            if re.search(r"安静|清静|不(?:太|想)?.*吵|别(?:太)?吵", query)
            else ""
        )
        if re.search(r"江边|江滩|散步|走走|逛逛|夜景", query):
            return f"想慢慢走，可以就近去{names}。挑离你顺路的一段，不用为了打卡赶路。"
        if re.search(r"咖啡|甜品|坐着|歇", query):
            return f"想坐下来缓一缓，可以看{names}。先挑近的，别为了打卡绕远。"
        if re.search(r"热乎|汤|面", query):
            return (
                f"想吃热乎的，可以去{names}。"
                "先挑离你近、顺路的一家；热干面、糊汤粉、牛肉粉这类更合适。"
            )
        if re.search(r"聚餐|湖北菜|本地菜|饭局|坐得舒服", query):
            return (
                f"想聚餐吃本地菜，可以优先看{names}。"
                "先按人数、预算和是否需要包间在地图里核验，"
                "不要只凭街区名就认定一定有合适餐厅。"
                f"{quiet_note}"
            )
        if re.search(r"逛街|商场|购物", query) and re.search(
            r"吃饭|吃|美食|咖啡|餐厅",
            query,
        ):
            return (
                f"可以边逛边吃，优先看{names}。先挑一个街区，"
                "再在附近找吃饭或咖啡的地方，别为了多点位来回折返。"
            )
        if re.search(
            r"饿|馋|想吃|吃点|好吃|吃饭|餐厅|饭店|馆子|小吃|美食|"
            r"过早|宵夜|烧烤|火锅|热乎|汤|面",
            query,
        ):
            return (
                f"吃饭就在附近挑一处：{names}。"
                "找一家顺路的先吃，不用为了网红店跑远。"
                f"{quiet_note}"
            )
        return (
            f"可以先把{names}作为吃饭或就近停留的候选，"
            f"都在{places['scope']}这一带；营业和座位仍需现场核验。"
        )

    def _places_followup_answer(
        self,
        text: str,
        places: list[dict[str, Any]],
    ) -> str:
        index = 0
        if re.search(r"第二个|第二处|下一处", text):
            index = min(1, len(places) - 1)
        place = places[index]
        return (
            f"刚才提到的是{place['name']}，在{place['area']}一带。"
            f"{place['summary']}"
        )

    def _route_answer(
        self,
        plan: dict[str, Any],
        hits: list[ContentHit],
        proposal: dict[str, Any],
    ) -> str:
        stops = " → ".join(stop["name"] for stop in plan["stops"])
        source_note = "参考《2026 武汉旅游产品手册》相关线路页" if hits else ""
        title = str(plan.get("title") or "武汉城市路线")
        origin = str(plan.get("origin") or "").strip()
        origin_note = (
            f"从{origin}出发，"
            if origin and origin not in {"当前位置", "武汉"}
            else ""
        )
        changes = [
            str(item).strip()
            for item in (plan.get("change_summary") or [])
            if str(item).strip()
        ]
        adaptation = [
            str(item).strip()
            for item in (plan.get("adaptation") or [])
            if str(item).strip()
        ]
        change_note = ""
        if changes or adaptation:
            details = "；".join([*changes, *adaptation])
            change_note = f"这次已按你的新条件重排：{details}。"
        return (
            f"{origin_note}先给你一条“{title}”，"
            f"约 {plan['estimated_total_minutes']} 分钟："
            f"{stops}。这是候选停留时间，不含精确交通与排队；"
            "要导航我再准备入口。"
            f"{change_note}开放、天气和客流出发前再核验。{source_note}"
        )

    def _route_destination(self, plan: dict[str, Any]) -> str:
        stops = plan.get("stops") or []
        if not stops:
            return "江汉关"
        name = str(stops[0].get("name", "江汉关")).strip()
        for prefix in ("步行至", "前往"):
            if name.startswith(prefix):
                name = name[len(prefix):].strip()
        return name or "江汉关"


class SessionManager:
    def __init__(
        self,
        content: ContentIndex,
        planner: RoutePlanner,
        actions: ActionGateway,
        ledger_dir: Path,
        narrator: Narrator | None = None,
        state_dir: Path | None = None,
        services: CityServiceClient | None = None,
        image_retriever: DomesticImageRetriever | None = None,
        max_media: int = 2,
        web_search: WebSearchController | None = None,
        rail_fares: RailFareClient | None = None,
    ) -> None:
        self.content = content
        self.planner = planner
        self.actions = actions
        self.ledger_dir = ledger_dir
        self.narrator = narrator or DeterministicNarrator()
        self.state_dir = state_dir or (ledger_dir.parent / "sessions")
        self.ledger_dir.mkdir(parents=True, exist_ok=True)
        self._ledger_directory_lock = StateDirectoryLock(self.ledger_dir)
        self._ledger_directory_lock.acquire()
        try:
            self.state_store = SessionStore(self.state_dir)
        except Exception:
            self._ledger_directory_lock.release()
            raise
        self.services = services or CityServiceClient(
            Path(__file__).resolve().parents[1] / "data" / "local_merchants.json"
        )
        self.web_search = web_search
        self.rail_fares = rail_fares
        self.image_retriever = image_retriever
        self.max_media = max(1, min(int(max_media), 3))
        self.sessions: dict[str, Session] = {}
        self._lock = RLock()
        self.snapshot_skip_count = 0
        self.snapshot_skip_reasons: list[str] = []
        self._restore_sessions()

    def close(self) -> None:
        self.state_store.close()
        self._ledger_directory_lock.release()

    def create(self) -> Session:
        with self._lock:
            session_id = f"saig-{uuid4().hex[:16]}"
            ledger = Ledger(self.ledger_dir / f"{session_id}.jsonl")
            session = Session(
                session_id=session_id,
                content=self.content,
                planner=self.planner,
                actions=self.actions,
                ledger=ledger,
                narrator=self.narrator,
                state_store=self.state_store,
                services=self.services,
                web_search=self.web_search,
                rail_fares=self.rail_fares,
                image_retriever=self.image_retriever,
                max_media=self.max_media,
            )
            self.sessions[session_id] = session
            session._persist()
            return session

    def get(self, session_id: str) -> Session | None:
        return self.sessions.get(session_id)

    def delete(self, session_id: str) -> bool:
        with self._lock:
            session = self.sessions.get(session_id)
            if session is None:
                return False
            snapshot_deleted = self.state_store.delete(session_id)
            ledger_deleted = session.ledger.delete()
            self.sessions.pop(session_id, None)
            return snapshot_deleted or ledger_deleted

    def set_narrator(self, narrator: Narrator) -> None:
        with self._lock:
            self.narrator = narrator
            for session in self.sessions.values():
                session.narrator = narrator

    def set_web_search(
        self,
        web_search: WebSearchController | None,
    ) -> None:
        with self._lock:
            self.web_search = web_search
            for session in self.sessions.values():
                session.web_search = web_search

    def process(self, session_id: str, event: ClientEvent) -> list[ServerEvent]:
        session = self.get(session_id)
        if session is None:
            raise KeyError(session_id)
        if event.session_id != session_id:
            raise ValueError("event session_id does not match route session_id")
        return session.process(event)

    def _restore_sessions(self) -> None:
        snapshots = self.state_store.load_all()
        self.snapshot_skip_count = self.state_store.last_skip_count
        self.snapshot_skip_reasons = list(self.state_store.last_skip_reasons)
        for snapshot in snapshots:
            session_id = str(snapshot.get("session_id"))
            try:
                ledger = Ledger(self.ledger_dir / f"{session_id}.jsonl")
                session = Session.restore(
                    snapshot,
                    content=self.content,
                    planner=self.planner,
                    actions=self.actions,
                    ledger=ledger,
                    narrator=self.narrator,
                    state_store=self.state_store,
                    services=self.services,
                    web_search=self.web_search,
                    rail_fares=self.rail_fares,
                    image_retriever=self.image_retriever,
                    max_media=self.max_media,
                )
            except Exception as exc:
                self.snapshot_skip_count += 1
                self.snapshot_skip_reasons.append(
                    f"{session_id}:{type(exc).__name__}"
                )
                continue
            self.sessions[session_id] = session

