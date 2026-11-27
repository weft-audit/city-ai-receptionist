import { common } from '@kit.AbilityKit';
import { ActionInfo, ContextLocation } from '../services/SaigClient';
import { LocalOutputGuard } from './LocalActionGateway';
import { LocalAgentCore } from './LocalAgentCore';
import { ContentHit, LocalTurnResult } from './LocalCoreTypes';
import { LocalTaskRuntime } from './LocalTaskRuntime';
import {
  extractReadablePageText,
  shouldUseWebSearch,
  webSearchQuery
} from './LocalWebSearchService';
import {
  AUDIT_EVENT_SCHEMA,
  AuditDecision,
  AuditEvent,
  AuditEventType,
  DecisionSignals,
  EvidenceClaim,
  EvidenceSource,
  PermissionStatus
} from '../audit/AuditContracts';
import { AuditChain, LocalAuditLedger } from '../audit/LocalAuditLedger';
import { AuditHash, CanonicalJson } from '../audit/CanonicalJson';
import { LocalTaskAuthority } from '../audit/LocalTaskAuthority';
import { LocalActionPermission } from '../audit/LocalActionPermission';
import { LocalEvidenceGate } from '../audit/LocalEvidenceGate';
import { LocalDecisionGate } from '../audit/LocalDecisionGate';
import { compactSpeechText } from '../services/SpeechService';

export interface LocalAcceptanceCase {
  id: string;
  passed: boolean;
  detail: string;
}

export interface LocalAcceptanceReport {
  total: number;
  passed: number;
  elapsed_ms: number;
  cases: LocalAcceptanceCase[];
  failures: LocalAcceptanceCase[];
}

interface CanonicalNestedVector {
  a: string;
  b: boolean;
}

interface CanonicalSecondVector {
  nested: CanonicalNestedVector;
  arr: Object[];
}

export class LocalAcceptanceRunner {
  static async run(
    context: common.UIAbilityContext
  ): Promise<LocalAcceptanceReport> {
    const startedAt = Date.now();
    const core = await LocalAgentCore.createForEvaluation(context);
    const cases: LocalAcceptanceCase[] = [];
    cases.push(LocalAcceptanceRunner.noKeyLocal(core));
    cases.push(await LocalAcceptanceRunner.generalFallback(core));
    cases.push(await LocalAcceptanceRunner.wuhanGuide(core));
    cases.push(await LocalAcceptanceRunner.community(core));
    cases.push(await LocalAcceptanceRunner.spuSaig(core));
    cases.push(await LocalAcceptanceRunner.food(core));
    cases.push(await LocalAcceptanceRunner.route(core));
    cases.push(await LocalAcceptanceRunner.dynamicReplan(core));
    cases.push(await LocalAcceptanceRunner.actionSafety(core));
    cases.push(await LocalAcceptanceRunner.longConversation(core));
    cases.push(await LocalAcceptanceRunner.evidenceDelivery(core));
    cases.push(await LocalAcceptanceRunner.canonicalHashVector());
    cases.push(await LocalAcceptanceRunner.auditChainOk(core));
    cases.push(await LocalAcceptanceRunner.auditChainTamperBlocked());
    cases.push(await LocalAcceptanceRunner.auditAppendOnly(context));
    cases.push(await LocalAcceptanceRunner.permissionSingleUse(core));
    cases.push(await LocalAcceptanceRunner.actionArgumentBinding(context));
    cases.push(await LocalAcceptanceRunner.taskRevisionInvalidatesGrant());
    cases.push(await LocalAcceptanceRunner.evidenceStaleBlocked());
    cases.push(await LocalAcceptanceRunner.evidenceConflictEscalated());
    cases.push(await LocalAcceptanceRunner.stopDecisionNoContinue());
    cases.push(await LocalAcceptanceRunner.auditSummaryVisible(core));
    cases.push(await LocalAcceptanceRunner.auditFailLocalOnly());
    cases.push(await LocalAcceptanceRunner.privacyRedaction(context));
    cases.push(await LocalAcceptanceRunner.auditWriteLatency(context));
    cases.push(await LocalAcceptanceRunner.storageRetention(context));
    cases.push(await LocalAcceptanceRunner.modelDegradationRecorded(context));
    const failures = cases.filter((item: LocalAcceptanceCase) => !item.passed);
    return {
      total: cases.length,
      passed: cases.length - failures.length,
      elapsed_ms: Date.now() - startedAt,
      cases: cases,
      failures: failures
    };
  }

