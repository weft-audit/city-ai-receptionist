import { AuditHash, CanonicalJson } from './CanonicalJson';

export const AUDIT_ENVELOPE_SCHEMA: string = 'saig-mobile-audit-envelope/v1';
export const AUDIT_GRANT_SCHEMA: string = 'saig-mobile-capability-grant/v1';
export const AUDIT_PERMISSION_SCHEMA: string = 'saig-mobile-permission-request/v1';
export const AUDIT_EVENT_SCHEMA: string = 'saig-mobile-audit-event/v1';
export const AUDIT_POLICY_VERSION: string = 'saig-mobile-policy/v1';

export enum AuditDecision {
  CONTINUE = 'CONTINUE',
  ASK = 'ASK',
  STOP = 'STOP',
  REFUSE = 'REFUSE',
  SWITCH_DIRECTION = 'SWITCH_DIRECTION',
  NEEDS_EVIDENCE = 'NEEDS_EVIDENCE'
}

export enum PermissionStatus {
  PROPOSED = 'PROPOSED',
  USER_CONFIRMED = 'USER_CONFIRMED',
  CONSUMED = 'CONSUMED',
  CANCELLED = 'CANCELLED',
  EXPIRED = 'EXPIRED',
  FAILED = 'FAILED'
}

export class AuditCapabilities {
  static readonly LOCAL_KNOWLEDGE_READ: string = 'LOCAL_KNOWLEDGE_READ';
  static readonly LOCAL_MEDIA_READ: string = 'LOCAL_MEDIA_READ';
  static readonly LOCAL_CATALOG_READ: string = 'LOCAL_CATALOG_READ';
  static readonly ROUTE_PLAN: string = 'ROUTE_PLAN';
  static readonly WEATHER_READ_HTTPS: string = 'WEATHER_READ_HTTPS';
  static readonly MODEL_DEEPSEEK_CHAT: string = 'MODEL_DEEPSEEK_CHAT';
  static readonly MAP_ACTION_PROPOSE: string = 'MAP_ACTION_PROPOSE';
  static readonly MAP_ACTION_OPEN_AFTER_CONFIRM: string =
    'MAP_ACTION_OPEN_AFTER_CONFIRM';

  static readonly DENIED_ALWAYS: string[] = [
    'ORDER_CREATE',
    'RIDE_BOOK',
    'PAYMENT',
    'FILE_SYSTEM_WRITE',
    'BACKGROUND_LOCATION',
    'DEVICE_CONTROL',
    'REMOTE_SHELL'
  ];
}

export class AuditEventType {
  static readonly RUN_STARTED: string = 'run_started';
  static readonly TASK_CREATED: string = 'task_created';
  static readonly TASK_REVISED: string = 'task_revised';
  static readonly SOURCE_SELECTED: string = 'source_selected';
  static readonly EVIDENCE_EVALUATED: string = 'evidence_evaluated';
  static readonly DECISION_RESOLVED: string = 'decision_resolved';
  static readonly MODEL_CALL_STARTED: string = 'model_call_started';
  static readonly MODEL_CALL_COMPLETED: string = 'model_call_completed';
  static readonly MODEL_CALL_DEGRADED: string = 'model_call_degraded';
  static readonly ACTION_PROPOSED: string = 'action_proposed';
  static readonly PERMISSION_CONFIRMED: string = 'permission_confirmed';
  static readonly PERMISSION_CONSUMED: string = 'permission_consumed';
  static readonly PERMISSION_CANCELLED: string = 'permission_cancelled';
  static readonly RECEIPT_RECORDED: string = 'receipt_recorded';
  static readonly RUN_INTERRUPTED: string = 'run_interrupted';
  static readonly RUN_RESUMED: string = 'run_resumed';
  static readonly RUN_COMPLETED: string = 'run_completed';
  static readonly RUN_FAILED: string = 'run_failed';
  static readonly AUDIT_CHAIN_BLOCKED: string = 'audit_chain_blocked';
}

export interface TaskAuditEnvelope {
  schema_version: string;
  run_id: string;
  session_id: string;
  task_id: string;
  task_revision: number;
  order_type: string;
  goal_sha256: string;
  constraints_sha256: string;
  input_sha256: string;
  policy_version: string;
  policy_sha256: string;
  capability_grant_sha256: string;
  provider: string;
  model: string;
  allowed_data_scopes: string[];
  tool_ids: string[];
  max_tool_calls: number;
  side_effects_allowed: boolean;
  created_at: string;
  expires_at: string;
}

