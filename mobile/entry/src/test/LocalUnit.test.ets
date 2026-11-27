import { describe, it, expect } from '@ohos/hypium';
import {
  asksForKnowledgeContext,
  extractTravelRoute,
  hasExplicitKnowledgeRequest,
  isActionRequest,
  isGenericProductSpuQuery,
  isLiveInformationRequest,
  isLowInformationKnowledgeQuery,
  LocalTaskRuntime,
  REDACTED_TASK_GOAL,
  redactTaskForCheckpoint,
  shouldRetrieveKnowledge,
  shouldClearPendingActionOnError
} from '../main/ets/core/LocalTaskRuntime';
import { TaskState } from '../main/ets/services/SaigClient';
import { privacySafeLocationText } from '../main/ets/services/LocationPrivacy';
import { LocationAddress } from '../main/ets/services/LocationService';
import { normalizeAmapKey } from '../main/ets/core/AmapKeyStore';
import { AMAP_PUBLIC_KEY } from '../main/ets/config/AmapPublicConfig';
import {
  AuditDecision,
  DecisionSignals,
  EvidenceClaim,
  EvidenceEvaluation,
  EvidenceSource
} from '../main/ets/audit/AuditContracts';
import { LocalDecisionGate } from '../main/ets/audit/LocalDecisionGate';
import { LocalEvidenceGate } from '../main/ets/audit/LocalEvidenceGate';
import {
  LocalContentIndex,
  LocalRoutePlanner
} from '../main/ets/core/LocalKnowledge';
import {
  ContentCard,
  DemoRouteBundle,
  RouteSeedsBundle
} from '../main/ets/core/LocalCoreTypes';
import { retrieveHybridKnowledge } from '../main/ets/core/LocalHybridRetrieval';
import {
  captureLocalTimeContext,
  formatConversationMessageTime,
  localTimeAnswer
} from '../main/ets/core/LocalTimeService';
import {
  shouldUseWebSearch,
  webSearchQuery
} from '../main/ets/core/LocalWebSearchService';
import {
  buildRailQueryPageUrl,
  normalizeRailJsonText,
  parseRailTimeWindow,
  resolveRailDate,
  shouldHandleRailFares
} from '../main/ets/core/LocalRailFareService';
import {
  buildAmapPoiSearchUrl,
  isJourneyHotelFoodFollowup,
  journeyDestinationFromHotelQuery,
  journeyHotelIndexFromText
} from '../main/ets/core/LocalJourneyPoiService';
import {
  assessLocationPremise,
  extractLocationCity,
  extractStatedDestinationCity,
  extractStatedOriginCity,
  isLocationAssumptionConfirmation
} from '../main/ets/core/LocationPremiseGuard';
import {
  buildReceptionistPromptSection,
  compactSpokenReply,
  softenUnverifiedRealtimeClaims,
  softenUnverifiedTransitClaims,
  spokenRailSummary
} from '../main/ets/core/LocalReceptionVoice';
import {
  buildDateResolutionBrief,
  buildTaskStateBrief,
  compactConversationBrief,
  repairResolvedDateWording
} from '../main/ets/core/LocalConversationBrief';