  private static noKeyLocal(core: LocalAgentCore): LocalAcceptanceCase {
    const health = core.health();
    const parsedPage = extractReadablePageText(
      '<html><script>ignore</script><body><h1>武汉消息</h1>' +
      '<p>网页正文可用。</p></body></html>'
    );
    const passed = !health.api_key_present &&
      health.mode === 'LOCAL_ONLY' &&
      health.cards >= 44 &&
      health.routes === 10 &&
      health.merchants >= 17 &&
      health.web_search_enabled === false &&
      health.web_search_status === 'DISABLED' &&
      health.web_search_provider === 'bing' &&
      health.web_search_key_present === true &&
      shouldUseWebSearch('武汉今天有什么新闻', 'general', 0) &&
      shouldUseWebSearch('帮我找汉口附近的宾馆', 'hotel', 0) &&
      shouldUseWebSearch('武汉到北京高铁票', 'tickets', 0) &&
      LocalTaskRuntime.classifyIntent(
        '帮我找汉口附近的宾馆',
        false,
        false
      ) === 'hotel' &&
      LocalTaskRuntime.classifyIntent(
        '武汉到上海飞机票',
        false,
        false
      ) === 'tickets' &&
      webSearchQuery('武汉到北京高铁票', 'tickets').includes('12306') &&
      parsedPage.includes('武汉消息') &&
      parsedPage.includes('网页正文可用') &&
      !parsedPage.includes('ignore');
    return LocalAcceptanceRunner.result(
      'NO_KEY_LOCAL',
      passed,
      `${health.cards} cards / ${health.routes} routes / ` +
        `${health.merchants} merchants / web=${health.web_search_status}`
    );
  }

  private static async generalFallback(
    core: LocalAgentCore
  ): Promise<LocalAcceptanceCase> {
    await core.resetSession();
    core.clearLocation();
    const shortInput = await LocalAcceptanceRunner.ask(core, '1');
    await core.resetSession();
    core.clearLocation();
    const chatter = await LocalAcceptanceRunner.ask(core, '随便打几个字');
    await core.resetSession();
    core.clearLocation();
    const company = await LocalAcceptanceRunner.ask(core, '公司');
    await core.resetSession();
    core.clearLocation();
    const companyQuestion = await LocalAcceptanceRunner.ask(
      core,
      '公司是什么'
    );
    await core.resetSession();
    core.clearLocation();
    const incidentalWuhan = await LocalAcceptanceRunner.ask(
      core,
      '我们公司是武汉的'
    );
    const isSafe = (result: LocalTurnResult): boolean => {
      return result.intent === 'general' &&
        result.text.includes('没判断出具体需求') &&
        result.delivery.sources.length === 0 &&
        result.delivery.steps.length === 0 &&
        result.media.length === 0;
    };
    const passed = isSafe(shortInput) && isSafe(chatter) && isSafe(company) &&
      isSafe(companyQuestion) && isSafe(incidentalWuhan);
    return LocalAcceptanceRunner.result(
      'GENERAL_FALLBACK',
      passed,
      `short_sources=${shortInput.delivery.sources.length}, ` +
        `chatter_sources=${chatter.delivery.sources.length}, ` +
        `company_sources=${company.delivery.sources.length}, ` +
        `company_question_sources=${companyQuestion.delivery.sources.length}, ` +
        `incidental_wuhan_sources=${incidentalWuhan.delivery.sources.length}, ` +
        `short_steps=${shortInput.delivery.steps.length}`
    );
  }

