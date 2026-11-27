from __future__ import annotations

import hashlib
import hmac
import json
import re
import secrets
import time
from datetime import datetime, timezone
from enum import StrEnum
from pathlib import Path
from threading import RLock
from typing import Any, Literal
from urllib.parse import quote, urlencode
from uuid import uuid4

from pydantic import BaseModel, Field, field_validator

from .contracts import utc_now
from .dpapi import protect_text, protection_status, unprotect_text
from .ledger import Ledger


class ReceptionError(ValueError):
    def __init__(self, code: str, message: str) -> None:
        super().__init__(message)
        self.code = code


class ReceptionChannel(StrEnum):
    EMAIL = "email"
    WECHAT = "wechat"
    APP = "app"


class ReceptionStatus(StrEnum):
    NEW = "NEW"
    WAITING_APPROVAL = "WAITING_APPROVAL"
    APPROVED = "APPROVED"
    SENT_SIMULATED = "SENT_SIMULATED"
    HUMAN_TAKEOVER = "HUMAN_TAKEOVER"
    FOLLOW_UP = "FOLLOW_UP"
    CLOSED = "CLOSED"


class ReceptionIntake(BaseModel):
    visitor_name: str = Field(min_length=1, max_length=80)
    organization: str = Field(default="", max_length=160)
    contact: str = Field(default="", max_length=160)
    visitor_type: str = Field(default="未分类访客", max_length=40)
    channel: ReceptionChannel = ReceptionChannel.APP
    need: str = Field(min_length=1, max_length=1200)
    party_size: int = Field(default=1, ge=1, le=100)
    arrival_at: datetime | None = None
    preferred_language: str = Field(default="zh-CN", max_length=24)

    @field_validator(
        "visitor_name",
        "organization",
        "contact",
        "visitor_type",
        "need",
        "preferred_language",
    )
    @classmethod
    def clean_text(cls, value: str) -> str:
        cleaned = " ".join(str(value).replace("\x00", " ").split())
        return cleaned


class ReceptionDraftRequest(BaseModel):
    assigned_to: str = Field(default="接待一组", max_length=80)


class ReceptionApprovalRequest(BaseModel):
    message: str = Field(min_length=1, max_length=2000)
    assigned_to: str = Field(default="接待一组", max_length=80)

    @field_validator("message", "assigned_to")
    @classmethod
    def clean_text(cls, value: str) -> str:
        return " ".join(str(value).replace("\x00", " ").split())


class ReceptionSendRequest(BaseModel):
    channel: ReceptionChannel


class ReceptionEmailPrepareRequest(BaseModel):
    subject: str = Field(default="", max_length=200)

    @field_validator("subject")
    @classmethod
    def clean_text(cls, value: str) -> str:
        return " ".join(str(value).replace("\x00", " ").split())


class ReceptionStaffLoginRequest(BaseModel):
    code: str = Field(min_length=1, max_length=200)

    @field_validator("code")
    @classmethod
    def clean_text(cls, value: str) -> str:
        return str(value).strip()


class ReceptionHandoffRequest(BaseModel):
    reason: str = Field(min_length=1, max_length=240)

    @field_validator("reason")
    @classmethod
    def clean_text(cls, value: str) -> str:
        return " ".join(str(value).replace("\x00", " ").split())


class ReceptionFollowUpRequest(BaseModel):
    note: str = Field(min_length=1, max_length=500)

    @field_validator("note")
    @classmethod
    def clean_text(cls, value: str) -> str:
        return " ".join(str(value).replace("\x00", " ").split())


