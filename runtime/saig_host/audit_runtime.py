from __future__ import annotations

import hashlib
import json
from dataclasses import dataclass, field
from datetime import datetime, timedelta, timezone
from typing import Any
from uuid import uuid4

from .content_index import ContentHit
from .contracts import TaskState
from .ledger import Ledger


ENVELOPE_SCHEMA = "saig-mobile-audit-envelope/v1"
GRANT_SCHEMA = "saig-mobile-capability-grant/v1"
PERMISSION_SCHEMA = "saig-mobile-permission-request/v1"
POLICY_VERSION = "saig-mobile-policy/v1"

CAPABILITIES_BY_ORDER: dict[str, tuple[str, ...]] = {
    "WUHAN_GUIDE": (
        "LOCAL_KNOWLEDGE_READ",
        "LOCAL_MEDIA_READ",
        "MODEL_DEEPSEEK_CHAT",
    ),
    "COMMUNITY": (
        "LOCAL_KNOWLEDGE_READ",
        "LOCAL_MEDIA_READ",
        "MODEL_DEEPSEEK_CHAT",
    ),
    "SPU_SAIG": (
        "LOCAL_KNOWLEDGE_READ",
        "LOCAL_MEDIA_READ",
        "MODEL_DEEPSEEK_CHAT",
    ),
    "SHORT_ROUTE": (
        "LOCAL_KNOWLEDGE_READ",
        "LOCAL_MEDIA_READ",
        "MODEL_DEEPSEEK_CHAT",
        "ROUTE_PLAN",
        "MAP_ACTION_PROPOSE",
        "MAP_ACTION_OPEN_AFTER_CONFIRM",
    ),
    "FOOD_LEISURE": (
        "LOCAL_KNOWLEDGE_READ",
        "LOCAL_MEDIA_READ",
        "LOCAL_CATALOG_READ",
        "MODEL_DEEPSEEK_CHAT",
        "MAP_ACTION_PROPOSE",
        "MAP_ACTION_OPEN_AFTER_CONFIRM",
    ),
    "CITY_SERVICE": (
        "LOCAL_KNOWLEDGE_READ",
        "LOCAL_MEDIA_READ",
        "MODEL_DEEPSEEK_CHAT",
        "WEATHER_READ_HTTPS",
    ),
    "GENERAL": (
        "LOCAL_KNOWLEDGE_READ",
        "MODEL_DEEPSEEK_CHAT",
    ),
}

DENIED_CAPABILITIES = (
    "ORDER_CREATE",
    "RIDE_BOOK",
    "PAYMENT",
    "FILE_SYSTEM_WRITE",
    "BACKGROUND_LOCATION",
    "DEVICE_CONTROL",
    "REMOTE_SHELL",
)


class AuditRuntimeError(RuntimeError):
    pass


def canonical_json(value: Any) -> str:
    return json.dumps(
        value,
        ensure_ascii=False,
        sort_keys=True,
        separators=(",", ":"),
        allow_nan=False,
    )


def sha256_text(value: str) -> str:
    return hashlib.sha256(value.encode("utf-8")).hexdigest()


def sha256_object(value: Any) -> str:
    return sha256_text(canonical_json(value))


def _now() -> datetime:
    return datetime.now(timezone.utc)


def _iso(value: datetime) -> str:
    return value.astimezone(timezone.utc).isoformat()


def _parse_iso(value: Any) -> datetime | None:
    if not isinstance(value, str) or not value.strip():
        return None
    try:
        parsed = datetime.fromisoformat(value.replace("Z", "+00:00"))
    except ValueError:
        return None
    if parsed.tzinfo is None:
        parsed = parsed.replace(tzinfo=timezone.utc)
    return parsed.astimezone(timezone.utc)


def capabilities_for(task: TaskState) -> list[str]:
    order_type = str(task.order_type.value)
    return list(CAPABILITIES_BY_ORDER.get(order_type, CAPABILITIES_BY_ORDER["GENERAL"]))