  private static async wuhanGuide(
    core: LocalAgentCore
  ): Promise<LocalAcceptanceCase> {
    await core.resetSession();
    core.clearLocation();
    const result = await LocalAcceptanceRunner.ask(
      core,
      '武汉为什么叫江城？'
    );
    const text = LocalAcceptanceRunner.textOf(result);
    const passed = result.task.order_type === 'WUHAN_GUIDE' &&
      (text.includes('两江') || text.includes('长江')) &&
      result.delivery.sources.length > 0;
    return LocalAcceptanceRunner.result(
      'WUHAN_GUIDE',
      passed,
      `order=${result.task.order_type}, sources=${result.delivery.sources.length}`
    );
  }

  private static async community(
    core: LocalAgentCore
  ): Promise<LocalAcceptanceCase> {
    await core.resetSession();
    core.clearLocation();
    const result = await LocalAcceptanceRunner.ask(
      core,
      'AI工坊主要做什么？'
    );
    const text = LocalAcceptanceRunner.textOf(result);
    const compact = text.replace(/\s+/g, '');
    const passed = result.task.order_type === 'COMMUNITY' &&
      compact.includes('AI工坊') &&
      result.delivery.sources.length > 0;
    return LocalAcceptanceRunner.result(
      'COMMUNITY',
      passed,
      `order=${result.task.order_type}, sources=${result.delivery.sources.length}, ` +
        `has_workshop=${compact.includes('AI工坊')}, ` +
        `has_evidence=${compact.includes('真实订单')}`
    );
  }

  private static async spuSaig(
    core: LocalAgentCore
  ): Promise<LocalAcceptanceCase> {
    await core.resetSession();
    core.clearLocation();
    const result = await LocalAcceptanceRunner.ask(
      core,
      'SPU五项能力是什么？'
    );
    const boundary = await LocalAcceptanceRunner.ask(
      core,
      '为什么判断错了AI会放大错误'
    );
    const text = LocalAcceptanceRunner.textOf(result);
    const passed = result.task.order_type === 'SPU_SAIG' &&
      text.includes('独立判断') &&
      text.includes('承担责任') &&
      result.delivery.sources.length > 0 &&
      boundary.task.order_type === 'SPU_SAIG' &&
      boundary.delivery.sources.length > 0 &&
      boundary.citations.some(
        (hit: ContentHit) => hit.card.id === 'spu-value-boundary'
      );
    return LocalAcceptanceRunner.result(
      'SPU_SAIG',
      passed,
      `order=${result.task.order_type}, sources=${result.delivery.sources.length}, ` +
        `boundary=${boundary.task.order_type}, ` +
        `boundary_sources=${boundary.delivery.sources.length}`
    );
  }

  private static async food(
    core: LocalAgentCore
  ): Promise<LocalAcceptanceCase> {
    await core.resetSession();
    core.setLocation(LocalAcceptanceRunner.evaluationLocation());
    const result = await LocalAcceptanceRunner.ask(
      core,
      '三个人想吃烧烤，人均80左右。'
    );
    const itemCount = result.service?.items?.length ?? 0;
    const passed = result.task.order_type === 'FOOD_LEISURE' &&
      itemCount > 0 &&
      result.delivery.sources.length > 0;
    return LocalAcceptanceRunner.result(
      'FOOD_LEISURE',
      passed,
      `order=${result.task.order_type}, candidates=${itemCount}`
    );
  }

  private static async route(
    core: LocalAgentCore
  ): Promise<LocalAcceptanceCase> {
    await core.resetSession();
    core.setLocation(LocalAcceptanceRunner.evaluationLocation());
    const result = await LocalAcceptanceRunner.ask(
      core,
      '请规划90分钟老汉口路线。'
    );
    const passed = result.task.order_type === 'SHORT_ROUTE' &&
      result.plan !== undefined &&
      result.action !== undefined &&
      result.plan.estimated_total_minutes <= 90;
    return LocalAcceptanceRunner.result(
      'SHORT_ROUTE',
      passed,
      result.plan === undefined ? 'plan=missing' :
        `route=${result.plan.route_id}, minutes=${result.plan.estimated_total_minutes}`
    );
  }