export interface CapabilityGrant {
  schema_version: string;
  grant_id: string;
  task_id: string;
  task_revision: number;
  order_type: string;
  role_id: string;
  allowed_capabilities: string[];
  denied_capabilities: string[];
  max_tool_calls: number;
  side_effects_allowed: boolean;
  policy_version: string;
  created_at: string;
  expires_at: string;
}

export interface ActionPermissionRecord {
  schema_version: string;
  request_id: string;
  task_id: string;
  task_revision: number;
  run_id: string;
  capability_id: string;
  effect_kind: string;
  adapter_id: string;
  args_sha256: string;
  scope_sha256: string;
  policy_version: string;
  policy_sha256: string;
  expires_at: string;
  status: string;
  created_at: string;
  updated_at: string;
  consumed_at: string;
  receipt_sha256: string;
}

export interface AuditEventInput {
  run_id: string;
  task_id: string;
  event_type: string;
  payload: Record<string, Object>;
}

export interface AuditEvent {
  schema_version: string;
  event_seq: number;
  run_id: string;
  task_id: string;
  event_type: string;
  payload: Record<string, Object>;
  prev_event_hash: string;
  event_hash: string;
  recorded_at: string;
}

export interface AuditHead {
  scope: string;
  last_seq: number;
  last_event_hash: string;
  updated_at: string;
}

export interface AuditHealth {
  status: string;
  chain_ok: boolean;
  events: number;
  last_event_hash: string;
  reason_code: string;
}

export interface AuditSummary {
  status: string;
  task_id: string;
  task_revision: number;
  run_id: string;
  allowed_capabilities: string[];
  sources_count: number;
  provider: string;
  model: string;
  degraded: boolean;
  action_status: string;
  permission_status: string;
  chain_status: string;
  event_count: number;
  last_event_hash: string;
  truth_boundary: string;
}

export interface EvidenceSource {
  source_id: string;
  source_type: string;
  title: string;
  locator: string;
  captured_at: string;
  expires_at: string;
  content_sha256: string;
  trust_flags: string[];
}

export interface EvidenceClaim {
  claim_id: string;
  claim_label_redacted: string;
  source_ids: string[];
  support_status: string;
  freshness_status: string;
  conflict_status: string;
}

export interface EvidenceEvaluation {
  decision: AuditDecision;
  reason_code: string;
  sources_count: number;
  claims_count: number;
  stale_count: number;
  conflict_count: number;
  source_digest: string;
}

export interface DecisionSignals {
  user_stopped: boolean;
  explicitly_prohibited: boolean;
  unsafe_completion_claim: boolean;
  hard_gate_failed: boolean;
  authorization_required: boolean;
  authorization_present: boolean;
  target_identified: boolean;
  missing_required_info: boolean;
  intent_drift: boolean;
  correction_available: boolean;
  evidence_sufficient: boolean;
  evidence_collectable: boolean;
  human_decision_required: boolean;
  reason_code: string;
}

export interface DecisionResolution {
  decision: AuditDecision;
  reason_code: string;
  rule_id: string;
  explanation: string;
  signal_digest: string;
}

export interface AuditReceipt {
  action_id: string;
  request_id: string;
  status: string;
  adapter_id: string;
  args_sha256: string;
  order_started: boolean;
  message: string;
  recorded_at: string;
}

export class AuditContractFactory {
  static async policySha256(): Promise<string> {
    return AuditHash.sha256Text(AUDIT_POLICY_VERSION);
  }

  static async grantHash(grant: CapabilityGrant): Promise<string> {
    return AuditHash.sha256Object(grant);
  }

  static async envelopeHash(envelope: TaskAuditEnvelope): Promise<string> {
    return AuditHash.sha256Object(envelope);
  }

  static async permissionScopeHash(
    request: ActionPermissionRecord
  ): Promise<string> {
    const scope: Record<string, Object> = {
      'task_id': request.task_id,
      'task_revision': request.task_revision,
      'run_id': request.run_id,
      'capability_id': request.capability_id,
      'effect_kind': request.effect_kind,
      'adapter_id': request.adapter_id,
      'args_sha256': request.args_sha256,
      'policy_version': request.policy_version,
      'policy_sha256': request.policy_sha256,
      'expires_at': request.expires_at
    };
    return AuditHash.sha256Object(scope);
  }

  static canonical(value: Object): string {
    return CanonicalJson.stringify(value);
  }
}