class ReceptionCase(BaseModel):
    schema_version: str = "saig-reception-case/v2"
    case_id: str
    visitor_token_hash: str
    visitor_name: str
    organization: str
    contact: str
    visitor_type: str
    channel: ReceptionChannel
    need: str
    party_size: int
    arrival_at: datetime | None = None
    preferred_language: str
    status: ReceptionStatus = ReceptionStatus.NEW
    priority: str = "NORMAL"
    assigned_to: str = ""
    sensitivity_flag: bool = False
    matched_resources: list[dict[str, Any]] = Field(default_factory=list)
    matched_policies: list[dict[str, Any]] = Field(default_factory=list)
    draft_message: str = ""
    approved_message: str = ""
    delivery_channel: ReceptionChannel | None = None
    delivery_status: str = ""
    human_takeover_reason: str = ""
    follow_up_note: str = ""
    visitor_messages: list[dict[str, Any]] = Field(default_factory=list)
    created_at: datetime = Field(default_factory=utc_now)
    updated_at: datetime = Field(default_factory=utc_now)

    @field_validator("arrival_at")
    @classmethod
    def normalize_arrival(cls, value: datetime | None) -> datetime | None:
        if value is None:
            return None
        if value.tzinfo is None:
            return value.replace(tzinfo=timezone.utc)
        return value.astimezone(timezone.utc)


def _sha256(text: str) -> str:
    return hashlib.sha256(text.encode("utf-8")).hexdigest()


def _mask_contact(value: str) -> str:
    clean = value.strip()
    if not clean:
        return "未填写"
    if "@" in clean:
        local, domain = clean.split("@", 1)
        visible = local[:2] if len(local) >= 2 else "*"
        return f"{visible}***@{domain}"
    if len(clean) <= 4:
        return "*" * len(clean)
    return f"{clean[:3]}***{clean[-2:]}"


def _iso(value: datetime | None) -> str | None:
    return value.isoformat() if value is not None else None


_EMAIL_PATTERN = re.compile(r"^[^@\s,;]+@[^@\s,;]+\.[^@\s,;]+$")
_PROTECTED_CASE_FIELDS = (
    "visitor_name",
    "organization",
    "contact",
    "need",
    "assigned_to",
    "draft_message",
    "approved_message",
    "human_takeover_reason",
    "follow_up_note",
)


class ReceptionStaffAuth:
    def __init__(self, access_code: str | None) -> None:
        configured = (access_code or "").strip()
        self.generated_code = not bool(configured)
        self.access_code = configured or (
            f"staff-{secrets.token_urlsafe(12)}"
        )
        self._sessions: dict[str, float] = {}
        self._failures: dict[str, list[float]] = {}
        self._lock = RLock()

    def login(self, code: str, client_key: str) -> dict[str, Any]:
        now_monotonic = time.monotonic()
        now_epoch = time.time()
        with self._lock:
            failures = [
                item
                for item in self._failures.get(client_key, [])
                if now_monotonic - item < 60
            ]
            self._failures[client_key] = failures
            if len(failures) >= 5:
                raise ReceptionError(
                    "RECEPTION_AUTH_RATE_LIMITED",
                    "登录尝试过于频繁，请稍后再试。",
                )
            if not hmac.compare_digest(code.strip(), self.access_code):
                failures.append(now_monotonic)
                raise ReceptionError(
                    "RECEPTION_AUTH_INVALID",
                    "接待员登录码不正确。",
                )
            self._failures[client_key] = []
            token = f"reception-staff-{secrets.token_urlsafe(24)}"
            expires_at = now_epoch + 8 * 60 * 60
            self._sessions[token] = expires_at
            return {
                "access_token": token,
                "token_type": "Bearer",
                "role": "staff",
                "expires_at": datetime.fromtimestamp(
                    expires_at,
                    timezone.utc,
                ).isoformat(),
            }

    def status(self, token: str) -> dict[str, Any]:
        with self._lock:
            now = time.time()
            self._purge(now)
            expires_at = self._sessions.get(token)
            if expires_at is None:
                return {"authenticated": False, "role": ""}
            return {
                "authenticated": True,
                "role": "staff",
                "expires_at": datetime.fromtimestamp(
                    expires_at,
                    timezone.utc,
                ).isoformat(),
            }

    def authenticate(self, token: str) -> bool:
        return bool(self.status(token)["authenticated"])

    def logout(self, token: str) -> None:
        with self._lock:
            self._sessions.pop(token, None)

    def _purge(self, now: float) -> None:
        expired = [
            token
            for token, expires_at in self._sessions.items()
            if expires_at <= now
        ]
        for token in expired:
            self._sessions.pop(token, None)