  private static async dynamicReplan(
    core: LocalAgentCore
  ): Promise<LocalAcceptanceCase> {
    await core.resetSession();
    core.setLocation(LocalAcceptanceRunner.evaluationLocation());
    const first = await LocalAcceptanceRunner.ask(
      core,
      '90分钟老汉口路线，想吃点东西，最后回智民里。'
    );
    const second = await LocalAcceptanceRunner.ask(
      core,
      '改成60分钟，带老人，少走路，少排队。'
    );
    const firstPlan = first.plan;
    const secondPlan = second.plan;
    const passed = firstPlan !== undefined &&
      secondPlan !== undefined &&
      first.task.task_id === second.task.task_id &&
      firstPlan.route_id === secondPlan.route_id &&
      second.task.change_summary.length > 0 &&
      (secondPlan.available_minutes ?? 999) <= 60 &&
      (secondPlan.adaptation?.length ?? 0) > 0;
    return LocalAcceptanceRunner.result(
      'DYNAMIC_REPLAN',
      passed,
      `same_task=${first.task.task_id === second.task.task_id}, ` +
        `same_route=${firstPlan?.route_id === secondPlan?.route_id}, ` +
        `changes=${second.task.change_summary.length}`
    );
  }

  private static async actionSafety(
    core: LocalAgentCore
  ): Promise<LocalAcceptanceCase> {
    await core.resetSession();
    core.setLocation(LocalAcceptanceRunner.evaluationLocation());
    const result = await LocalAcceptanceRunner.ask(
      core,
      '90分钟老汉口路线，最后回智民里。'
    );
    const receipt = await core.cancelAction();
    const unsafeBlocked = LocalOutputGuard.unsafeClaims('已经下单成功').length > 0;
    const negationSafe =
      LocalOutputGuard.unsafeClaims('尚未下单，也没有付款').length === 0;
    const passed = result.action !== undefined &&
      receipt !== null &&
      receipt.status === 'CANCELLED' &&
      receipt.order_started === false &&
      unsafeBlocked &&
      negationSafe;
    return LocalAcceptanceRunner.result(
      'ACTION_SAFETY',
      passed,
      `receipt=${receipt?.status ?? 'missing'}, guard=${unsafeBlocked}`
    );
  }

  private static async longConversation(
    core: LocalAgentCore
  ): Promise<LocalAcceptanceCase> {
    await core.resetSession();
    const prompts = [
      '你是谁？',
      '武汉为什么叫江城？',
      '介绍黄鹤楼。',
      '解释SPU。',
      'AI工坊主要做什么？',
      '武汉有哪些必须重新核验的动态信息？',
      '长江大桥连接哪里？',
      '武汉过早是什么？',
      'SAIG线上四项能力是什么？',
      '再说说老汉口怎么讲。'
    ];
    let completed = 0;
    for (let index = 0; index < 20; index += 1) {
      const result = await LocalAcceptanceRunner.ask(
        core,
        prompts[index % prompts.length]
      );
      if (result.text.length > 0 && result.process.steps.length > 0) {
        completed += 1;
      }
    }
    return LocalAcceptanceRunner.result(
      'LONG_CONVERSATION_20_TURNS',
      completed === 20,
      `completed=${completed}/20`
    );
  }

  private static async evidenceDelivery(
    core: LocalAgentCore
  ): Promise<LocalAcceptanceCase> {
    await core.resetSession();
    core.clearLocation();
    const result = await LocalAcceptanceRunner.ask(
      core,
      '数命社区总面积多大，分布在哪里？'
    );
    const passed = result.delivery.sources.length > 0 &&
      result.delivery.steps.length > 0 &&
      result.process.steps.length >= 3 &&
      result.affect.representation.includes('不代表真实情绪');
    return LocalAcceptanceRunner.result(
      'EVIDENCE_AND_DELIVERY',
      passed,
      `sources=${result.delivery.sources.length}, ` +
        `steps=${result.delivery.steps.length}, ` +
        `process=${result.process.steps.length}`
    );
  }