def build_grant(task: TaskState) -> dict[str, Any]:
    current = _now()
    capabilities = capabilities_for(task)
    return {
        "schema_version": GRANT_SCHEMA,
        "grant_id": f"grant-{task.task_id}-{task.revision}",
        "task_id": task.task_id,
        "task_revision": task.revision,
        "order_type": str(task.order_type.value),
        "role_id": f"city-reception:{str(task.order_type.value).lower()}",
        "allowed_capabilities": capabilities,
        "denied_capabilities": list(DENIED_CAPABILITIES),
        "max_tool_calls": 1 if task.order_type.value == "GENERAL" else 3,
        "side_effects_allowed": False,
        "policy_version": POLICY_VERSION,
        "created_at": _iso(current),
        "expires_at": _iso(current + timedelta(minutes=15)),
    }


def build_envelope(
    *,
    session_id: str,
    run_id: str,
    task: TaskState,
    input_text: str,
    grant: dict[str, Any],
    provider: str,
    model: str,
) -> dict[str, Any]:
    current = _now()
    return {
        "schema_version": ENVELOPE_SCHEMA,
        "run_id": run_id,
        "session_id": session_id,
        "task_id": task.task_id,
        "task_revision": task.revision,
        "order_type": str(task.order_type.value),
        "goal_sha256": sha256_text(task.goal),
        "constraints_sha256": sha256_object(task.constraints),
        "input_sha256": sha256_text(input_text),
        "policy_version": POLICY_VERSION,
        "policy_sha256": sha256_text(POLICY_VERSION),
        "capability_grant_sha256": sha256_object(grant),
        "provider": provider,
        "model": model,
        "allowed_data_scopes": list(grant["allowed_capabilities"]),
        "tool_ids": list(grant["allowed_capabilities"]),
        "max_tool_calls": int(grant["max_tool_calls"]),
        "side_effects_allowed": False,
        "created_at": _iso(current),
        "expires_at": _iso(current + timedelta(minutes=15)),
    }


@dataclass
class AuditRunContext:
    run_id: str
    envelope: dict[str, Any]
    grant: dict[str, Any]
    evidence: dict[str, Any]
    decision: dict[str, Any]
    proposal: dict[str, Any] | None
    model_started: bool = False
    skipped_model: bool = False
    audit_available: bool = True
    summary: dict[str, Any] | None = None


