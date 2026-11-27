import { ActionInfo, TaskState } from '../services/SaigClient';
import {
  AUDIT_PERMISSION_SCHEMA,
  AUDIT_POLICY_VERSION,
  ActionPermissionRecord,
  AuditCapabilities,
  AuditContractFactory,
  AuditEventType,
  PermissionStatus
} from './AuditContracts';
import { AuditHash } from './CanonicalJson';
import { LocalAuditLedger } from './LocalAuditLedger';

export class LocalActionPermission {
  private static readonly LIFETIME_MS: number = 2 * 60 * 1000;

  private readonly ledger: LocalAuditLedger;

  constructor(ledger: LocalAuditLedger) {
    this.ledger = ledger;
  }

  async proposeMap(
    task: TaskState,
    runId: string,
    action: ActionInfo,
    destination: string
  ): Promise<ActionPermissionRecord> {
    const now = Date.now();
    const args = this.mapArguments(task, action, destination);
    const request: ActionPermissionRecord = {
      schema_version: AUDIT_PERMISSION_SCHEMA,
      request_id: `permission-${action.action_id}`,
      task_id: task.task_id,
      task_revision: task.revision,
      run_id: runId,
      capability_id: AuditCapabilities.MAP_ACTION_OPEN_AFTER_CONFIRM,
      effect_kind: 'EXTERNAL_APP_OPEN',
      adapter_id: action.adapter,
      args_sha256: await AuditHash.sha256Object(args),
      scope_sha256: '',
      policy_version: AUDIT_POLICY_VERSION,
      policy_sha256: await AuditContractFactory.policySha256(),
      expires_at: new Date(now + LocalActionPermission.LIFETIME_MS).toISOString(),
      status: PermissionStatus.PROPOSED,
      created_at: new Date(now).toISOString(),
      updated_at: new Date(now).toISOString(),
      consumed_at: '',
      receipt_sha256: ''
    };
    request.scope_sha256 =
      await AuditContractFactory.permissionScopeHash(request);
    await this.ledger.recordProposedPermission(request);
    return request;
  }

  async confirm(
    requestId: string
  ): Promise<ActionPermissionRecord> {
    return this.ledger.transitionPermission(
      requestId,
      [PermissionStatus.PROPOSED],
      PermissionStatus.USER_CONFIRMED,
      AuditEventType.PERMISSION_CONFIRMED,
      {
        'request_id': requestId,
        'from_status': PermissionStatus.PROPOSED,
        'to_status': PermissionStatus.USER_CONFIRMED
      }
    );
  }

  async consumeMap(
    request: ActionPermissionRecord,
    task: TaskState,
    action: ActionInfo,
    destination: string
  ): Promise<ActionPermissionRecord> {
    if (request.task_id !== task.task_id ||
      request.task_revision !== task.revision) {
      throw new Error('AUDIT_PERMISSION_TASK_CHANGED');
    }
    const argsHash = await AuditHash.sha256Object(
      this.mapArguments(task, action, destination)
    );
    if (argsHash !== request.args_sha256) {
      throw new Error('AUDIT_PERMISSION_ARGUMENTS_CHANGED');
    }
    return this.ledger.transitionPermission(
      request.request_id,
      [PermissionStatus.USER_CONFIRMED],
      PermissionStatus.CONSUMED,
      AuditEventType.PERMISSION_CONSUMED,
      {
        'request_id': request.request_id,
        'from_status': PermissionStatus.USER_CONFIRMED,
        'to_status': PermissionStatus.CONSUMED,
        'args_sha256': argsHash
      }
    );
  }

  async cancel(
    requestId: string,
    reasonCode: string
  ): Promise<ActionPermissionRecord> {
    return this.ledger.transitionPermission(
      requestId,
      [PermissionStatus.PROPOSED, PermissionStatus.USER_CONFIRMED],
      PermissionStatus.CANCELLED,
      AuditEventType.PERMISSION_CANCELLED,
      {
        'request_id': requestId,
        'reason_code': reasonCode,
        'to_status': PermissionStatus.CANCELLED
      }
    );
  }

  async expire(
    requestId: string
  ): Promise<ActionPermissionRecord> {
    return this.ledger.transitionPermission(
      requestId,
      [PermissionStatus.PROPOSED, PermissionStatus.USER_CONFIRMED],
      PermissionStatus.EXPIRED,
      AuditEventType.PERMISSION_CANCELLED,
      {
        'request_id': requestId,
        'reason_code': 'PERMISSION_EXPIRED',
        'to_status': PermissionStatus.EXPIRED
      }
    );
  }

  async load(requestId: string): Promise<ActionPermissionRecord | null> {
    return this.ledger.getPermission(requestId);
  }

  private mapArguments(
    task: TaskState,
    action: ActionInfo,
    destination: string
  ): Record<string, Object> {
    return {
      'task_id': task.task_id,
      'task_revision': task.revision,
      'action': action.action,
      'adapter': action.adapter,
      'destination': destination.trim().substring(0, 80)
    };
  }
}