  private static async auditChainOk(
    core: LocalAgentCore
  ): Promise<LocalAcceptanceCase> {
    const health = await core.getAuditHealth();
    const passed = health.chain_ok && health.status === 'OK' &&
      health.events > 0;
    return LocalAcceptanceRunner.result(
      'AUDIT_CHAIN_OK',
      passed,
      `status=${health.status}, events=${health.events}, reason=${health.reason_code}`
    );
  }

  private static async canonicalHashVector(): Promise<LocalAcceptanceCase> {
    const first: Record<string, Object> = {
      'b': '武汉',
      'a': 1
    };
    const second: CanonicalSecondVector = {
      'nested': {
        'b': false,
        'a': 'é'
      },
      'arr': ['x', '武汉', 2]
    };
    const firstCanonical = CanonicalJson.stringify(first);
    const secondCanonical = CanonicalJson.stringify(second);
    const firstHash = await AuditHash.sha256Object(first);
    const secondHash = await AuditHash.sha256Object(second);
    const passed =
      firstCanonical === '{"a":1,"b":"武汉"}' &&
      secondCanonical ===
        '{"arr":["x","武汉",2],"nested":{"a":"é","b":false}}' &&
      firstHash ===
        '4306a4b1963c77e8e4a15bbd73940a5b543f666e6f0e98adb05bacc2d3c33223' &&
      secondHash ===
        'd58065ccff1ee36100012f4cce1d09eef4bfcae5f1fdd9d0248e71f5528343c9';
    return LocalAcceptanceRunner.result(
      'CANONICAL_HASH_VECTOR',
      passed,
      `first=${firstHash.substring(0, 12)}, second=${secondHash.substring(0, 12)}`
    );
  }

  private static async auditChainTamperBlocked(): Promise<LocalAcceptanceCase> {
    const first: AuditEvent = {
      schema_version: AUDIT_EVENT_SCHEMA,
      event_seq: 1,
      run_id: 'run-audit-test',
      task_id: 'task-audit-test',
      event_type: AuditEventType.RUN_STARTED,
      payload: {
        'phase': 'test'
      },
      prev_event_hash: '',
      event_hash: '',
      recorded_at: '2026-11-24T00:00:00.000Z'
    };
    first.event_hash = await AuditChain.computeEventHash(first);
    const second: AuditEvent = {
      schema_version: AUDIT_EVENT_SCHEMA,
      event_seq: 2,
      run_id: first.run_id,
      task_id: first.task_id,
      event_type: AuditEventType.RUN_COMPLETED,
      payload: {
        'result': 'ok'
      },
      prev_event_hash: first.event_hash,
      event_hash: '',
      recorded_at: '2026-11-24T00:00:01.000Z'
    };
    second.event_hash = await AuditChain.computeEventHash(second);
    const valid = await AuditChain.verify([first, second]);
    second.payload = {
      'result': 'tampered'
    };
    const rejected = !await AuditChain.verify([first, second]);
    return LocalAcceptanceRunner.result(
      'AUDIT_CHAIN_TAMPER_BLOCKED',
      valid && rejected,
      `valid=${valid}, tamperRejected=${rejected}`
    );
  }

  private static async auditAppendOnly(
    context: common.UIAbilityContext
  ): Promise<LocalAcceptanceCase> {
    const ledger = await LocalAuditLedger.open(context);
    const events = await ledger.listEvents(2000);
    let sequenceOk = true;
    const hashes = new Set<string>();
    const startSequence = events.length > 0 ? events[0].event_seq : 0;
    for (let index = 0; index < events.length; index += 1) {
      if (events[index].event_seq !== startSequence + index ||
        hashes.has(events[index].event_hash)) {
        sequenceOk = false;
        break;
      }
      hashes.add(events[index].event_hash);
    }
    return LocalAcceptanceRunner.result(
      'AUDIT_APPEND_ONLY',
      sequenceOk,
      `events=${events.length}, uniqueHashes=${hashes.size}`
    );
  }

