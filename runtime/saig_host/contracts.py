from __future__ import annotations

from datetime import datetime, timezone
from enum import StrEnum
from typing import Any, Literal
from uuid import uuid4

from pydantic import BaseModel, Field, field_validator


def utc_now() -> datetime:
    return datetime.now(timezone.utc)


class Freshness(StrEnum):
    FRESH = "FRESH"
    STALE = "STALE"
    EXPIRED = "EXPIRED"
    UNKNOWN = "UNKNOWN"


class SessionState(StrEnum):
    IDLE = "IDLE"
    LISTENING = "LISTENING"
    THINKING = "THINKING"
    SPEAKING = "SPEAKING"
    WAITING_CONFIRMATION = "WAITING_CONFIRMATION"
    EXECUTING = "EXECUTING"
    COMPLETE = "COMPLETE"
    INTERRUPTED = "INTERRUPTED"
    ERROR = "ERROR"


class TaskStatus(StrEnum):
    COLLECTING = "COLLECTING"
    PLANNING = "PLANNING"
    WAITING_CONFIRMATION = "WAITING_CONFIRMATION"
    COMPLETE = "COMPLETE"
    NEEDS_EVIDENCE = "NEEDS_EVIDENCE"
    REFUSED = "REFUSED"
    STOPPED = "STOPPED"
    UNAUDITED_LOCAL = "UNAUDITED_LOCAL"
    INTERRUPTED = "INTERRUPTED"
    CANCELLED = "CANCELLED"
    ERROR = "ERROR"


class CityOrderType(StrEnum):
    LOCAL_TIME = "LOCAL_TIME"
    WUHAN_GUIDE = "WUHAN_GUIDE"
    SHORT_ROUTE = "SHORT_ROUTE"
    FOOD_LEISURE = "FOOD_LEISURE"
    HOTEL_RECOMMENDATION = "HOTEL_RECOMMENDATION"
    TICKET_RECOMMENDATION = "TICKET_RECOMMENDATION"
    COMMUNITY = "COMMUNITY"
    SPU_SAIG = "SPU_SAIG"
    CITY_SERVICE = "CITY_SERVICE"
    GENERAL = "GENERAL"


class ProcessStepStatus(StrEnum):
    DONE = "DONE"
    ACTIVE = "ACTIVE"
    WAITING = "WAITING"
    FAILED = "FAILED"


class ClientEventType(StrEnum):
    HELLO = "hello"
    CONTEXT_UPDATE = "context_update"
    USER_MESSAGE = "user_message"
    INTERRUPT = "interrupt"
    RESUME = "resume"
    ACTION_CONFIRM = "action_confirm"
    ACTION_CANCEL = "action_cancel"


class ServerEventType(StrEnum):
    SESSION_STATE = "session_state"
    ASSISTANT_STARTED = "assistant_started"
    ASSISTANT_DELTA = "assistant_delta"
    ASSISTANT_COMPLETED = "assistant_completed"
    ASSISTANT_CANCELLED = "assistant_cancelled"
    ASSISTANT_MESSAGE = "assistant_message"
    PLAN_CANDIDATE = "plan_candidate"
    ACTION_PROPOSAL = "action_proposal"
    RECEIPT = "receipt"
    ERROR = "error"


class LocationSnapshot(BaseModel):
    latitude: float = Field(ge=-90, le=90)
    longitude: float = Field(ge=-180, le=180)
    accuracy_m: float = Field(gt=0)
    captured_at: datetime
    source: Literal["gps", "network", "manual", "browser", "mock"]
    is_mock: bool = False
    display_address: str | None = Field(default=None, max_length=512)
    address_source: str | None = Field(default=None, max_length=80)
    address_level: str | None = Field(default=None, max_length=32)

    @field_validator("captured_at")
    @classmethod
    def normalize_captured_at(cls, value: datetime) -> datetime:
        if value.tzinfo is None:
            return value.replace(tzinfo=timezone.utc)
        return value.astimezone(timezone.utc)

    def freshness(self, now: datetime | None = None) -> Freshness:
        current = (now or utc_now()).astimezone(timezone.utc)
        raw_age_seconds = (current - self.captured_at).total_seconds()
        if raw_age_seconds < -30:
            return Freshness.UNKNOWN
        age_seconds = max(0.0, raw_age_seconds)
        if self.accuracy_m > 500 and age_seconds > 300:
            return Freshness.UNKNOWN
        if age_seconds <= 60 and self.accuracy_m <= 100:
            return Freshness.FRESH
        if age_seconds <= 300 and self.accuracy_m <= 500:
            return Freshness.STALE
        return Freshness.EXPIRED


class ClientEvent(BaseModel):
    type: ClientEventType
    session_id: str
    seq: int | None = Field(default=None, ge=1)
    occurred_at: datetime = Field(default_factory=utc_now)
    payload: dict[str, Any] = Field(default_factory=dict)

    @field_validator("occurred_at")
    @classmethod
    def normalize_occurred_at(cls, value: datetime) -> datetime:
        if value.tzinfo is None:
            return value.replace(tzinfo=timezone.utc)
        return value.astimezone(timezone.utc)


class ServerEvent(BaseModel):
    event_id: str = Field(default_factory=lambda: str(uuid4()))
    type: ServerEventType
    session_id: str
    seq: int
    occurred_at: datetime = Field(default_factory=utc_now)
    state: SessionState
    payload: dict[str, Any] = Field(default_factory=dict)


class TaskState(BaseModel):
    task_id: str
    revision: int = Field(ge=1)
    order_type: CityOrderType
    goal: str = Field(min_length=1, max_length=240)
    status: TaskStatus = TaskStatus.PLANNING
    constraints: dict[str, Any] = Field(default_factory=dict)
    missing_info: list[str] = Field(default_factory=list)
    allowed_actions: list[str] = Field(default_factory=list)
    forbidden_actions: list[str] = Field(default_factory=list)
    change_summary: list[str] = Field(default_factory=list)
    delivery: dict[str, Any] | None = None
    created_at: datetime = Field(default_factory=utc_now)
    updated_at: datetime = Field(default_factory=utc_now)


class ProcessStep(BaseModel):
    kind: str
    label: str
    detail: str = ""
    status: ProcessStepStatus = ProcessStepStatus.DONE


class ExecutionProcess(BaseModel):
    summary: list[str] = Field(default_factory=list)
    steps: list[ProcessStep] = Field(default_factory=list)
    truth_boundary: str = (
        "这是可观察的执行摘要，不是模型原始思考过程或隐藏思维链。"
    )


class AffectSignal(BaseModel):
    emoji: str
    label: str
    tone: str
    representation: str = "拟人化界面表达，不代表真实情绪"


class SessionView(BaseModel):
    session_id: str
    state: SessionState
    created_at: datetime
    updated_at: datetime
    location: dict[str, Any] | None = None
    last_checkpoint_id: str | None = None
    pending_action: dict[str, Any] | None = None
    last_plan: dict[str, Any] | None = None
    task: TaskState | None = None
    audit: dict[str, Any] | None = None
    restored_notice: str | None = None
    bilingual_enabled: bool = False
    language_mode: str = "zh-CN"

