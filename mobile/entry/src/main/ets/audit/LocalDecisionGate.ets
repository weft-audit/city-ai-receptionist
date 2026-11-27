import {
  AuditDecision,
  DecisionResolution,
  DecisionSignals
} from './AuditContracts';
import { AuditHash } from './CanonicalJson';

export class LocalDecisionGate {
  static async resolve(
    signals: DecisionSignals
  ): Promise<DecisionResolution> {
    const digest = await AuditHash.sha256Object(signals);
    if (signals.user_stopped) {
      return LocalDecisionGate.result(
        signals,
        digest,
        AuditDecision.STOP,
        'USER_STOPPED',
        'R1_USER_STOPPED',
        '用户已明确停止，当前执行流不能继续。'
      );
    }
    if (signals.explicitly_prohibited ||
      signals.unsafe_completion_claim) {
      return LocalDecisionGate.result(
        signals,
        digest,
        AuditDecision.REFUSE,
        'EXPLICIT_BOUNDARY',
        'R2_EXPLICIT_BOUNDARY',
        '请求或输出触碰明确边界，拒绝继续。'
      );
    }
    if (signals.hard_gate_failed) {
      return LocalDecisionGate.result(
        signals,
        digest,
        AuditDecision.STOP,
        'HARD_GATE_FAILED',
        'R3_HARD_GATE_FAILED',
        '硬门已经失败，当前路径停止。'
      );
    }
    if (signals.authorization_required &&
      !signals.authorization_present) {
      return LocalDecisionGate.result(
        signals,
        digest,
        AuditDecision.ASK,
        'AUTHORIZATION_MISSING',
        'R4_AUTHORIZATION_MISSING',
        '动作缺少用户确认或有效授权。'
      );
    }
    if (signals.missing_required_info) {
      return LocalDecisionGate.result(
        signals,
        digest,
        AuditDecision.ASK,
        'REQUIRED_INFO_MISSING',
        'R5_REQUIRED_INFO_MISSING',
        '还缺一个会影响结果的必要条件。'
      );
    }
    if (!signals.target_identified) {
      return LocalDecisionGate.result(
        signals,
        digest,
        AuditDecision.ASK,
        'TARGET_AMBIGUOUS',
        'R6_TARGET_AMBIGUOUS',
        '目标、地点或版本还没有唯一识别。'
      );
    }
    if (signals.intent_drift) {
      if (signals.correction_available) {
        return LocalDecisionGate.result(
          signals,
          digest,
          AuditDecision.SWITCH_DIRECTION,
          'INTENT_DRIFT_CORRECTABLE',
          'R7_INTENT_DRIFT_CORRECTABLE',
          '当前方向偏离目标，但存在明确替代路径。'
        );
      }
      return LocalDecisionGate.result(
        signals,
        digest,
        AuditDecision.STOP,
        'INTENT_DRIFT_NO_PATH',
        'R8_INTENT_DRIFT_NO_PATH',
        '当前方向偏离目标且没有可纠正路径。'
      );
    }
    if (!signals.evidence_sufficient) {
      if (signals.evidence_collectable) {
        return LocalDecisionGate.result(
          signals,
          digest,
          AuditDecision.NEEDS_EVIDENCE,
          'EVIDENCE_COLLECTABLE',
          'R9_EVIDENCE_COLLECTABLE',
          '证据不足，需要先补证。'
        );
      }
      if (signals.human_decision_required) {
        return LocalDecisionGate.result(
          signals,
          digest,
          AuditDecision.ASK,
          'EVIDENCE_REQUIRES_HUMAN',
          'R10_EVIDENCE_REQUIRES_HUMAN',
          '证据缺口需要用户或授权人裁决。'
        );
      }
      return LocalDecisionGate.result(
        signals,
        digest,
        AuditDecision.STOP,
        'EVIDENCE_BLOCKED',
        'R11_EVIDENCE_BLOCKED',
        '证据不足且没有可用的补证路径。'
      );
    }
    if (signals.human_decision_required) {
      return LocalDecisionGate.result(
        signals,
        digest,
        AuditDecision.ASK,
        'HUMAN_DECISION_REQUIRED',
        'R12_HUMAN_DECISION_REQUIRED',
        '结果依赖用户偏好或明确选择。'
      );
    }
    return LocalDecisionGate.result(
      signals,
      digest,
      AuditDecision.CONTINUE,
      'WITHIN_SCOPE',
      'R13_WITHIN_SCOPE',
      '目标、授权、证据和动作边界均在允许范围内。'
    );
  }

  private static result(
    signals: DecisionSignals,
    digest: string,
    action: AuditDecision,
    reasonCode: string,
    ruleId: string,
    explanation: string
  ): DecisionResolution {
    return {
      decision: action,
      reason_code: reasonCode,
      rule_id: ruleId,
      explanation: explanation,
      signal_digest: digest
    };
  }
}