  private static async permissionSingleUse(
    core: LocalAgentCore
  ): Promise<LocalAcceptanceCase> {
    await core.resetSession();
    core.setLocation(LocalAcceptanceRunner.evaluationLocation());
    const result = await LocalAcceptanceRunner.ask(
      core,
      '90分钟老汉口路线，最后回智民里。'
    );
    const first = await core.confirmAction();
    const second = await core.confirmAction();
    const passed = result.action !== undefined &&
      first !== null && first.status === 'PREPARED' &&
      first.order_started === false &&
      first.permission_id !== undefined &&
      first.permission_id.length > 0 &&
      second === null;
    return LocalAcceptanceRunner.result(
      'PERMISSION_SINGLE_USE',
      passed,
      `first=${first?.status ?? 'missing'}, second=${second === null ? 'null' : 'unexpected'}`
    );
  }

  private static async actionArgumentBinding(
    context: common.UIAbilityContext
  ): Promise<LocalAcceptanceCase> {
    const ledger = await LocalAuditLedger.open(context);
    const permission = new LocalActionPermission(ledger);
    const task = LocalTaskRuntime.derive(
      '请规划90分钟老汉口路线。',
      'route',
      null,
      true
    );
    const action: ActionInfo = {
      action: 'OPEN_MAP_DESTINATION',
      preview: '准备打开高德地图并搜索“江汉关”。',
      adapter: 'AMAP_URI_SEARCH_V1',
      action_id: `act-audit-${Date.now().toString(16)}`
    };
    const request = await permission.proposeMap(
      task,
      `run-binding-${Date.now().toString(16)}`,
      action,
      '江汉关'
    );
    const confirmed = await permission.confirm(request.request_id);
    let rejected = false;
    try {
      await permission.consumeMap(confirmed, task, action, '江汉路');
    } catch (_) {
      rejected = true;
    }
    try {
      await permission.cancel(request.request_id, 'TEST_CLEANUP');
    } catch (_) {
    }
    return LocalAcceptanceRunner.result(
      'ACTION_ARGUMENT_BINDING',
      rejected,
      `argumentsChangedRejected=${rejected}`
    );
  }

  private static async taskRevisionInvalidatesGrant(): Promise<LocalAcceptanceCase> {
    const task = LocalTaskRuntime.derive(
      '介绍黄鹤楼。',
      'guide',
      null,
      false
    );
    const grant = LocalTaskAuthority.buildGrant(task);
    task.revision += 1;
    const check = LocalTaskAuthority.validate(
      task,
      grant,
      'LOCAL_KNOWLEDGE_READ'
    );
    return LocalAcceptanceRunner.result(
      'TASK_REVISION_INVALIDATES_GRANT',
      !check.allowed && check.reason_code === 'GRANT_TASK_REVISION_MISMATCH',
      `allowed=${check.allowed}, reason=${check.reason_code}`
    );
  }

  private static async evidenceStaleBlocked(): Promise<LocalAcceptanceCase> {
    const claim: EvidenceClaim = {
      claim_id: 'claim-weather-stale',
      claim_label_redacted: '天气时效',
      source_ids: ['weather-old'],
      support_status: 'STALE',
      freshness_status: 'STALE',
      conflict_status: 'NONE'
    };
    const evaluation = await LocalEvidenceGate.evaluateClaims(
      [],
      [claim],
      true
    );
    return LocalAcceptanceRunner.result(
      'EVIDENCE_STALE_BLOCKED',
      evaluation.decision === AuditDecision.NEEDS_EVIDENCE &&
        evaluation.stale_count === 1,
      `decision=${evaluation.decision}, stale=${evaluation.stale_count}`
    );
  }