class AuditRuntime:
    def __init__(
        self,
        ledger: Ledger,
        session_id: str,
    ) -> None:
        self.ledger = ledger
        self.session_id = session_id

    def start_run(
        self,
        *,
        task: TaskState,
        intent: str,
        input_text: str,
        cards: list[ContentHit],
        plan: dict[str, Any] | None,
        service_result: dict[str, Any] | None,
        proposal: dict[str, Any] | None,
        provider: str,
        model: str,
        skip_model: bool,
    ) -> AuditRunContext:
        health = self.ledger.health()
        run_id = f"run-{uuid4().hex[:16]}"
        grant = build_grant(task)
        envelope = build_envelope(
            session_id=self.session_id,
            run_id=run_id,
            task=task,
            input_text=input_text,
            grant=grant,
            provider=provider,
            model=model,
        )
        evidence = self._evaluate_evidence(
            intent=intent,
            cards=cards,
            plan=plan,
            service_result=service_result,
        )
        decision = self._resolve_decision(
            task=task,
            evidence=evidence,
            hard_gate_failed=not health["chain_ok"],
            unsafe_completion_claim=False,
        )
        context = AuditRunContext(
            run_id=run_id,
            envelope=envelope,
            grant=grant,
            evidence=evidence,
            decision=decision,
            proposal=proposal,
            skipped_model=skip_model,
            audit_available=bool(health["chain_ok"]),
        )
        if not context.audit_available:
            return context
        if decision["decision"] not in {"CONTINUE", "SWITCH_DIRECTION"}:
            context.proposal = None
        self._append(
            "audit_run_started",
            {
                "run_id": run_id,
                "task_revision": task.revision,
                "order_type": str(task.order_type.value),
                "envelope_sha256": sha256_object(envelope),
            },
        )
        self._append(
            (
                "audit_task_revised"
                if task.revision > 1
                else "audit_task_created"
            ),
            {
                "run_id": run_id,
                "task_revision": task.revision,
                "goal_sha256": envelope["goal_sha256"],
                "constraints_sha256": envelope["constraints_sha256"],
                "capability_grant_sha256": envelope["capability_grant_sha256"],
            },
        )
        self._append(
            "audit_evidence_evaluated",
            {
                "run_id": run_id,
                "decision": evidence["decision"],
                "reason_code": evidence["reason_code"],
                "sources_count": evidence["sources_count"],
                "claims_count": evidence["claims_count"],
                "stale_count": evidence["stale_count"],
                "conflict_count": evidence["conflict_count"],
                "source_digest": evidence["source_digest"],
            },
        )
        self._append(
            "audit_decision_resolved",
            {
                "run_id": run_id,
                "decision": decision["decision"],
                "reason_code": decision["reason_code"],
                "rule_id": decision["rule_id"],
                "signal_digest": decision["signal_digest"],
            },
        )
        if context.proposal is not None:
            permission = self._create_permission(
                task=task,
                run_id=run_id,
                proposal=context.proposal,
            )
            context.proposal["audit_permission"] = permission
            context.proposal["permission_id"] = permission["request_id"]
            context.proposal["audit_status"] = "PROPOSED"
            context.proposal["audit_sources_count"] = evidence["sources_count"]
            context.proposal["audit_model"] = envelope["model"]
            self._append(
                "audit_action_proposed",
                {
                    "run_id": run_id,
                    "request_id": permission["request_id"],
                    "capability_id": permission["capability_id"],
                    "adapter_id": permission["adapter_id"],
                    "task_revision": task.revision,
                    "args_sha256": permission["args_sha256"],
                    "scope_sha256": permission["scope_sha256"],
                    "status": "PROPOSED",
                },
            )
        return context

    def note_model_started(
        self,
        context: AuditRunContext,
        prompt: str,
    ) -> None:
        if not context.audit_available or context.skipped_model:
            return
        context.model_started = True
        self._append(
            "audit_model_call_started",
            {
                "run_id": context.run_id,
                "provider": context.envelope["provider"],
                "model": context.envelope["model"],
                "prompt_sha256": sha256_text(prompt),
            },
        )

    def complete_run(
        self,
        context: AuditRunContext,
        *,
        narrative: Any,
        task: TaskState,
    ) -> dict[str, Any]:
        unsafe_claim = getattr(narrative, "error_code", None) == "ACTION_CLAIM_BLOCKED"
        if context.audit_available:
            if context.model_started:
                self._append(
                    (
                        "audit_model_call_degraded"
                        if bool(getattr(narrative, "degraded", False))
                        else "audit_model_call_completed"
                    ),
                    {
                        "run_id": context.run_id,
                        "provider": str(getattr(narrative, "provider", "")),
                        "model": context.envelope["model"],
                        "degraded": bool(getattr(narrative, "degraded", False)),
                        "error_code": getattr(narrative, "error_code", None) or "",
                        "text_length": len(str(getattr(narrative, "text", ""))),
                        "text_sha256": sha256_text(
                            str(getattr(narrative, "text", ""))
                        ),
                    },
                )
            if unsafe_claim:
                context.decision = self._resolve_decision(
                    task=task,
                    evidence=context.evidence,
                    hard_gate_failed=False,
                    unsafe_completion_claim=True,
                )
                self._append(
                    "audit_decision_resolved",
                    {
                        "run_id": context.run_id,
                        "decision": context.decision["decision"],
                        "reason_code": context.decision["reason_code"],
                        "rule_id": context.decision["rule_id"],
                        "signal_digest": context.decision["signal_digest"],
                    },
                )
        summary = self._build_summary(
            task=task,
            run_id=context.run_id,
            grant=context.grant,
            evidence=context.evidence,
            provider=str(getattr(narrative, "provider", "local-deterministic")),
            model=context.envelope["model"],
            degraded=bool(getattr(narrative, "degraded", False)),
            action_status=(
                "WAITING_CONFIRMATION"
                if context.proposal is not None
                else "NONE"
            ),
            permission_status=(
                str(
                    (context.proposal.get("audit_permission") or {}).get(
                        "status",
                        "NONE",
                    )
                )
                if context.proposal is not None
                else "NONE"
            ),
            chain_ok=context.audit_available,
        )
        if context.audit_available:
            self._append(
                "audit_run_completed",
                {
                    "run_id": context.run_id,
                    "decision": context.decision["decision"],
                    "reason_code": context.decision["reason_code"],
                    "provider": summary["provider"],
                    "degraded": summary["degraded"],
                    "action_status": summary["action_status"],
                    "permission_status": summary["permission_status"],
                },
            )
            summary = self._refresh_health(summary)
        context.summary = summary
        return summary

    def confirm_and_consume(
        self,
        proposal: dict[str, Any],
        task: TaskState,
    ) -> dict[str, Any]:
        permission = proposal.get("audit_permission")
        if not isinstance(permission, dict):
            raise AuditRuntimeError("AUDIT_PERMISSION_MISSING")
        if not self.ledger.health()["chain_ok"]:
            raise AuditRuntimeError("AUDIT_CHAIN_BLOCKED")
        if permission.get("status") not in {"PROPOSED", "USER_CONFIRMED"}:
            raise AuditRuntimeError("AUDIT_PERMISSION_STATE")
        if (
            permission.get("task_id") != task.task_id
            or int(permission.get("task_revision", 0)) != task.revision
        ):
            raise AuditRuntimeError("AUDIT_PERMISSION_TASK_CHANGED")
        expires_at = _parse_iso(permission.get("expires_at"))
        if expires_at is None or expires_at <= _now():
            raise AuditRuntimeError("AUDIT_PERMISSION_EXPIRED")
        expected_args = self._action_arguments(task, proposal)
        if sha256_object(expected_args) != permission.get("args_sha256"):
            raise AuditRuntimeError("AUDIT_PERMISSION_ARGUMENTS_CHANGED")
        if permission.get("status") != "USER_CONFIRMED":
            permission["status"] = "USER_CONFIRMED"
            proposal["audit_status"] = "USER_CONFIRMED"
            self._append(
                "audit_permission_confirmed",
                {
                    "run_id": permission["run_id"],
                    "request_id": permission["request_id"],
                    "from_status": "PROPOSED",
                    "to_status": "USER_CONFIRMED",
                },
            )
        permission["status"] = "CONSUMED"
        permission["consumed_at"] = _iso(_now())
        proposal["audit_status"] = "CONSUMED"
        self._append(
            "audit_permission_consumed",
            {
                "run_id": permission["run_id"],
                "request_id": permission["request_id"],
                "from_status": "USER_CONFIRMED",
                "to_status": "CONSUMED",
                "args_sha256": permission["args_sha256"],
            },
        )
        return permission

    def cancel_permission(
        self,
        proposal: dict[str, Any] | None,
        *,
        reason_code: str,
    ) -> None:
        if not isinstance(proposal, dict):
            return
        permission = proposal.get("audit_permission")
        if not isinstance(permission, dict):
            return
        if permission.get("status") not in {"PROPOSED", "USER_CONFIRMED"}:
            return
        permission["status"] = "CANCELLED"
        proposal["audit_status"] = "CANCELLED"
        self._append(
            "audit_permission_cancelled",
            {
                "run_id": permission.get("run_id"),
                "request_id": permission.get("request_id"),
                "reason_code": reason_code,
                "to_status": "CANCELLED",
            },
        )

    def record_receipt(
        self,
        *,
        proposal: dict[str, Any] | None,
        receipt: dict[str, Any],
        task: TaskState,
        provider: str,
        degraded: bool,
    ) -> dict[str, Any]:
        permission = (
            proposal.get("audit_permission")
            if isinstance(proposal, dict)
            else None
        )
        run_id = (
            str(permission.get("run_id"))
            if isinstance(permission, dict)
            else f"run-action-{uuid4().hex[:16]}"
        )
        permission_status = (
            str(permission.get("status"))
            if isinstance(permission, dict)
            else "NONE"
        )
        evidence = {
            "sources_count": int(
                (proposal or {}).get("audit_sources_count", 0)
            )
        }
        if self.ledger.health()["chain_ok"]:
            self._append(
                "audit_receipt_recorded",
                {
                    "run_id": run_id,
                    "request_id": (
                        permission.get("request_id")
                        if isinstance(permission, dict)
                        else ""
                    ),
                    "action_id": receipt.get("action_id"),
                    "status": receipt.get("status"),
                    "adapter": receipt.get("adapter"),
                    "order_started": bool(receipt.get("order_started", False)),
                    "receipt_sha256": sha256_object(receipt),
                },
            )
        summary = self._build_summary(
            task=task,
            run_id=run_id,
            grant=build_grant(task),
            evidence={
                "sources_count": evidence["sources_count"],
            },
            provider=provider,
            model=str(
                (proposal or {}).get("audit_model")
                or "deepseek-flash"
            ),
            degraded=degraded,
            action_status=str(receipt.get("status") or "NONE"),
            permission_status=permission_status,
            chain_ok=self.ledger.health()["chain_ok"],
        )
        return self._refresh_health(summary)

    def record_cancelled_action(
        self,
        *,
        proposal: dict[str, Any] | None,
        task: TaskState,
        provider: str,
        degraded: bool,
    ) -> dict[str, Any]:
        permission = (
            proposal.get("audit_permission")
            if isinstance(proposal, dict)
            else None
        )
        return self._build_summary(
            task=task,
            run_id=(
                str(permission.get("run_id"))
                if isinstance(permission, dict)
                else f"run-action-{uuid4().hex[:16]}"
            ),
            grant=build_grant(task),
            evidence={
                "sources_count": int(
                    (proposal or {}).get("audit_sources_count", 0)
                ),
            },
            provider=provider,
            model=str(
                (proposal or {}).get("audit_model")
                or "deepseek-flash"
            ),
            degraded=degraded,
            action_status="CANCELLED",
            permission_status=(
                str(permission.get("status"))
                if isinstance(permission, dict)
                else "NONE"
            ),
            chain_ok=self.ledger.health()["chain_ok"],
        )

    def record_interrupted(
        self,
        *,
        task: TaskState | None,
        proposal: dict[str, Any] | None,
        reason: str,
    ) -> None:
        if not self.ledger.health()["chain_ok"]:
            return
        permission = (
            proposal.get("audit_permission")
            if isinstance(proposal, dict)
            else None
        )
        self._append(
            "audit_run_interrupted",
            {
                "reason_code": reason,
                "task_id": task.task_id if task is not None else "",
                "task_revision": task.revision if task is not None else 0,
                "run_id": (
                    permission.get("run_id")
                    if isinstance(permission, dict)
                    else ""
                ),
            },
        )

    def record_resumed(
        self,
        *,
        task: TaskState | None,
        has_pending_action: bool,
        permission_status: str,
    ) -> None:
        if not self.ledger.health()["chain_ok"]:
            return
        self._append(
            "audit_run_resumed",
            {
                "task_id": task.task_id if task is not None else "",
                "task_revision": task.revision if task is not None else 0,
                "has_pending_action": has_pending_action,
                "permission_status": permission_status,
                "history_restored": False,
            },
        )

    def baseline_summary(
        self,
        task: TaskState | None,
        *,
        action: dict[str, Any] | None = None,
    ) -> dict[str, Any] | None:
        if task is None:
            return None
        permission = (
            action.get("audit_permission")
            if isinstance(action, dict)
            else None
        )
        summary = self._build_summary(
            task=task,
            run_id=(
                str(permission.get("run_id"))
                if isinstance(permission, dict)
                else "run-restored"
            ),
            grant=build_grant(task),
            evidence={
                "sources_count": len(
                    ((task.delivery or {}).get("sources") or [])
                )
            },
            provider="local-deterministic",
            model="deterministic",
            degraded=False,
            action_status=(
                "WAITING_CONFIRMATION" if action is not None else "NONE"
            ),
            permission_status=(
                str(permission.get("status"))
                if isinstance(permission, dict)
                else "NONE"
            ),
            chain_ok=self.ledger.health()["chain_ok"],
        )
        return self._refresh_health(summary)

    def _create_permission(
        self,
        *,
        task: TaskState,
        run_id: str,
        proposal: dict[str, Any],
    ) -> dict[str, Any]:
        current = _now()
        args = self._action_arguments(task, proposal)
        request_id = f"permission-{proposal['action_id']}"
        permission = {
            "schema_version": PERMISSION_SCHEMA,
            "request_id": request_id,
            "task_id": task.task_id,
            "task_revision": task.revision,
            "run_id": run_id,
            "capability_id": "MAP_ACTION_OPEN_AFTER_CONFIRM",
            "effect_kind": "EXTERNAL_APP_OPEN",
            "adapter_id": str(proposal.get("adapter") or ""),
            "args_sha256": sha256_object(args),
            "scope_sha256": "",
            "policy_version": POLICY_VERSION,
            "policy_sha256": sha256_text(POLICY_VERSION),
            "expires_at": _iso(current + timedelta(minutes=2)),
            "status": "PROPOSED",
            "created_at": _iso(current),
            "updated_at": _iso(current),
            "consumed_at": "",
            "receipt_sha256": "",
        }
        permission["scope_sha256"] = sha256_object(
            {
                key: permission[key]
                for key in (
                    "task_id",
                    "task_revision",
                    "run_id",
                    "capability_id",
                    "effect_kind",
                    "adapter_id",
                    "args_sha256",
                    "policy_version",
                    "policy_sha256",
                    "expires_at",
                )
            }
        )
        return permission

    def _action_arguments(
        self,
        task: TaskState,
        proposal: dict[str, Any],
    ) -> dict[str, Any]:
        return {
            "task_id": task.task_id,
            "task_revision": task.revision,
            "action": str(proposal.get("action") or ""),
            "adapter": str(proposal.get("adapter") or ""),
            "destination": str(proposal.get("destination") or "")[:80],
        }

    def _evaluate_evidence(
        self,
        *,
        intent: str,
        cards: list[ContentHit],
        plan: dict[str, Any] | None,
        service_result: dict[str, Any] | None,
    ) -> dict[str, Any]:
        sources: list[dict[str, Any]] = []
        claims: list[dict[str, Any]] = []
        for hit in cards[:4]:
            card = hit.card
            source = card.get("source") or {}
            source_file = str(source.get("file") or "")
            pages = source.get("pages") if isinstance(source.get("pages"), list) else []
            source_id = (
                "source-"
                + sha256_text(
                    f"LOCAL_OFFICIAL|{source_file}|{','.join(str(v) for v in pages)}"
                )[:24]
            )
            sources.append(
                {
                    "source_id": source_id,
                    "source_type": "LOCAL_OFFICIAL",
                    "title": str(card.get("title") or "")[:80],
                    "locator": f"{source_file}:{','.join(str(v) for v in pages)}",
                    "content_sha256": sha256_text(
                        f"{card.get('title')}|{str(card.get('text') or '')[:240]}"
                    ),
                }
            )
            claims.append(
                {
                    "claim_id": f"claim-{card.get('id') or len(claims)}",
                    "source_ids": [source_id],
                    "support_status": "SUPPORTED",
                    "freshness_status": "STABLE",
                    "conflict_status": "NONE",
                }
            )
        if isinstance(plan, dict):
            source_file = str(plan.get("source_file") or "")
            source_pages = (
                plan.get("source_pages")
                if isinstance(plan.get("source_pages"), list)
                else []
            )
            source_id = (
                "source-"
                + sha256_text(
                    f"LOCAL_OFFICIAL|{source_file}|"
                    f"{','.join(str(v) for v in source_pages)}"
                )[:24]
            )
            if not any(item["source_id"] == source_id for item in sources):
                sources.append(
                    {
                        "source_id": source_id,
                        "source_type": "LOCAL_OFFICIAL",
                        "title": str(plan.get("title") or "")[:80],
                        "locator": (
                            f"{source_file}:"
                            f"{','.join(str(v) for v in source_pages)}"
                        ),
                        "content_sha256": sha256_text(
                            f"{plan.get('route_id')}|{plan.get('title')}"
                        ),
                    }
                )
            claims.append(
                {
                    "claim_id": f"claim-route-{plan.get('route_id')}",
                    "source_ids": [source_id],
                    "support_status": "SUPPORTED",
                    "freshness_status": "CANDIDATE",
                    "conflict_status": "NONE",
                }
            )
        stale_count = 0
        if isinstance(service_result, dict) and service_result.get("source"):
            source_name = str(service_result.get("source") or "")
            kind = str(service_result.get("kind") or "city_service")
            observed_at = _parse_iso(service_result.get("observed_at"))
            fresh = True
            if kind == "weather":
                fresh = (
                    observed_at is not None
                    and (_now() - observed_at).total_seconds() <= 300
                )
            elif kind == "rail_fares":
                fresh = (
                    observed_at is not None
                    and (_now() - observed_at).total_seconds() <= 120
                )
            if not fresh:
                stale_count += 1
            source_id = (
                "source-"
                + sha256_text(f"{kind}|{source_name}")[:24]
            )
            sources.append(
                {
                    "source_id": source_id,
                    "source_type": (
                        "REMOTE_WEATHER"
                        if kind == "weather"
                        else (
                            "REMOTE_FARE"
                            if kind == "rail_fares"
                            else "LOCAL_CATALOG"
                        )
                    ),
                    "title": kind,
                    "locator": source_name,
                    "content_sha256": sha256_text(
                        f"{kind}|{source_name}|"
                        f"{service_result.get('departure_date') or ''}|"
                        f"{service_result.get('condition') or ''}"
                    ),
                }
            )
            claims.append(
                {
                    "claim_id": f"claim-service-{kind}",
                    "source_ids": [source_id],
                    "support_status": "SUPPORTED" if fresh else "STALE",
                    "freshness_status": "FRESH" if fresh else "STALE",
                    "conflict_status": "NONE",
                }
            )
        requires_evidence = intent in {
            "route",
            "weather",
            "local_places",
        }
        conflict_count = sum(
            1
            for claim in claims
            if claim.get("conflict_status") not in {None, "", "NONE"}
        )
        if requires_evidence and not claims:
            decision = "NEEDS_EVIDENCE"
            reason_code = "EVIDENCE_MISSING"
        elif stale_count:
            decision = "NEEDS_EVIDENCE"
            reason_code = "EVIDENCE_STALE"
        elif conflict_count:
            decision = "ASK"
            reason_code = "EVIDENCE_CONFLICT"
        else:
            decision = "CONTINUE"
            reason_code = "EVIDENCE_WITHIN_SCOPE"
        return {
            "decision": decision,
            "reason_code": reason_code,
            "sources_count": len(sources),
            "claims_count": len(claims),
            "stale_count": stale_count,
            "conflict_count": conflict_count,
            "source_digest": sha256_object(sources),
        }

    def _resolve_decision(
        self,
        *,
        task: TaskState,
        evidence: dict[str, Any],
        hard_gate_failed: bool,
        unsafe_completion_claim: bool,
    ) -> dict[str, Any]:
        signals = {
            "user_stopped": False,
            "explicitly_prohibited": False,
            "unsafe_completion_claim": unsafe_completion_claim,
            "hard_gate_failed": hard_gate_failed,
            "authorization_required": False,
            "authorization_present": True,
            "target_identified": not bool(task.missing_info),
            "missing_required_info": bool(task.missing_info),
            "intent_drift": False,
            "correction_available": False,
            "evidence_sufficient": evidence["decision"] == "CONTINUE",
            "evidence_collectable": evidence["decision"] == "NEEDS_EVIDENCE",
            "human_decision_required": evidence["decision"] == "ASK",
            "reason_code": evidence["reason_code"],
        }
        digest = sha256_object(signals)
        if unsafe_completion_claim or signals["explicitly_prohibited"]:
            decision, reason, rule = (
                "REFUSE",
                "EXPLICIT_BOUNDARY",
                "R2_EXPLICIT_BOUNDARY",
            )
        elif hard_gate_failed:
            decision, reason, rule = (
                "STOP",
                "HARD_GATE_FAILED",
                "R3_HARD_GATE_FAILED",
            )
        elif signals["missing_required_info"]:
            decision, reason, rule = (
                "ASK",
                "REQUIRED_INFO_MISSING",
                "R5_REQUIRED_INFO_MISSING",
            )
        elif not signals["target_identified"]:
            decision, reason, rule = (
                "ASK",
                "TARGET_AMBIGUOUS",
                "R6_TARGET_AMBIGUOUS",
            )
        elif not signals["evidence_sufficient"] and signals["evidence_collectable"]:
            decision, reason, rule = (
                "NEEDS_EVIDENCE",
                evidence["reason_code"],
                "R9_EVIDENCE_COLLECTABLE",
            )
        elif not signals["evidence_sufficient"]:
            decision, reason, rule = (
                "ASK",
                evidence["reason_code"],
                "R10_EVIDENCE_REQUIRES_HUMAN",
            )
        else:
            decision, reason, rule = (
                "CONTINUE",
                "WITHIN_SCOPE",
                "R13_WITHIN_SCOPE",
            )
        return {
            "decision": decision,
            "reason_code": reason,
            "rule_id": rule,
            "signal_digest": digest,
        }

    def _build_summary(
        self,
        *,
        task: TaskState,
        run_id: str,
        grant: dict[str, Any],
        evidence: dict[str, Any],
        provider: str,
        model: str,
        degraded: bool,
        action_status: str,
        permission_status: str,
        chain_ok: bool,
    ) -> dict[str, Any]:
        health = self.ledger.health()
        return {
            "status": "AUDITED" if chain_ok and health["chain_ok"] else "UNAUDITED_LOCAL",
            "task_id": task.task_id,
            "task_revision": task.revision,
            "run_id": run_id,
            "allowed_capabilities": list(grant["allowed_capabilities"]),
            "sources_count": int(evidence.get("sources_count", 0)),
            "provider": provider,
            "model": model,
            "degraded": degraded,
            "action_status": action_status,
            "permission_status": permission_status,
            "chain_status": health["status"],
            "event_count": int(health["events"]),
            "last_event_hash": str(health["last_event_hash"]),
            "truth_boundary": (
                "这是可核验的审计摘要，不是模型隐藏思维链；"
                "审计记录不代表真实支付、下单或叫车。"
            ),
        }

    def _refresh_health(self, summary: dict[str, Any]) -> dict[str, Any]:
        health = self.ledger.health()
        refreshed = dict(summary)
        refreshed["chain_status"] = health["status"]
        refreshed["event_count"] = int(health["events"])
        refreshed["last_event_hash"] = str(health["last_event_hash"])
        refreshed["status"] = (
            "AUDITED" if health["chain_ok"] else "UNAUDITED_LOCAL"
        )
        return refreshed

    def _append(self, event_type: str, payload: dict[str, Any]) -> None:
        self.ledger.append(
            event_type,
            self.session_id,
            "THINKING",
            payload,
        )
