import { TaskState } from '../services/SaigClient';
import {
  AuditHealth,
  AuditSummary,
  CapabilityGrant,
  EvidenceEvaluation,
  TaskAuditEnvelope
} from './AuditContracts';

export class LocalAuditProjection {
  static build(
    task: TaskState,
    runId: string,
    envelope: TaskAuditEnvelope,
    grant: CapabilityGrant,
    evidence: EvidenceEvaluation,
    provider: string,
    degraded: boolean,
    actionStatus: string,
    permissionStatus: string,
    health: AuditHealth
  ): AuditSummary {
    return {
      status: health.chain_ok ? 'AUDITED' : 'UNAUDITED_LOCAL',
      task_id: task.task_id,
      task_revision: task.revision,
      run_id: runId,
      allowed_capabilities: grant.allowed_capabilities.slice(),
      sources_count: evidence.sources_count,
      provider: provider,
      model: envelope.model,
      degraded: degraded,
      action_status: actionStatus,
      permission_status: permissionStatus,
      chain_status: health.status,
      event_count: health.events,
      last_event_hash: health.last_event_hash,
      truth_boundary:
        '这是可核验的审计摘要，不是模型隐藏思维链；审计记录不代表真实支付、下单或叫车。'
    };
  }
}
