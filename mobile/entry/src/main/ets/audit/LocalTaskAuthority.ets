import { TaskState } from '../services/SaigClient';
import {
  AUDIT_GRANT_SCHEMA,
  AUDIT_POLICY_VERSION,
  AuditCapabilities,
  CapabilityGrant
} from './AuditContracts';

export interface AuthorityCheck {
  allowed: boolean;
  reason_code: string;
}

export class LocalTaskAuthority {
  private static readonly LIFETIME_MS: number = 15 * 60 * 1000;

  static buildGrant(task: TaskState): CapabilityGrant {
    const now = Date.now();
    return {
      schema_version: AUDIT_GRANT_SCHEMA,
      grant_id: `grant-${task.task_id}-${task.revision}`,
      task_id: task.task_id,
      task_revision: task.revision,
      order_type: task.order_type,
      role_id: `city-reception:${task.order_type.toLowerCase()}`,
      allowed_capabilities: LocalTaskAuthority.capabilitiesFor(
        task.order_type
      ),
      denied_capabilities: AuditCapabilities.DENIED_ALWAYS.slice(),
      max_tool_calls: task.order_type === 'GENERAL' ? 1 : 3,
      side_effects_allowed: false,
      policy_version: AUDIT_POLICY_VERSION,
      created_at: new Date(now).toISOString(),
      expires_at: new Date(now + LocalTaskAuthority.LIFETIME_MS).toISOString()
    };
  }

  static validate(
    task: TaskState,
    grant: CapabilityGrant,
    requestedCapability: string
  ): AuthorityCheck {
    if (grant.schema_version !== AUDIT_GRANT_SCHEMA) {
      return LocalTaskAuthority.fail('GRANT_SCHEMA_MISMATCH');
    }
    if (grant.task_id !== task.task_id ||
      grant.task_revision !== task.revision) {
      return LocalTaskAuthority.fail('GRANT_TASK_REVISION_MISMATCH');
    }
    if (grant.side_effects_allowed) {
      return LocalTaskAuthority.fail('GRANT_SIDE_EFFECT_ESCALATION');
    }
    if (grant.denied_capabilities.indexOf(requestedCapability) >= 0) {
      return LocalTaskAuthority.fail('GRANT_CAPABILITY_DENIED');
    }
    if (grant.allowed_capabilities.indexOf(requestedCapability) < 0) {
      return LocalTaskAuthority.fail('GRANT_CAPABILITY_NOT_ALLOWED');
    }
    if (grant.expires_at.length > 0 &&
      Date.parse(grant.expires_at) <= Date.now()) {
      return LocalTaskAuthority.fail('GRANT_EXPIRED');
    }
    return {
      allowed: true,
      reason_code: 'WITHIN_CAPABILITY_SCOPE'
    };
  }

  static hasCapability(grant: CapabilityGrant, capability: string): boolean {
    return !grant.side_effects_allowed &&
      grant.allowed_capabilities.indexOf(capability) >= 0 &&
      grant.denied_capabilities.indexOf(capability) < 0;
  }

  static capabilitiesFor(orderType: string): string[] {
    const common: string[] = [
      AuditCapabilities.LOCAL_KNOWLEDGE_READ,
      AuditCapabilities.LOCAL_MEDIA_READ,
      AuditCapabilities.MODEL_DEEPSEEK_CHAT
    ];
    if (orderType === 'SHORT_ROUTE') {
      return common.concat([
        AuditCapabilities.ROUTE_PLAN,
        AuditCapabilities.MAP_ACTION_PROPOSE,
        AuditCapabilities.MAP_ACTION_OPEN_AFTER_CONFIRM
      ]);
    }
    if (orderType === 'FOOD_LEISURE') {
      return common.concat([
        AuditCapabilities.LOCAL_CATALOG_READ,
        AuditCapabilities.MAP_ACTION_PROPOSE,
        AuditCapabilities.MAP_ACTION_OPEN_AFTER_CONFIRM
      ]);
    }
    if (orderType === 'CITY_SERVICE') {
      return common.concat([
        AuditCapabilities.WEATHER_READ_HTTPS
      ]);
    }
    return common;
  }

  private static fail(reasonCode: string): AuthorityCheck {
    return {
      allowed: false,
      reason_code: reasonCode
    };
  }
}