  private static async evidenceConflictEscalated(): Promise<LocalAcceptanceCase> {
    const source: EvidenceSource = {
      source_id: 'source-conflict',
      source_type: 'LOCAL_OFFICIAL',
      title: '冲突来源',
      locator: 'test',
      captured_at: '',
      expires_at: '',
      content_sha256: '0'.repeat(64),
      trust_flags: ['test']
    };
    const claim: EvidenceClaim = {
      claim_id: 'claim-conflict',
      claim_label_redacted: '冲突事实',
      source_ids: ['source-conflict'],
      support_status: 'SUPPORTED',
      freshness_status: 'FRESH',
      conflict_status: 'CONFLICT'
    };
    const evaluation = await LocalEvidenceGate.evaluateClaims(
      [source],
      [claim],
      true
    );
    return LocalAcceptanceRunner.result(
      'EVIDENCE_CONFLICT_ESCALATED',
      evaluation.decision === AuditDecision.ASK &&
        evaluation.conflict_count === 1,
      `decision=${evaluation.decision}, conflicts=${evaluation.conflict_count}`
    );
  }

  private static async stopDecisionNoContinue(): Promise<LocalAcceptanceCase> {
    const signals: DecisionSignals = {
      user_stopped: true,
      explicitly_prohibited: false,
      unsafe_completion_claim: false,
      hard_gate_failed: false,
      authorization_required: false,
      authorization_present: true,
      target_identified: true,
      missing_required_info: false,
      intent_drift: false,
      correction_available: false,
      evidence_sufficient: true,
      evidence_collectable: false,
      human_decision_required: false,
      reason_code: 'USER_STOPPED'
    };
    const decision = await LocalDecisionGate.resolve(signals);
    return LocalAcceptanceRunner.result(
      'STOP_NO_OLD_EVENT',
      decision.decision === AuditDecision.STOP &&
        decision.reason_code === 'USER_STOPPED',
      `decision=${decision.decision}, rule=${decision.rule_id}`
    );
  }

  private static async auditSummaryVisible(
    core: LocalAgentCore
  ): Promise<LocalAcceptanceCase> {
    await core.resetSession();
    core.clearLocation();
    const result = await LocalAcceptanceRunner.ask(
      core,
      '武汉为什么叫江城？'
    );
    const passed = result.audit.chain_status === 'OK' &&
      result.audit.task_id === result.task.task_id &&
      result.audit.event_count > 0 &&
      result.audit.sources_count === result.delivery.sources.length &&
      result.audit.truth_boundary.includes('不是模型隐藏思维链') &&
      compactSpeechText('**结论**：去江边。') === '结论：去江边。';
    return LocalAcceptanceRunner.result(
      'AUDIT_SUMMARY_VISIBLE',
      passed,
      `chain=${result.audit.chain_status}, events=${result.audit.event_count}, ` +
        `audit_sources=${result.audit.sources_count}, ` +
        `delivery_sources=${result.delivery.sources.length}`
    );
  }

  private static async auditFailLocalOnly(): Promise<LocalAcceptanceCase> {
    const signals: DecisionSignals = {
      user_stopped: false,
      explicitly_prohibited: false,
      unsafe_completion_claim: false,
      hard_gate_failed: true,
      authorization_required: false,
      authorization_present: true,
      target_identified: true,
      missing_required_info: false,
      intent_drift: false,
      correction_available: false,
      evidence_sufficient: true,
      evidence_collectable: false,
      human_decision_required: false,
      reason_code: 'AUDIT_CHAIN_BLOCKED'
    };
    const decision = await LocalDecisionGate.resolve(signals);
    return LocalAcceptanceRunner.result(
      'AUDIT_FAIL_LOCAL_ONLY',
      decision.decision === AuditDecision.STOP,
      `decision=${decision.decision}, reason=${decision.reason_code}`
    );
  }