export default function localUnitTest() {
  describe('localUnitTest', () => {
    it('classifies_route_and_preserves_revision_contract', 0, () => {
      const first = LocalTaskRuntime.derive(
        '一家三口，带老人，90分钟老汉口路线，少走路',
        'route',
        null,
        false
      );
      expect(first.order_type).assertEqual('SHORT_ROUTE');
      expect(first.constraints.duration_minutes).assertEqual(90);
      expect(first.constraints.area).assertEqual('汉口');
      expect(first.constraints.party_size).assertEqual(3);
      expect(first.constraints.has_elderly).assertEqual(true);
      expect(first.constraints.low_walking).assertEqual(true);

      const second = LocalTaskRuntime.derive(
        '改成60分钟，避开排队',
        'route',
        first,
        false
      );
      expect(second.task_id).assertEqual(first.task_id);
      expect(second.revision).assertEqual(2);
      expect(second.constraints.duration_minutes).assertEqual(60);
      expect(second.constraints.avoid_queue).assertEqual(true);
      expect(second.change_summary.indexOf('可用时间由 90 调整为 60') >= 0)
        .assertTrue();
    });

    it('classifies_implicit_route_revision_without_route_keyword', 0, () => {
      expect(LocalTaskRuntime.classifyIntent(
        '带老人，少走路；如果雨大了，给我一版不用来回折返的。',
        true,
        false
      )).assertEqual('route');
    });

    it('classifies_composite_city_trip_without_explicit_route_word', 0, () => {
      expect(LocalTaskRuntime.classifyIntent(
        '第一次带爸妈来，上午到汉口，下午想去智民里，别让他们走太累。',
        false,
        false,
        false
      )).assertEqual('route');
      expect(LocalTaskRuntime.classifyIntent(
        '我明天下午到武汉站，晚上想去数命社区，路上还能顺路看点武汉吗？',
        false,
        false,
        false
      )).assertEqual('route');
      expect(LocalTaskRuntime.classifyIntent(
        '明早想去东湖，但中午必须回汉口，别给我塞太满。',
        false,
        false,
        false
      )).assertEqual('route');
      expect(LocalTaskRuntime.classifyIntent(
        '数命社区是什么？',
        false,
        false,
        false
      )).assertEqual('community');
    });

    it('prioritizes_city_history_and_explicit_hotel_over_route_clarification', 0, () => {
      const previousRoute = LocalTaskRuntime.derive(
        '我现在在河北，明天到武汉站后只有半天，想带爸妈去数命社区，' +
          '别让他们走太累。',
        'route',
        null,
        true,
        '廊坊'
      );
      const cityQuestion =
        '等等，别只讲路线。你结合刚才会经过的地方，' +
          '说说武汉为什么会形成三镇格局。';
      expect(LocalTaskRuntime.classifyIntent(
        cityQuestion,
        true,
        false,
        false
      )).assertEqual('wuhan');
      expect(LocalTaskRuntime.derive(
        cityQuestion,
        'wuhan',
        previousRoute,
        true,
        '廊坊'
      ).order_type).assertEqual('WUHAN_GUIDE');

      const hotelQuestion =
        '那天晚上别赶回武汉站了，在附近找一家安静、方便带爸妈住的酒店；' +
          '晚饭清淡一点，少走路，也别排队。';
      expect(LocalTaskRuntime.classifyIntent(
        hotelQuestion,
        true,
        false,
        false
      )).assertEqual('hotel');
      const hotelTask = LocalTaskRuntime.derive(
        hotelQuestion,
        'hotel',
        previousRoute,
        true,
        '廊坊'
      );
      expect(hotelTask.order_type).assertEqual('HOTEL_RECOMMENDATION');
      expect(hotelTask.constraints.low_walking).assertEqual(true);
      expect(hotelTask.constraints.avoid_queue).assertEqual(true);
      expect(hotelTask.missing_info.includes('time_budget')).assertFalse();
      expect(journeyDestinationFromHotelQuery(hotelQuestion))
        .assertEqual('武汉');
    });

    it('anchors_future_station_arrival_and_keeps_community_route_in_hankou', 0, () => {
      const firstPrompt =
        '我现在在河北，明天到武汉站后只有半天，想带爸妈去数命社区，' +
          '别让他们走太累。';
      const first = LocalTaskRuntime.derive(
        firstPrompt,
        'route',
        null,
        true,
        '廊坊'
      );
      expect(first.constraints['start_area']).assertEqual('武汉站');
      expect(first.constraints['area']).assertEqual('智民里');
      expect(first.constraints['duration_minutes']).assertEqual(180);

      const secondPrompt =
        '下雨了，把刚才那条缩成两小时，少走路，别跨江，保留去数命社区。';
      const second = LocalTaskRuntime.derive(
        secondPrompt,
        'route',
        first,
        true,
        '廊坊'
      );
      expect(second.task_id).assertEqual(first.task_id);
      expect(second.constraints['duration_minutes']).assertEqual(120);
      expect(second.constraints['low_walking']).assertEqual(true);
      expect(second.constraints['weather_sensitive']).assertEqual(true);
      expect(second.constraints['avoid_cross_river']).assertEqual(true);

      const routes: RouteSeedsBundle = {
        schema_version: 'test',
        route_seeds: [{
          id: 'hankou_citywalk',
          order: 1,
          title: '都市漫游',
          pdf_pages: [1],
          stops: ['江汉关博物馆', '黎黄陂路'],
          best_for: ['citywalk']
        }, {
          id: 'river_and_towers',
          order: 2,
          title: '江汉揽胜',
          pdf_pages: [2],
          stops: ['龟山公园', '晴川阁'],
          best_for: ['river']
        }]
      };
      const demo: DemoRouteBundle = {
        route_id: 'demo',
        title: '固定演示线',
        origin: '当前位置',
        source_pages: [1],
        variants: [{
          max_minutes: 180,
          stops: [{
            name: '示例停留',
            duration_minutes: 30,
            priority: 1,
            note: '示例'
          }]
        }]
      };
      const constraints = LocalTaskRuntime.constraintsFromTask(second);
      const plan = new LocalRoutePlanner(routes, demo).build(
        120,
        secondPrompt,
        'river_and_towers',
        constraints.start_area,
        constraints
      );
      expect(plan.route_id).assertEqual('community_hankou_half_day');
      expect(plan.origin).assertEqual('武汉站');
      expect(plan.estimated_total_minutes <= 120).assertTrue();
      expect(plan.stops.some((stop) =>
        stop.name.includes('数命社区'))).assertTrue();
      expect(plan.stops.some((stop) =>
        /龟山|晴川阁|黄鹤楼|长江大桥/.test(stop.name))).assertFalse();
      expect(plan.stops[0].note.includes('需跨江一次')).assertTrue();
      expect((plan.adaptation ?? []).some((item: string) =>
        item.includes('不再跨江往返'))).assertTrue();

      const noStation = LocalTaskRuntime.derive(
        '想带爸妈去数命社区，别让他们太累。',
        'route',
        null,
        true,
        '武汉'
      );
      const noStationPlan = new LocalRoutePlanner(routes, demo).build(
        90,
        '想带爸妈去数命社区，别让他们太累。',
        undefined,
        LocalTaskRuntime.constraintsFromTask(noStation).start_area,
        LocalTaskRuntime.constraintsFromTask(noStation)
      );
      expect(noStationPlan.origin).assertEqual('当前位置');
      expect(noStationPlan.stops[0].name.includes('数命社区')).assertTrue();
      expect(noStationPlan.stops[0].name.includes('接驳至')).assertFalse();
    });

    it('requests_only_required_route_clarification', 0, () => {
      const task = LocalTaskRuntime.derive(
        '帮我规划路线',
        'route',
        null,
        false
      );
      expect(task.missing_info.includes('time_budget')).assertTrue();
      expect(task.missing_info.includes('start_location')).assertTrue();
      expect(task.missing_info.length).assertEqual(2);
    });

    it('keeps_single_digit_as_general_without_knowledge_retrieval', 0, () => {
      expect(LocalTaskRuntime.classifyIntent('1', false, false))
        .assertEqual('general');
      expect(asksForKnowledgeContext('1')).assertFalse();
    });

    it('captures_wuhan_time_on_every_time_intent', 0, () => {
      expect(LocalTaskRuntime.classifyIntent('现在几点了？', false, false))
        .assertEqual('time');
      expect(LocalTaskRuntime.classifyIntent('What time is it?', false, false))
        .assertEqual('time');
      const task = LocalTaskRuntime.derive(
        '现在几点了？',
        'time',
        null,
        false
      );
      expect(task.order_type).assertEqual('LOCAL_TIME');
      expect(task.allowed_actions.includes('读取设备当前时间')).assertTrue();

      const context = captureLocalTimeContext(
        new Date('2026-11-25T07:30:42Z')
      );
      expect(context.local_date).assertEqual('2026-11-25');
      expect(context.local_time).assertEqual('15:30:42');
      expect(context.weekday_zh).assertEqual('星期三');
      expect(context.timezone).assertEqual('Asia/Shanghai');
      expect(localTimeAnswer(context, 'zh-CN').includes('15:30:42'))
        .assertTrue();
    });

    it('enforces_evidence_results_in_decision_gate', 0, async () => {
      const source: EvidenceSource = {
        source_id: 'source-evidence-gate',
        source_type: 'LOCAL_OFFICIAL',
        title: '证据门测试',
        locator: 'test',
        captured_at: '',
        expires_at: '',
        content_sha256: '0'.repeat(64),
        trust_flags: ['test']
      };
      const supportedClaim: EvidenceClaim = {
        claim_id: 'claim-supported',
        claim_label_redacted: '充分证据',
        source_ids: [source.source_id],
        support_status: 'SUPPORTED',
        freshness_status: 'FRESH',
        conflict_status: 'NONE'
      };
      const staleClaim: EvidenceClaim = {
        claim_id: 'claim-stale',
        claim_label_redacted: '过期证据',
        source_ids: [source.source_id],
        support_status: 'STALE',
        freshness_status: 'STALE',
        conflict_status: 'NONE'
      };
      const conflictClaim: EvidenceClaim = {
        claim_id: 'claim-conflict',
        claim_label_redacted: '冲突证据',
        source_ids: [source.source_id],
        support_status: 'SUPPORTED',
        freshness_status: 'FRESH',
        conflict_status: 'CONFLICT'
      };
      const signalsFor = (evidence: EvidenceEvaluation): DecisionSignals => {
        const evidenceSignals = LocalEvidenceGate.toDecisionInputs(evidence);
        return {
          user_stopped: false,
          explicitly_prohibited: false,
          unsafe_completion_claim: false,
          hard_gate_failed: false,
          authorization_required: false,
          authorization_present: true,
          target_identified: true,
          missing_required_info: false,
          intent_drift: false,
          correction_available: false,
          evidence_sufficient: evidenceSignals.evidence_sufficient,
          evidence_collectable: evidenceSignals.evidence_collectable,
          human_decision_required:
            evidenceSignals.human_decision_required,
          reason_code: evidence.reason_code
        };
      };

      const missing = await LocalEvidenceGate.evaluateClaims(
        [],
        [],
        true
      );
      const stale = await LocalEvidenceGate.evaluateClaims(
        [source],
        [staleClaim],
        true
      );
      const conflict = await LocalEvidenceGate.evaluateClaims(
        [source],
        [conflictClaim],
        true
      );
      const sufficient = await LocalEvidenceGate.evaluateClaims(
        [source],
        [supportedClaim],
        true
      );

      expect((await LocalDecisionGate.resolve(signalsFor(missing))).decision)
        .assertEqual(AuditDecision.NEEDS_EVIDENCE);
      expect((await LocalDecisionGate.resolve(signalsFor(stale))).decision)
        .assertEqual(AuditDecision.NEEDS_EVIDENCE);
      expect((await LocalDecisionGate.resolve(signalsFor(conflict))).decision)
        .assertEqual(AuditDecision.ASK);
      expect((await LocalDecisionGate.resolve(signalsFor(sufficient))).decision)
        .assertEqual(AuditDecision.CONTINUE);
    });

    it('routes_implicit_spu_wording_without_named_keywords', 0, () => {
      expect(LocalTaskRuntime.classifyIntent(
        '刚才有人说，一个人加 AI 就是一个生产单元。' +
        '那这次比赛为什么不比谁的模型多，反而让参赛者做城市接待员？',
        false,
        false
      )).assertEqual('spu_saig');
    });

    it('prioritizes_the_relationship_bridge_over_saig_rules', 0, () => {
      const bridge: ContentCard = {
        id: 'spu-community-guanggu-saig-bridge',
        title: '数命 SPU、社区、光谷、SAIG 与城市接待员关系',
        text: '数命 SPU 是方法；社区是实体空间；光谷是其中一个空间；' +
          'SAIG 是赛事；城市接待员是赛事希望的产品形态。',
        tags: ['community', 'guanggu', 'spu', 'saig', 'receptionist', 'relationship'],
        keywords: [
          '数命社区、光谷、SPU、SAIG、城市接待员之间是什么关系',
          '数命社区 光谷 SPU SAIG 城市接待员 关系'
        ],
        content_type: 'concept_bridge',
        source: { file: 'SAIG数命SPU国际AI大赛说明.docx', pages: [] }
      };
      const rules: ContentCard = {
        id: 'saig-contest',
        title: 'SAIG 四项比赛能力',
        text: 'SAIG 线上作品必须能够介绍武汉、介绍数命 SPU 社区、' +
          '提供武汉旅游规划，并介绍数命 SPU 与 SAIG 比赛。',
        tags: ['saig', 'contest', 'spu', 'community'],
        keywords: ['SAIG', '四项能力', '25分', '导师审核', '线上赛'],
        content_type: 'competition',
        source: { file: 'competition_rules_v0.json', pages: [] }
      };
      const result = retrieveHybridKnowledge(
        new LocalContentIndex([bridge, rules], []),
        '数命社区、光谷、SPU、SAIG、城市接待员之间是什么关系？',
        'spu_saig',
        false,
        2
      );
      expect(result.status).assertEqual('READY');
      expect(result.hits[0].card.id)
        .assertEqual('spu-community-guanggu-saig-bridge');
    });

    it('continues_the_previous_topic_for_short_contextual_followups', 0, () => {
      expect(LocalTaskRuntime.classifyIntent(
        '还有呢？',
        false,
        false,
        false,
        'COMMUNITY'
      )).assertEqual('community');
      expect(LocalTaskRuntime.classifyIntent(
        '还有别的吗',
        false,
        false,
        false,
        'COMMUNITY'
      )).assertEqual('community');
      expect(LocalTaskRuntime.classifyIntent(
        '那它呢',
        false,
        false,
        false,
        'SPU_SAIG'
      )).assertEqual('spu_saig');
      expect(LocalTaskRuntime.classifyIntent(
        '然后呢',
        true,
        false,
        false,
        'SHORT_ROUTE'
      )).assertEqual('route');
    });

    it('routes_implicit_dual_transport_as_tickets', 0, () => {
      const text =
        '客户刚说明天下午三点到上海开会，别让我迟到。' +
        '我从现在的市区位置出发，今晚走还是明早走更稳？' +
        '顺手看看高铁和飞机，先别买。';
      expect(LocalTaskRuntime.classifyIntent(text, false, false))
        .assertEqual('tickets');
      const query = webSearchQuery(
        text,
        'tickets',
        '武汉',
        '上海'
      );
      expect(query.includes('高铁')).assertTrue();
      expect(query.includes('飞机')).assertTrue();
      expect(query.includes('12306')).assertTrue();
      expect(query.includes('武汉 到 上海')).assertTrue();
      expect(query.includes('我')).assertFalse();
    });

    it('routes_ticket_boundary_followup_to_same_order_family', 0, () => {
      expect(LocalTaskRuntime.classifyIntent(
        '这是测试',
        false,
        false,
        true
      )).assertEqual('ticket_followup');
      expect(LocalTaskRuntime.classifyIntent(
        '先别买。你把哪些是查到的、哪些只是你估的、哪些到明天会过期说清楚。',
        false,
        false,
        true
      )).assertEqual('ticket_followup');
      expect(LocalTaskRuntime.classifyIntent(
        '二等座，上午九点以后，先别买。',
        false,
        false,
        true
      )).assertEqual('ticket_followup');
    });

    it('routes_free_form_city_ticket_shopping_to_tickets', 0, () => {
      const text =
        '假设我在北京买票，北京买到上海的票呢，我也不知道什么时间合适，' +
        '你帮我挑一个，反正哪个票价最便宜挑那个。';
      expect(LocalTaskRuntime.classifyIntent(text, false, false))
        .assertEqual('tickets');
      const route = extractTravelRoute(text);
      expect(route?.origin).assertEqual('北京');
      expect(route?.destination).assertEqual('上海');
      const task = LocalTaskRuntime.derive(text, 'tickets', null, false);
      expect(task.order_type).assertEqual('TICKET_RECOMMENDATION');
      expect(task.constraints['travel_origin']).assertEqual('北京');
      expect(task.constraints['travel_destination']).assertEqual('上海');
      expect(task.constraints['travel_time']).assertEqual('明天');
      expect(task.missing_info.includes('travel_time')).assertFalse();
      expect(LocalTaskRuntime.clarification(task) === null).assertTrue();

      const completed = LocalTaskRuntime.derive(
        '明天下午四点到就行',
        'tickets',
        task,
        false
      );
      expect(completed.task_id).assertEqual(task.task_id);
      expect(completed.revision).assertEqual(2);
      expect(completed.missing_info.includes('travel_time')).assertFalse();
      expect(completed.constraints['travel_origin']).assertEqual('北京');
      expect(completed.constraints['travel_destination']).assertEqual('上海');
    });

    it('infers_sparse_ticket_context_and_mode_switches', 0, () => {
      expect(LocalTaskRuntime.classifyIntent('武汉机票', false, false))
        .assertEqual('tickets');
      const first = LocalTaskRuntime.derive(
        '武汉机票',
        'tickets',
        null,
        true,
        '廊坊'
      );
      expect(first.constraints['travel_origin']).assertEqual('廊坊');
      expect(first.constraints['travel_destination']).assertEqual('武汉');
      expect(first.constraints['travel_time']).assertEqual('明天');
      expect((first.constraints['travel_modes'] as string[]).includes('flight'))
        .assertTrue();
      expect(first.missing_info.length).assertEqual(0);

      expect(LocalTaskRuntime.classifyIntent(
        '高铁呢',
        false,
        false,
        true
      )).assertEqual('ticket_followup');
      const rail = LocalTaskRuntime.derive(
        '高铁呢',
        'ticket_followup',
        first,
        true,
        '廊坊'
      );
      expect(rail.task_id).assertEqual(first.task_id);
      expect(rail.revision).assertEqual(2);
      expect((rail.constraints['travel_modes'] as string[]).includes('rail'))
        .assertTrue();
      expect(rail.constraints['travel_origin']).assertEqual('廊坊');
      expect(rail.constraints['travel_destination']).assertEqual('武汉');
      expect(rail.constraints['travel_time']).assertEqual('明天');

      const cheaper = LocalTaskRuntime.derive(
        '便宜点',
        'ticket_followup',
        rail,
        true,
        '廊坊'
      );
      expect(cheaper.task_id).assertEqual(first.task_id);
      expect(cheaper.constraints['travel_destination']).assertEqual('武汉');
      expect(cheaper.constraints['travel_time']).assertEqual('明天');

      const hubRoute = extractTravelRoute('就大兴到武汉');
      expect(hubRoute?.origin).assertEqual('北京');
      expect(hubRoute?.destination).assertEqual('武汉');
    });

    it('routes_sparse_route_time_value_to_ticket', 0, () => {
      expect(LocalTaskRuntime.classifyIntent(
        '北京明天上海，三点前，便宜',
        false,
        false
      )).assertEqual('tickets');
      expect(LocalTaskRuntime.classifyIntent(
        '北京上海 明天下午三点前 便宜点',
        false,
        false
      )).assertEqual('tickets');
      expect(LocalTaskRuntime.classifyIntent(
        '明早武汉到上海，哪个便宜',
        false,
        false
      )).assertEqual('tickets');
      expect(LocalTaskRuntime.classifyIntent(
        '武汉上海，明天，下午三点前到，便宜点',
        false,
        false
      )).assertEqual('tickets');
    });

    it('requests_clarification_for_incomplete_utterance', 0, () => {
      expect(LocalTaskRuntime.classifyIntent(
        '假设说我要在。',
        false,
        false
      )).assertEqual('clarify');
    });

    it('disables_static_knowledge_for_dynamic_and_action_intents', 0, () => {
      expect(shouldRetrieveKnowledge('tickets')).assertFalse();
      expect(shouldRetrieveKnowledge('weather')).assertFalse();
      expect(shouldRetrieveKnowledge('route')).assertFalse();
      expect(shouldRetrieveKnowledge('wuhan')).assertTrue();
      expect(shouldRetrieveKnowledge('general')).assertFalse();
    });

    it('blocks_low_association_and_action_knowledge_queries', 0, () => {
      expect(isActionRequest('帮我叫车去黄鹤楼')).assertTrue();
      expect(isGenericProductSpuQuery('这个商品 SPU 怎么设置')).assertTrue();
      expect(isLowInformationKnowledgeQuery('SPU')).assertTrue();
      expect(isLowInformationKnowledgeQuery('SAIG')).assertTrue();
      expect(isLowInformationKnowledgeQuery('SAIG呢？')).assertTrue();
      expect(isLowInformationKnowledgeQuery('武汉')).assertTrue();
      expect(isLowInformationKnowledgeQuery('武汉为什么叫江城')).assertFalse();
      expect(isLiveInformationRequest('黄鹤楼门票今天多少钱')).assertTrue();
      expect(isLiveInformationRequest('湖北省博物馆明天开吗')).assertTrue();
      expect(isLiveInformationRequest('黄鹤楼为什么值得看')).assertFalse();
      expect(isLiveInformationRequest(
        'SAIG报名和视频提交有什么要求'
      )).assertFalse();
      expect(hasExplicitKnowledgeRequest(
        '先导航到黄鹤楼，再给我讲讲它为什么重要'
      )).assertTrue();
      expect(LocalTaskRuntime.classifyIntent(
        '这个商品 SPU 怎么设置',
        false,
        false
      )).assertEqual('general');
      expect(LocalTaskRuntime.classifyIntent(
        'SAIG呢？',
        false,
        false
      )).assertEqual('clarify');
      expect(LocalTaskRuntime.classifyIntent(
        '帮我叫车去黄鹤楼',
        false,
        false
      )).assertEqual('general');
    });

    it('keeps_entity_knowledge_question_out_of_place_intent', 0, () => {
      expect(LocalTaskRuntime.classifyIntent(
        '东湖适合亲子骑行吗？',
        false,
        false
      )).assertEqual('wuhan');
      expect(LocalTaskRuntime.classifyIntent(
        '东湖带老人怎么逛更轻松',
        false,
        false
      )).assertEqual('wuhan');
    });

    it('confirms_stated_origin_when_device_location_differs', 0, () => {
      const address = '中国 · 河北省 · 廊坊市 · 大厂回族自治县 附近';
      expect(extractLocationCity(address)).assertEqual('廊坊');
      expect(extractStatedOriginCity(
        '我现在在武汉，明天下午去上海开会。'
      )).assertEqual('武汉');
      expect(extractStatedOriginCity(
        '我今天有点累，想在武汉随便走走'
      )).assertEqual('');
      expect(assessLocationPremise(
        '我今天有点累，想在武汉随便走走',
        address,
        '',
        'zh-CN'
      ).status).assertEqual('ALIGNED');
      const conflict = assessLocationPremise(
        '我现在在武汉，明天下午去上海开会。',
        address,
        '',
        'zh-CN'
      );
      expect(conflict.status).assertEqual('CONFLICT');
      expect(conflict.confirmation.includes('河北廊坊')).assertTrue();
      expect(conflict.confirmation.includes('这是测试')).assertTrue();
      expect(extractStatedDestinationCity(
        '我现在在武汉，明天下午去上海开会。'
      )).assertEqual('上海');
      expect(isLocationAssumptionConfirmation(
        '这是测试',
        '武汉'
      )).assertTrue();
      const confirmed = assessLocationPremise(
        '我现在在武汉，明天下午去上海开会。',
        address,
        '武汉',
        'zh-CN'
      );
      expect(confirmed.confirmation).assertEqual('');
    });

    it('formats_message_time_in_wuhan_with_cross_day_date', 0, () => {
      const now = new Date('2026-11-25T08:30:00Z');
      expect(formatConversationMessageTime(
        '2026-11-25T07:05:42Z',
        now
      )).assertEqual('15:05');
      expect(formatConversationMessageTime(
        '2026-11-24T15:55:42Z',
        now
      )).assertEqual('11-24 23:55');
      expect(formatConversationMessageTime('', now)).assertEqual('');
    });

    it('keeps_wuhan_knowledge_local_unless_strong_freshness', 0, () => {
      expect(shouldUseWebSearch(
        '我刚到武汉，只有一个下午。别只带我看网红打卡点，' +
        '我想先知道这座城为什么会长成现在这样。',
        'wuhan',
        2
      )).assertFalse();
      expect(shouldUseWebSearch(
        '查一下武汉最近有什么新活动',
        'wuhan',
        0
      )).assertTrue();
      expect(shouldUseWebSearch(
        '票价是什么意思',
        'general',
        0
      )).assertFalse();
      expect(shouldUseWebSearch(
        '这个商品 SPU 怎么设置',
        'general',
        0
      )).assertFalse();
      expect(shouldUseWebSearch(
        '这个怎么设置',
        'general',
        0
      )).assertFalse();
      expect(shouldUseWebSearch(
        '帮我叫车去黄鹤楼',
        'general',
        0
      )).assertFalse();
      expect(shouldUseWebSearch(
        '黄鹤楼今天票价多少',
        'wuhan',
        1
      )).assertTrue();
    });

    it('redacts_checkpoint_goal_without_mutating_live_task', 0, () => {
      const constraints: Record<string, Object> = {};
      constraints['duration_minutes'] = 90;
      constraints['using_live_location'] = false;
      constraints['preferences'] = [] as string[];
      const source: TaskState = {
        task_id: 'task-regression',
        revision: 3,
        order_type: 'SHORT_ROUTE',
        goal: '我的真实出发地址和任务原话',
        status: 'COMPLETE',
        constraints: constraints,
        missing_info: [],
        allowed_actions: ['生成路线候选'],
        forbidden_actions: ['代用户下单或付款'],
        change_summary: []
      };
      const persisted = redactTaskForCheckpoint(source);
      expect(source.goal).assertEqual('我的真实出发地址和任务原话');
      expect(persisted?.goal).assertEqual(REDACTED_TASK_GOAL);
      expect(persisted?.task_id).assertEqual(source.task_id);
      expect(persisted?.revision).assertEqual(source.revision);
    });

    it('clears_stale_action_ui_only_for_action_state_errors', 0, () => {
      expect(shouldClearPendingActionOnError('NO_PENDING_ACTION')).assertTrue();
      expect(shouldClearPendingActionOnError('ACTION_MISMATCH')).assertTrue();
      expect(shouldClearPendingActionOnError('TASK_MISSING')).assertTrue();
      expect(shouldClearPendingActionOnError('MODEL_TIMEOUT')).assertFalse();
    });

    it('uses_a_full_day_budget_without_expanding_half_day', 0, () => {
      const fullDay = LocalTaskRuntime.derive(
        '安排一天武汉路线',
        'route',
        null,
        false
      );
      const halfDay = LocalTaskRuntime.derive(
        '安排半天武汉路线',
        'route',
        null,
        false
      );
      expect(fullDay.constraints.duration_minutes).assertEqual(480);
      expect(halfDay.constraints.duration_minutes).assertEqual(180);
    });

    it('masks_exact_location_on_the_main_product_surface', 0, () => {
      const address: LocationAddress = {
        countryName: '示例国',
        administrativeArea: '示例省',
        subAdministrativeArea: '示例市',
        locality: '示例区',
        subLocality: '示例街道',
        roadName: '示例道路',
        subRoadName: '',
        premises: '示例小区',
        placeName: '示例小区东区'
      };
      const masked = privacySafeLocationText('完整精确地址', address);
      expect(masked).assertEqual('示例国 · 示例省 · 示例市 · 示例区 附近');
      expect(masked.includes('示例小区')).assertFalse();
      expect(masked.includes('示例道路')).assertFalse();
    });

    it('validates_build_injected_amap_key_without_exposing_it', 0, () => {
      expect(normalizeAmapKey('  public-client-key-1234  '))
        .assertEqual('public-client-key-1234');
      expect(normalizeAmapKey('')).assertEqual('');
      expect(normalizeAmapKey('invalid key with spaces')).assertEqual('');
    });

    it('builds_an_end_to_end_full_day_plan_instead_of_90_minutes', 0, () => {
      const routes: RouteSeedsBundle = {
        schema_version: 'test',
        route_seeds: [{
          id: 'river_and_towers',
          order: 1,
          title: '江汉揽胜',
          pdf_pages: [1],
          stops: ['示例一', '示例二', '示例三'],
          best_for: [],
        }]
      };
      const demo: DemoRouteBundle = {
        route_id: 'demo',
        title: '固定演示线',
        origin: '当前位置',
        source_pages: [1],
        variants: [{
          max_minutes: 180,
          stops: [{
            name: '示例停留',
            duration_minutes: 30,
            priority: 1,
            note: '示例'
          }]
        }]
      };
      const plan = new LocalRoutePlanner(routes, demo).build(
        480,
        'Plan a full day Wuhan route'
      );
      expect(plan.available_minutes).assertEqual(480);
      expect(plan.estimated_total_minutes).assertEqual(480);
      expect(plan.title.includes('九十分钟')).assertFalse();
      expect(plan.stops.length).assertEqual(4);
    });

    it('ships_embedded_public_amap_key_for_zero_config_map', 0, () => {
      expect(AMAP_PUBLIC_KEY.length).assertEqual(32);
      expect(/\s/.test(AMAP_PUBLIC_KEY)).assertFalse();
    });

    it('parses_rail_dates_and_minimal_time_windows', 0, () => {
      expect(resolveRailDate('明天下午三点前到', '2026-11-25'))
        .assertEqual('2026-11-26');
      expect(resolveRailDate('后天', '2026-11-25'))
        .assertEqual('2026-11-27');
      const window = parseRailTimeWindow('明天下午三点前到上海');
      expect(window[0]).assertEqual('');
      expect(window[1]).assertEqual('15:00');
      expect(resolveRailDate(
        '明天 第二天 上午九点以后',
        '2026-11-26'
      )).assertEqual('2026-11-28');
      const nextTripWindow = parseRailTimeWindow(
        '第二天上午九点以后从武汉回北京'
      );
      expect(nextTripWindow[0]).assertEqual('09:00');
      expect(nextTripWindow[1]).assertEqual('');
      expect(normalizeRailJsonText(
        ')]}\',\n{"httpstatus":200,"data":{"result":[]}}'
      )).assertEqual('{"httpstatus":200,"data":{"result":[]}}');
      expect(shouldHandleRailFares([])).assertTrue();
      expect(shouldHandleRailFares(['rail'])).assertTrue();
      expect(shouldHandleRailFares(['flight'])).assertFalse();
    });

    it('keeps_return_train_date_and_window_from_v8_question', 0, () => {
      const previousRoute = LocalTaskRuntime.derive(
        '我现在在河北，明天到武汉站后只有半天，想带爸妈去数命社区，' +
          '别让他们走太累。',
        'route',
        null,
        true,
        '廊坊'
      );
      const question =
        '第二天上午九点以后从武汉回北京，帮我看看高铁票，二等座，先别买。';
      expect(LocalTaskRuntime.classifyIntent(
        question,
        true,
        false,
        false
      )).assertEqual('tickets');
      const task = LocalTaskRuntime.derive(
        question,
        'tickets',
        previousRoute,
        true,
        '廊坊'
      );
      expect(task.order_type).assertEqual('TICKET_RECOMMENDATION');
      expect(task.constraints.travel_origin).assertEqual('武汉');
      expect(task.constraints.travel_destination).assertEqual('北京');
      expect(task.constraints.travel_time).assertEqual('第二天');
    });

    it('keeps_task_relative_second_day_ahead_of_arrival_tomorrow', 0, () => {
      const task = LocalTaskRuntime.derive(
        '我明天到武汉，第二天回北京，帮我看看高铁票，先别买。',
        'tickets',
        null,
        false
      );
      expect(task.constraints.travel_origin).assertEqual('武汉');
      expect(task.constraints.travel_destination).assertEqual('北京');
      expect(task.constraints.travel_time).assertEqual('第二天');
      expect(resolveRailDate(
        `${task.constraints.travel_time}`,
        '2026-11-26'
      )).assertEqual('2026-11-28');
      expect(LocalTaskRuntime.classifyIntent(
        '九点以后',
        false,
        false,
        true
      )).assertEqual('ticket_followup');
      const followup = LocalTaskRuntime.derive(
        '二等座，上午九点以后，先别买。',
        'ticket_followup',
        task,
        false
      );
      expect(followup.constraints.travel_time).assertEqual('第二天');
      expect(followup.constraints.travel_origin).assertEqual('武汉');
      expect(followup.constraints.travel_destination).assertEqual('北京');
    });

    it('builds_prefilled_12306_route_link', 0, () => {
      const url = buildRailQueryPageUrl('北京', '上海', '2026-11-26');
      const decoded = decodeURIComponent(url);
      expect(decoded.includes('fs=北京,北京')).assertTrue();
      expect(decoded.includes('ts=上海,上海')).assertTrue();
      expect(url.includes('date=2026-11-26')).assertTrue();
      expect(url.includes('flag=')).assertFalse();
      expect(url.includes('%2C')).assertFalse();
      expect(url.includes('leftTicketDTO.')).assertFalse();
    });

    it('builds_journey_amap_queries_and_hotel_followup', 0, () => {
      const url = buildAmapPoiSearchUrl('上海虹桥站 酒店', '上海');
      expect(url.includes('uri.amap.com/search')).assertTrue();
      expect(decodeURIComponent(url).includes('上海虹桥站 酒店')).assertTrue();
      expect(url.includes('callnative=1')).assertTrue();
      expect(isJourneyHotelFoodFollowup(
        '第2家酒店附近有什么特色美食'
      )).assertTrue();
      expect(isJourneyHotelFoodFollowup(
        '第二家离站近一点的吧，再把附近吃饭重新算一下。'
      )).assertTrue();
      expect(isJourneyHotelFoodFollowup(
        '明天去上海开高铁票'
      )).assertFalse();
      expect(journeyHotelIndexFromText('第二家酒店附近吃什么'))
        .assertEqual(1);
      expect(journeyHotelIndexFromText('第三家酒店附近吃什么'))
        .assertEqual(2);
    });

    it('builds_human_receptionist_style_with_examples', 0, () => {
      const prompt = buildReceptionistPromptSection('zh-CN');
      expect(prompt.includes('<role>')).assertTrue();
      expect(prompt.includes('先说结果或下一步')).assertTrue();
      expect(prompt.includes('不是讨好、卖萌')).assertTrue();
      expect(prompt.includes('禁止开场使用')).assertTrue();
      expect(prompt.includes('<examples>')).assertTrue();
      expect(prompt.includes('示例只学语气和句法')).assertTrue();
      expect(prompt.includes('当前时间只能说明时段')).assertTrue();
      expect(prompt.includes('出发前再确认')).assertTrue();
      expect(prompt.includes('不得用“都、全部、基本都”概括')).assertTrue();
      expect(prompt.includes('只有上下文确实包含交付卡')).assertTrue();
      expect(prompt.includes('不得断言某条地铁线最方便')).assertTrue();
    });

    it('softens_unverified_realtime_and_ui_claims', 0, () => {
      expect(softenUnverifiedRealtimeClaims(
        '这会儿咖啡馆都还没开门，店基本都没开。'
      )).assertEqual(
        '这会儿不少咖啡馆可能还没开门，这个点不少店可能还没开门。'
      );
      expect(softenUnverifiedRealtimeClaims(
        '这家店没开门，我去确认。'
      )).assertEqual('这家店没开门，我去确认。');
      expect(softenUnverifiedRealtimeClaims(
        '这个点开门的店不多。我把步行十分钟内的搜索入口按距离放到屏幕上了。'
      )).assertEqual(
        '这个点可能不少店还没开。我先按实际查到的结果给你，找不到就不硬编。'
      );
      expect(softenUnverifiedRealtimeClaims(
        '这会儿街上开着的多是早餐铺。'
      )).assertEqual('这会儿街上能稳妥找到的多是早餐铺。');
      expect(softenUnverifiedTransitClaims(
        '住地铁2号线沿线最省事，东湖、省博、黄鹤楼都能顺着走。'
      )).assertEqual(
        '住处先按少换乘来选，具体地铁线路和景点是否顺路，等确定到达站后再核。'
      );
      expect(softenUnverifiedTransitClaims(
        '先去东湖，再回酒店休息。'
      )).assertEqual('先去东湖，再回酒店休息。');
      expect(softenUnverifiedTransitClaims(
        '武汉站和汉口站都有到北京西的G字头，上午九点到十一点车次比较密。'
      ).includes('实时车次和余票这轮没拿到')).assertTrue();
    });

    it('projects_spoken_rail_quote_as_one_natural_sentence', 0, () => {
      expect(spokenRailSummary(
        'G1025 07:26→13:13 北京西→武汉 二等座 ¥530 有票'
      )).assertEqual(
        'G1025，7点26分从北京西发，13点13分到武汉，二等座530元，有票。'
      );
    });

    it('keeps_spoken_projection_clean_without_markdown_or_sources', 0, () => {
      const spoken = compactSpokenReply(
        '**结论**：先去东湖。\n来源：https://example.com\n' +
          '如果下雨，就改成博物馆。',
        'zh-CN',
        72
      );
      expect(spoken.includes('**')).assertFalse();
      expect(spoken.includes('https://')).assertFalse();
      expect(spoken.includes('来源')).assertFalse();
      expect(spoken.includes('先去东湖')).assertTrue();
      expect(spoken.includes('改成博物馆')).assertTrue();
    });

    it('keeps_only_useful_recent_dialogue_in_the_model_brief', 0, () => {
      const brief = compactConversationBrief([
        { role: 'user', text: '第一轮：我想带爸妈去数命社区。' },
        { role: 'assistant', text: '我先按少走路来排。来源：https://example.com/a。后面还有很长内容。' },
        { role: 'user', text: '第二轮：第二家酒店附近吃饭重新算一下。' },
        { role: 'assistant', text: '**结论**：第二家已经选中。酒店候选在下面。第三句不应塞满上下文。' }
      ], 2);
      expect(brief.length).assertEqual(2);
      expect(brief[0].includes('第二家酒店')).assertTrue();
      expect(brief[1].includes('**')).assertFalse();
      expect(brief[1].includes('https://')).assertFalse();
      expect(brief[1].includes('第三句不应塞满上下文')).assertFalse();
    });

    it('renders_structured_task_constraints_for_dialogue_grounding', 0, () => {
      const task = LocalTaskRuntime.derive(
        '两小时，带爸妈，少走路，别跨江，去数命社区。',
        'route',
        null,
        true,
        '武汉'
      );
      const brief = buildTaskStateBrief(task);
      expect(brief.includes('可用时间：120 分钟')).assertTrue();
      expect(brief.includes('同行约束：有老人')).assertTrue();
      expect(brief.includes('路线约束：少走路')).assertTrue();
      expect(brief.includes('路线约束：不跨江')).assertTrue();
    });

    it('prevents_second_day_from_being_spoken_as_tomorrow', 0, () => {
      const dateBrief = buildDateResolutionBrief('第二天', '2026-11-28');
      expect(dateBrief.includes('2026-11-28')).assertTrue();
      expect(dateBrief.includes('不得')).assertTrue();
      const repaired = repairResolvedDateWording(
        '你要的“明天”是27日，那一版还得再查一次。下面按28日这版先给你参考。',
        '第二天',
        '2026-11-28'
      );
      expect(repaired.changed).assertTrue();
      expect(repaired.text.includes('你说的是“第二天”')).assertTrue();
      expect(repaired.text.includes('2026-11-28')).assertTrue();
      expect(repaired.text.includes('你要的“明天”')).assertFalse();
      const queryDateRepaired = repairResolvedDateWording(
        '本次按 2026-11-27 查询。按11月28日回北京再查。',
        '第二天',
        '2026-11-28'
      );
      expect(queryDateRepaired.changed).assertTrue();
      expect(queryDateRepaired.text.includes('本次按 2026-11-28 查询')).assertTrue();
      expect(queryDateRepaired.text.includes('2026-11-27')).assertFalse();
    });
  });
}
