import { ContentHit, LocalCityServiceResult } from '../core/LocalCoreTypes';
import { RoutePlan } from '../services/SaigClient';
import {
  AuditDecision,
  EvidenceClaim,
  EvidenceEvaluation,
  EvidenceSource
} from './AuditContracts';
import { AuditHash } from './CanonicalJson';

export interface EvidenceDecisionInputs {
  evidence_sufficient: boolean;
  evidence_collectable: boolean;
  human_decision_required: boolean;
}

export class LocalEvidenceGate {
  private static readonly DYNAMIC_TTL_MS: number = 5 * 60 * 1000;

  static toDecisionInputs(
    evaluation: EvidenceEvaluation
  ): EvidenceDecisionInputs {
    return {
      evidence_sufficient:
        evaluation.decision === AuditDecision.CONTINUE,
      evidence_collectable:
        evaluation.decision === AuditDecision.NEEDS_EVIDENCE,
      human_decision_required:
        evaluation.decision === AuditDecision.ASK
    };
  }

  static async evaluate(
    cards: ContentHit[],
    plan: RoutePlan | null,
    service: LocalCityServiceResult | null,
    requiresEvidence: boolean
  ): Promise<EvidenceEvaluation> {
    const sources: EvidenceSource[] = [];
    const claims: EvidenceClaim[] = [];
    for (const hit of cards.slice(0, 4)) {
      const pageList = hit.card.source.pages ?? [];
      const sourceId = await LocalEvidenceGate.sourceId(
        'LOCAL_OFFICIAL',
        hit.card.source.file,
        pageList.join(',')
      );
      sources.push({
        source_id: sourceId,
        source_type: 'LOCAL_OFFICIAL',
        title: hit.card.title.substring(0, 80),
        locator: `${hit.card.source.file}:${pageList.join(',')}`,
        captured_at: '',
        expires_at: '',
        content_sha256: await AuditHash.sha256Text(
          `${hit.card.title}|${hit.card.text.substring(0, 240)}`
        ),
        trust_flags: ['structured_local']
      });
      claims.push({
        claim_id: `claim-${hit.card.id}`,
        claim_label_redacted: hit.card.title.substring(0, 80),
        source_ids: [sourceId],
        support_status: 'SUPPORTED',
        freshness_status: 'STABLE',
        conflict_status: 'NONE'
      });
    }
    if (plan !== null) {
      const sourceFile = plan.source_file ?? '';
      const sourcePages = plan.source_pages ?? [];
      const sourceId = await LocalEvidenceGate.sourceId(
        'LOCAL_OFFICIAL',
        sourceFile,
        sourcePages.join(',')
      );
      if (!sources.some((source: EvidenceSource) =>
        source.source_id === sourceId)) {
        sources.push({
          source_id: sourceId,
          source_type: 'LOCAL_OFFICIAL',
          title: plan.title.substring(0, 80),
          locator: `${sourceFile}:${sourcePages.join(',')}`,
          captured_at: '',
          expires_at: '',
          content_sha256: await AuditHash.sha256Text(
            `${plan.route_id}|${plan.stops.map((stop) => stop.name).join('|')}`
          ),
          trust_flags: ['structured_local', 'candidate_plan']
        });
      }
      claims.push({
        claim_id: `claim-route-${plan.route_id}`,
        claim_label_redacted: plan.title.substring(0, 80),
        source_ids: [sourceId],
        support_status: 'SUPPORTED',
        freshness_status: 'CANDIDATE',
        conflict_status: 'NONE'
      });
    }
    let staleCount = 0;
    let conflictCount = 0;
    if (service !== null && service.source !== undefined) {
      const sourceType = service.kind === 'weather' ?
        'REMOTE_WEATHER' :
        (service.kind === 'rail_fares' ? 'REMOTE_FARE' : 'LOCAL_CATALOG');
      const sourceId = await LocalEvidenceGate.sourceId(
        sourceType,
        service.source,
        service.kind ?? ''
      );
      const fresh = LocalEvidenceGate.isFresh(service);
      sources.push({
        source_id: sourceId,
        source_type: sourceType,
        title: service.source_label ?? service.kind ?? 'city_service',
        locator: service.source,
        captured_at: service.observed_at ?? '',
        expires_at: fresh ? new Date(
          Date.now() + LocalEvidenceGate.DYNAMIC_TTL_MS
        ).toISOString() : '',
        content_sha256: await AuditHash.sha256Text(
          `${service.kind}|${service.source}|${service.query ?? ''}|` +
            `${service.condition ?? ''}`
        ),
        trust_flags: fresh ? ['dynamic', 'fresh'] : ['dynamic', 'stale']
      });
      if (!fresh) {
        staleCount += 1;
      }
      claims.push({
        claim_id: `claim-service-${service.kind ?? 'unknown'}`,
        claim_label_redacted: service.kind ?? 'city_service',
        source_ids: [sourceId],
        support_status: fresh ? 'SUPPORTED' : 'STALE',
        freshness_status: fresh ? 'FRESH' : 'STALE',
        conflict_status: 'NONE'
      });
    }
    const evaluation = await LocalEvidenceGate.evaluateClaims(
      sources,
      claims,
      requiresEvidence
    );
    if (staleCount > evaluation.stale_count ||
      conflictCount > evaluation.conflict_count) {
      return {
        decision: staleCount > 0 ?
          AuditDecision.NEEDS_EVIDENCE : AuditDecision.ASK,
        reason_code: staleCount > 0 ?
          'EVIDENCE_STALE' : 'EVIDENCE_CONFLICT',
        sources_count: evaluation.sources_count,
        claims_count: evaluation.claims_count,
        stale_count: Math.max(staleCount, evaluation.stale_count),
        conflict_count: Math.max(conflictCount, evaluation.conflict_count),
        source_digest: evaluation.source_digest
      };
    }
    return evaluation;
  }