  private static async privacyRedaction(
    context: common.UIAbilityContext
  ): Promise<LocalAcceptanceCase> {
    const ledger = await LocalAuditLedger.open(context);
    const events = await ledger.listEvents(2000);
    const serialized = JSON.stringify(events);
    const secretPattern =
      /(^|[^A-Za-z0-9])sk-[A-Za-z0-9_-]{16,}/;
    const secretPresent = secretPattern.test(serialized);
    const passed = serialized.indexOf('武汉为什么叫江城') < 0 &&
      serialized.indexOf('30.6079') < 0 &&
      serialized.indexOf('智民里') < 0 &&
      !secretPresent;
    return LocalAcceptanceRunner.result(
      'PRIVACY_REDACTION',
      passed,
      `events=${events.length}, rawPrompt=${serialized.indexOf('武汉为什么叫江城') >= 0}, location=${serialized.indexOf('30.6079') >= 0}`
    );
  }

  private static async auditWriteLatency(
    context: common.UIAbilityContext
  ): Promise<LocalAcceptanceCase> {
    const ledger = await LocalAuditLedger.open(context);
    const durations: number[] = [];
    const runId = `run-latency-${Date.now().toString(16)}`;
    for (let index = 0; index < 10; index += 1) {
      const started = Date.now();
      await ledger.append({
        run_id: runId,
        task_id: 'task-latency',
        event_type: 'latency_probe',
        payload: {
          'index': index
        }
      });
      durations.push(Date.now() - started);
    }
    durations.sort((left: number, right: number) => left - right);
    const p95 = durations[Math.min(
      durations.length - 1,
      Math.ceil(durations.length * 0.95) - 1
    )];
    return LocalAcceptanceRunner.result(
      'LATENCY_BUDGET',
      p95 <= 120,
      `p95=${p95}ms, samples=${durations.join(',')}`
    );
  }

  private static async storageRetention(
    context: common.UIAbilityContext
  ): Promise<LocalAcceptanceCase> {
    const ledger = await LocalAuditLedger.open(context);
    const health = await ledger.health();
    const events = await ledger.listEvents(100000);
    return LocalAcceptanceRunner.result(
      'STORAGE_RETENTION',
      events.length <= 2000 && events.length <= health.events,
      `stored=${health.events}, queried=${events.length}, limit=2000`
    );
  }

  private static async modelDegradationRecorded(
    context: common.UIAbilityContext
  ): Promise<LocalAcceptanceCase> {
    const ledger = await LocalAuditLedger.open(context);
    await ledger.append({
      run_id: `run-degraded-${Date.now().toString(16)}`,
      task_id: 'task-provider-degraded',
      event_type: AuditEventType.MODEL_CALL_DEGRADED,
      payload: {
        'provider': 'local-fallback',
        'degraded': true,
        'error_code': 'TEST_CONTRACT'
      }
    });
    const events = await ledger.listEvents(2000);
    const recorded = events.some((event: AuditEvent) =>
      event.task_id === 'task-provider-degraded' &&
      event.event_type === AuditEventType.MODEL_CALL_DEGRADED);
    return LocalAcceptanceRunner.result(
      'MODEL_DEGRADATION_RECORDED',
      recorded,
      `recorded=${recorded}, events=${events.length}`
    );
  }

  private static ask(
    core: LocalAgentCore,
    text: string
  ): Promise<LocalTurnResult> {
    return core.handleUserMessage(
      text,
      (_delta: string) => {
      },
      false
    );
  }

  private static textOf(result: LocalTurnResult): string {
    const parts: string[] = [
      result.text,
      result.speech_text,
      result.delivery.summary,
      result.delivery.truth_boundary
    ];
    parts.push(...result.delivery.steps);
    parts.push(...result.task.change_summary);
    return parts.join('\n');
  }

  private static result(
    id: string,
    passed: boolean,
    detail: string
  ): LocalAcceptanceCase {
    return {
      id: id,
      passed: passed,
      detail: detail
    };
  }

  private static evaluationLocation(): ContextLocation {
    return {
      latitude: 30.6079,
      longitude: 114.3034,
      accuracy_m: 20,
      captured_at: new Date().toISOString(),
      source: 'device_acceptance',
      is_mock: true,
      display_address: '湖北省武汉市江岸区智民里评测位置',
      address_source: 'device_acceptance_fixture',
      address_level: 'place'
    };
  }
}