class ReceptionCaseService:
    def __init__(
        self,
        *,
        resources_path: Path,
        policies_path: Path,
        state_path: Path,
        ledger_path: Path,
        staff_access_code: str | None = None,
    ) -> None:
        self._resources = self._load_list(resources_path, "resources")
        self._policies = self._load_list(policies_path, "policies")
        self._state_path = state_path
        self._ledger = Ledger(ledger_path)
        self._lock = RLock()
        self.staff_auth = ReceptionStaffAuth(staff_access_code)
        self._cases: dict[str, ReceptionCase] = {}
        self._storage_error = ""
        self.at_rest_protection = protection_status()
        self._load_cases()

    @staticmethod
    def _load_list(path: Path, key: str) -> list[dict[str, Any]]:
        payload = json.loads(path.read_text(encoding="utf-8"))
        values = payload.get(key)
        if not isinstance(values, list):
            raise RuntimeError(f"INVALID_RECEPTION_DATA:{path.name}")
        return [dict(item) for item in values if isinstance(item, dict)]

    def _load_cases(self) -> None:
        if not self._state_path.exists():
            return
        try:
            payload = json.loads(self._state_path.read_text(encoding="utf-8"))
            values = payload.get("cases", [])
            for value in values:
                decrypted = dict(value)
                for field in _PROTECTED_CASE_FIELDS:
                    if isinstance(decrypted.get(field), str):
                        decrypted[field] = unprotect_text(decrypted[field])
                messages = []
                for message in decrypted.get("visitor_messages", []):
                    item = dict(message)
                    if isinstance(item.get("text"), str):
                        item["text"] = unprotect_text(item["text"])
                    messages.append(item)
                decrypted["visitor_messages"] = messages
                case = ReceptionCase.model_validate(decrypted)
                case.schema_version = ReceptionCase.model_fields[
                    "schema_version"
                ].default
                self._cases[case.case_id] = case
        except Exception:
            self._storage_error = "RECEPTION_STORE_BLOCKED"

    def _ensure_storage_ready(self) -> None:
        if self._storage_error:
            raise ReceptionError(
                self._storage_error,
                "接待事项存储不可读，已阻断写入。",
            )

    def login_staff(self, code: str, client_key: str) -> dict[str, Any]:
        return self.staff_auth.login(code, client_key)

    def staff_status(self, token: str) -> dict[str, Any]:
        return self.staff_auth.status(token)

    def logout_staff(self, token: str) -> None:
        self.staff_auth.logout(token)

    def _persist(self) -> None:
        self._state_path.parent.mkdir(parents=True, exist_ok=True)
        temporary = self._state_path.with_suffix(
            self._state_path.suffix + f".{uuid4().hex}.tmp"
        )
        payload = {
            "schema_version": "saig-reception-store/v2",
            "at_rest_protection": self.at_rest_protection,
            "truth_boundary": (
                "本地原型存储，仅用于当前 Host；Windows 敏感字段使用"
                "当前用户 DPAPI，动态资源和政策为模拟数据。"
            ),
            "cases": [],
        }
        for case in sorted(
            self._cases.values(),
            key=lambda item: item.created_at,
        ):
            stored = case.model_dump(mode="json")
            for field in _PROTECTED_CASE_FIELDS:
                if isinstance(stored.get(field), str):
                    stored[field] = protect_text(stored[field])
            stored["visitor_messages"] = [
                {
                    **message,
                    "text": (
                        protect_text(str(message.get("text", "")))
                        if isinstance(message.get("text"), str)
                        else message.get("text")
                    ),
                }
                for message in stored.get("visitor_messages", [])
            ]
            payload["cases"].append(stored)
        temporary.write_text(
            json.dumps(payload, ensure_ascii=False, indent=2) + "\n",
            encoding="utf-8",
        )
        temporary.replace(self._state_path)

    def _audit(
        self,
        case: ReceptionCase,
        event_type: str,
        payload: dict[str, Any],
    ) -> None:
        self._ledger.append(
            event_type,
            case.case_id,
            case.status.value,
            payload,
        )

    def _context(self, need: str) -> tuple[list[dict], list[dict]]:
        normalized = need.casefold()
        resources = [
            item
            for item in self._resources
            if any(str(tag).casefold() in normalized for tag in item.get("tags", []))
        ][:4]
        policies = [
            item
            for item in self._policies
            if any(str(tag).casefold() in normalized for tag in item.get("tags", []))
        ][:3]
        return resources, policies

    def create_case(
        self,
        intake: ReceptionIntake,
    ) -> tuple[dict[str, Any], str]:
        self._ensure_storage_ready()
        with self._lock:
            visitor_token = f"visitor-{uuid4().hex}"
            case = ReceptionCase(
                case_id=f"rcp-{uuid4().hex[:12]}",
                visitor_token_hash=_sha256(visitor_token),
                visitor_name=intake.visitor_name,
                organization=intake.organization,
                contact=intake.contact,
                visitor_type=intake.visitor_type,
                channel=intake.channel,
                need=intake.need,
                party_size=intake.party_size,
                arrival_at=intake.arrival_at,
                preferred_language=intake.preferred_language,
                priority="HIGH"
                if any(
                    word in intake.need
                    for word in ("底价", "涉密", "未公开", "投诉", "紧急")
                )
                else "NORMAL",
                sensitivity_flag=any(
                    word in intake.need
                    for word in ("底价", "涉密", "未公开", "内部价")
                ),
            )
            case.matched_resources, case.matched_policies = self._context(
                case.need
            )
            self._cases[case.case_id] = case
            self._audit(
                case,
                "reception_case_created",
                {
                    "case_id": case.case_id,
                    "channel": case.channel.value,
                    "party_size": case.party_size,
                    "need_sha256": _sha256(case.need),
                    "sensitivity_flag": case.sensitivity_flag,
                },
            )
            self._persist()
            response = self._staff_view(case)
            response["visitor_token"] = visitor_token
            return response, visitor_token

    def list_cases(self) -> dict[str, Any]:
        self._ensure_storage_ready()
        with self._lock:
            cases = sorted(
                self._cases.values(),
                key=lambda item: item.updated_at,
                reverse=True,
            )
            return {
                "cases": [self._summary(item) for item in cases],
                "count": len(cases),
                "data_mode": "LOCAL_PROTOTYPE",
                "truth_boundary": (
                    "接待事项为真实本地状态；资源、渠道发送和政策条目均为演示适配器。"
                ),
            }

    def get_case(
        self,
        case_id: str,
        *,
        visitor_token: str = "",
        staff: bool = False,
    ) -> dict[str, Any]:
        self._ensure_storage_ready()
        with self._lock:
            case = self._require_case(case_id)
            if staff:
                return self._staff_view(case)
            if not visitor_token or _sha256(visitor_token) != case.visitor_token_hash:
                raise ReceptionError(
                    "VISITOR_ACCESS_DENIED",
                    "访客凭证无效。",
                )
            return self._visitor_view(case)

    def generate_draft(
        self,
        case_id: str,
        request: ReceptionDraftRequest,
    ) -> dict[str, Any]:
        self._ensure_storage_ready()
        with self._lock:
            case = self._require_case(case_id)
            self._require_status(
                case,
                {
                    ReceptionStatus.NEW,
                    ReceptionStatus.WAITING_APPROVAL,
                    ReceptionStatus.HUMAN_TAKEOVER,
                },
            )
            case.matched_resources, case.matched_policies = self._context(
                case.need
            )
            case.assigned_to = request.assigned_to
            case.draft_message = self._compose_draft(case)
            case.status = ReceptionStatus.WAITING_APPROVAL
            case.updated_at = utc_now()
            self._audit(
                case,
                "reception_draft_generated",
                {
                    "case_id": case.case_id,
                    "resource_count": len(case.matched_resources),
                    "policy_count": len(case.matched_policies),
                    "draft_sha256": _sha256(case.draft_message),
                    "draft_length": len(case.draft_message),
                },
            )
            self._persist()
            return self._staff_view(case)

    def approve(
        self,
        case_id: str,
        request: ReceptionApprovalRequest,
    ) -> dict[str, Any]:
        self._ensure_storage_ready()
        with self._lock:
            case = self._require_case(case_id)
            self._require_status(case, {ReceptionStatus.WAITING_APPROVAL})
            case.approved_message = request.message
            case.assigned_to = request.assigned_to
            case.status = ReceptionStatus.APPROVED
            case.updated_at = utc_now()
            self._audit(
                case,
                "reception_message_approved",
                {
                    "case_id": case.case_id,
                    "message_sha256": _sha256(case.approved_message),
                    "message_length": len(case.approved_message),
                    "assigned_to": case.assigned_to,
                },
            )
            self._persist()
            return self._staff_view(case)

    def prepare_email(
        self,
        case_id: str,
        request: ReceptionEmailPrepareRequest,
    ) -> dict[str, Any]:
        self._ensure_storage_ready()
        with self._lock:
            case = self._require_case(case_id)
            if case.status is not ReceptionStatus.APPROVED:
                raise ReceptionError(
                    "RECEPTION_NOT_APPROVED",
                    "只有审核通过的消息才能准备邮件。",
                )
            if not case.approved_message:
                raise ReceptionError(
                    "RECEPTION_MESSAGE_EMPTY",
                    "审核通过的消息为空。",
                )
            contact = case.contact.strip()
            if not _EMAIL_PATTERN.fullmatch(contact):
                raise ReceptionError(
                    "RECEPTION_EMAIL_RECIPIENT_INVALID",
                    "访客联系方式不是可用的单一邮箱地址。",
                )
            subject = request.subject or (
                f"城市接待事项 {case.case_id}｜"
                f"{case.organization or case.visitor_name}"
            )
            query = urlencode(
                {
                    "subject": subject,
                    "body": case.approved_message,
                },
                quote_via=quote,
            )
            mailto = f"mailto:{quote(contact, safe='@._+-')}?{query}"
            if len(mailto) > 8000:
                raise ReceptionError(
                    "RECEPTION_EMAIL_TOO_LARGE",
                    "邮件正文编码后过长，无法生成安全的外部邮件入口。",
                )
            case.delivery_channel = ReceptionChannel.EMAIL
            case.delivery_status = "EMAIL_LINK_READY"
            case.updated_at = utc_now()
            self._audit(
                case,
                "reception_email_link_prepared",
                {
                    "case_id": case.case_id,
                    "recipient_sha256": _sha256(contact),
                    "subject_sha256": _sha256(subject),
                    "message_sha256": _sha256(case.approved_message),
                    "sent": False,
                },
            )
            self._persist()
            return {
                "case": self._staff_view(case),
                "mailto": mailto,
                "delivery_status": "EMAIL_LINK_READY",
                "truth_boundary": (
                    "这里只生成 mailto 外部邮件入口；系统没有打开邮件客户端，"
                    "也没有观察到真实发送成功。"
                ),
            }

    def send_simulated(
        self,
        case_id: str,
        request: ReceptionSendRequest,
    ) -> dict[str, Any]:
        self._ensure_storage_ready()
        with self._lock:
            case = self._require_case(case_id)
            if case.status is not ReceptionStatus.APPROVED:
                raise ReceptionError(
                    "RECEPTION_NOT_APPROVED",
                    "只有审核通过的消息才能发送。",
                )
            if not case.approved_message:
                raise ReceptionError(
                    "RECEPTION_MESSAGE_EMPTY",
                    "审核通过的消息为空。",
                )
            case.status = ReceptionStatus.SENT_SIMULATED
            case.delivery_channel = request.channel
            case.delivery_status = "SIMULATED_SENT"
            case.updated_at = utc_now()
            case.visitor_messages.append(
                {
                    "channel": request.channel.value,
                    "text": case.approved_message,
                    "status": "SIMULATED_SENT",
                    "sent_at": case.updated_at.isoformat(),
                }
            )
            self._audit(
                case,
                "reception_message_sent_simulated",
                {
                    "case_id": case.case_id,
                    "channel": request.channel.value,
                    "message_sha256": _sha256(case.approved_message),
                    "simulated": True,
                },
            )
            self._persist()
            return self._staff_view(case)

    def handoff(
        self,
        case_id: str,
        request: ReceptionHandoffRequest,
    ) -> dict[str, Any]:
        self._ensure_storage_ready()
        with self._lock:
            case = self._require_case(case_id)
            if case.status is ReceptionStatus.CLOSED:
                raise ReceptionError("RECEPTION_CLOSED", "事项已经关闭。")
            case.status = ReceptionStatus.HUMAN_TAKEOVER
            case.human_takeover_reason = request.reason
            case.updated_at = utc_now()
            case.visitor_messages.append(
                {
                    "channel": "system",
                    "text": "已转人工接待，工作人员将继续处理。",
                    "status": "HUMAN_TAKEOVER",
                    "sent_at": case.updated_at.isoformat(),
                }
            )
            self._audit(
                case,
                "reception_human_takeover",
                {
                    "case_id": case.case_id,
                    "reason_sha256": _sha256(request.reason),
                },
            )
            self._persist()
            return self._staff_view(case)

    def follow_up(
        self,
        case_id: str,
        request: ReceptionFollowUpRequest,
    ) -> dict[str, Any]:
        self._ensure_storage_ready()
        with self._lock:
            case = self._require_case(case_id)
            self._require_status(
                case,
                {ReceptionStatus.SENT_SIMULATED, ReceptionStatus.HUMAN_TAKEOVER},
            )
            case.status = ReceptionStatus.FOLLOW_UP
            case.follow_up_note = request.note
            case.updated_at = utc_now()
            self._audit(
                case,
                "reception_follow_up_created",
                {
                    "case_id": case.case_id,
                    "note_sha256": _sha256(request.note),
                },
            )
            self._persist()
            return self._staff_view(case)

    def audit_events(self, case_id: str) -> list[dict[str, Any]]:
        with self._lock:
            self._require_case(case_id)
            return [
                item
                for item in self._ledger.read_all()
                if item.get("session_id") == case_id
            ]

    def public_catalog(self) -> dict[str, Any]:
        return {
            "resources": self._resources,
            "policies": [
                {
                    key: value
                    for key, value in item.items()
                    if key != "internal_note"
                }
                for item in self._policies
            ],
            "data_mode": "SIMULATED_ADAPTER",
            "truth_boundary": (
                "所有动态资源和政策条目均为演示数据；正式部署必须接入授权业务系统。"
            ),
        }

    def _require_case(self, case_id: str) -> ReceptionCase:
        case = self._cases.get(case_id)
        if case is None:
            raise ReceptionError("RECEPTION_CASE_NOT_FOUND", "接待事项不存在。")
        return case

    @staticmethod
    def _require_status(
        case: ReceptionCase,
        allowed: set[ReceptionStatus],
    ) -> None:
        if case.status not in allowed:
            raise ReceptionError(
                "RECEPTION_STATUS_CONFLICT",
                f"事项当前状态为 {case.status.value}，不能执行该动作。",
            )

    def _compose_draft(self, case: ReceptionCase) -> str:
        intro = (
            f"您好，{case.visitor_name}。已建立本次接待事项 {case.case_id}，"
            f"同行 {case.party_size} 人，当前按{case.visitor_type}接待。"
        )
        details: list[str] = [intro]
        if case.matched_resources:
            details.append(
                "当前可参考的动态资源（演示适配器）："
                + "；".join(
                    f"{item.get('title')}：{item.get('value')}"
                    for item in case.matched_resources
                )
                + "。"
            )
        if case.matched_policies:
            details.append(
                "适用口径候选："
                + "；".join(
                    f"{item.get('title')}（{item.get('version')}）"
                    for item in case.matched_policies
                )
                + "。"
            )
        if case.sensitivity_flag:
            details.append(
                "您的问题涉及内部或敏感口径，AI 不直接承诺具体条件，"
                "需由接待人员核对后答复。"
            )
        details.append("下一步会由接待人员确认资源、政策版本和联系人后再发送。")
        return "\n".join(details)

    @staticmethod
    def _summary(case: ReceptionCase) -> dict[str, Any]:
        return {
            "case_id": case.case_id,
            "visitor_name": case.visitor_name,
            "organization": case.organization,
            "visitor_type": case.visitor_type,
            "channel": case.channel.value,
            "need": case.need[:120],
            "party_size": case.party_size,
            "arrival_at": _iso(case.arrival_at),
            "status": case.status.value,
            "priority": case.priority,
            "assigned_to": case.assigned_to,
            "sensitivity_flag": case.sensitivity_flag,
            "updated_at": case.updated_at.isoformat(),
        }

    def _visitor_view(self, case: ReceptionCase) -> dict[str, Any]:
        return {
            "case_id": case.case_id,
            "visitor_name": case.visitor_name,
            "organization": case.organization,
            "visitor_type": case.visitor_type,
            "channel": case.channel.value,
            "need": case.need,
            "party_size": case.party_size,
            "arrival_at": _iso(case.arrival_at),
            "status": case.status.value,
            "assigned_to": case.assigned_to,
            "approved_message": case.approved_message,
            "messages": list(case.visitor_messages),
            "updated_at": case.updated_at.isoformat(),
            "role": "visitor",
            "delivery_status": case.delivery_status,
            "truth_boundary": (
                "访客端只显示公开字段和已审核消息；内部备注与敏感政策不会下发。"
            ),
        }

    def _staff_view(self, case: ReceptionCase) -> dict[str, Any]:
        return {
            "case_id": case.case_id,
            "visitor_name": case.visitor_name,
            "organization": case.organization,
            "contact_masked": _mask_contact(case.contact),
            "visitor_type": case.visitor_type,
            "channel": case.channel.value,
            "need": case.need,
            "party_size": case.party_size,
            "arrival_at": _iso(case.arrival_at),
            "preferred_language": case.preferred_language,
            "status": case.status.value,
            "priority": case.priority,
            "assigned_to": case.assigned_to,
            "sensitivity_flag": case.sensitivity_flag,
            "matched_resources": list(case.matched_resources),
            "matched_policies": list(case.matched_policies),
            "draft_message": case.draft_message,
            "approved_message": case.approved_message,
            "delivery_channel": (
                case.delivery_channel.value if case.delivery_channel else ""
            ),
            "delivery_status": case.delivery_status,
            "human_takeover_reason": case.human_takeover_reason,
            "follow_up_note": case.follow_up_note,
            "visitor_messages": list(case.visitor_messages),
            "created_at": case.created_at.isoformat(),
            "updated_at": case.updated_at.isoformat(),
            "role": "staff",
            "audit": {
                "chain_status": (
                    self._ledger.health()["status"]
                    if self._ledger.health()["chain_ok"]
                    else "BLOCKED"
                ),
                "event_count": len(self.audit_events(case.case_id)),
            },
            "truth_boundary": (
                "内部资源、政策和发送均为本地演示适配器；没有连接真实政务、"
                "微信或邮件系统。"
            ),
        }