  static async evaluateClaims(
    sources: EvidenceSource[],
    claims: EvidenceClaim[],
    requiresEvidence: boolean
  ): Promise<EvidenceEvaluation> {
    let staleCount = 0;
    let conflictCount = 0;
    for (const claim of claims) {
      if (claim.support_status === 'STALE' ||
        claim.freshness_status === 'STALE') {
        staleCount += 1;
      }
      if (claim.conflict_status !== 'NONE') {
        conflictCount += 1;
      }
    }
    const sourceDigest = await AuditHash.sha256Object(sources);
    let decision = AuditDecision.CONTINUE;
    let reasonCode = 'EVIDENCE_WITHIN_SCOPE';
    if (requiresEvidence && claims.length === 0) {
      decision = AuditDecision.NEEDS_EVIDENCE;
      reasonCode = 'EVIDENCE_MISSING';
    } else if (staleCount > 0) {
      decision = AuditDecision.NEEDS_EVIDENCE;
      reasonCode = 'EVIDENCE_STALE';
    } else if (conflictCount > 0) {
      decision = AuditDecision.ASK;
      reasonCode = 'EVIDENCE_CONFLICT';
    }
    return {
      decision: decision,
      reason_code: reasonCode,
      sources_count: sources.length,
      claims_count: claims.length,
      stale_count: staleCount,
      conflict_count: conflictCount,
      source_digest: sourceDigest
    };
  }

  private static isFresh(service: LocalCityServiceResult): boolean {
    if (service.kind !== 'weather' && service.kind !== 'rail_fares') {
      return true;
    }
    if (service.observed_at === undefined ||
      service.observed_at.length === 0) {
      return false;
    }
    const observedAt = Date.parse(service.observed_at);
    if (!Number.isFinite(observedAt)) {
      return false;
    }
    const ttl = service.kind === 'rail_fares' ?
      2 * 60 * 1000 : LocalEvidenceGate.DYNAMIC_TTL_MS;
    return Date.now() - observedAt <= ttl;
  }

  private static async sourceId(
    sourceType: string,
    locator: string,
    qualifier: string
  ): Promise<string> {
    const digest = await AuditHash.sha256Text(
      `${sourceType}|${locator}|${qualifier}`
    );
    return `source-${digest.substring(0, 24)}`;
  }
}
